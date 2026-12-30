import Foundation

#if canImport(Network)
import Network

/// A tokenized, loopback-only HTTP range endpoint. Provider credentials never enter its URL.
public actor UsenetHTTPServer {
    private var listener: NWListener?
    private var peers: [UUID: NetworkWire] = [:]
    /// Peers oldest first, so a new connection can replace one the player has walked away from.
    private var arrivals: [UUID] = []
    /// Listener restarts since one last came up, so a port that stays unavailable isn't retried forever.
    private var restarts = 0
    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var session: UsenetSession?
    private var video: UsenetVideo?
    private var path = ""
    private var port: UInt16 = 0
    private var onFailure: (@Sendable (UsenetError) -> Void)?
    private static let queue = DispatchQueue(label: "app.vesper.usenet.http", attributes: .concurrent)
    public init() {}
    public func start(
        video: UsenetVideo, session: UsenetSession,
        onFailure: @escaping @Sendable (UsenetError) -> Void = { _ in }
    ) async throws -> URL {
        await stop()
        self.session = session
        self.video = video
        self.onFailure = onFailure
        restarts = 0
        let ext = (video.name as NSString).pathExtension.lowercased()
        path = "/" + UUID().uuidString + "/video." + (UsenetVideo.isVideo(video.name) ? ext : "bin")
        let listener = try Self.listener(port: .any)
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in Task { await self?.accept(connection) } }
        let selectedPath = path
        let url: URL = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let result = WireResult<URL>(continuation)
                listener.stateUpdateHandler = { [weak self, weak listener] state in
                    switch state {
                    case .ready:
                        guard let port = listener?.port?.rawValue,
                            let url = URL(string: "http://127.0.0.1:\(port)\(selectedPath)")
                        else {
                            result.finish(.failure(UsenetError.connection))
                            return
                        }
                        result.finish(.success(url))
                    case .failed, .cancelled:
                        result.finish(.failure(UsenetError.connection))
                        if let listener { Task { await self?.listenerEnded(listener) } }
                    default: break
                    }
                }
                listener.start(queue: Self.queue)
            }
        } onCancel: {
            listener.cancel()
        }
        guard !Task.isCancelled, self.listener === listener else { throw CancellationError() }
        port = listener.port!.rawValue
        return url
    }

    private static func listener(port: NWEndpoint.Port) throws -> NWListener {
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: port)
        return try NWListener(using: parameters)
    }

    /// iOS can close listening sockets while the app is suspended, and the player's URL names this
    /// port. Without a listener there, coming back to a paused Usenet stream played nothing.
    private func listenerEnded(_ ended: NWListener) async {
        guard listener === ended, session != nil, restarts < 5,
            let port = NWEndpoint.Port(rawValue: port), port != .any
        else { return }
        restarts += 1
        if restarts > 1 { try? await Task.sleep(for: .milliseconds(200)) }
        guard listener === ended, session != nil, let replacement = try? Self.listener(port: port) else {
            return
        }
        listener = replacement
        replacement.newConnectionHandler = { [weak self] connection in
            Task { await self?.accept(connection) }
        }
        replacement.stateUpdateHandler = { [weak self, weak replacement] state in
            guard let replacement else { return }
            switch state {
            case .ready: Task { await self?.listenerReady(replacement) }
            case .failed, .cancelled: Task { await self?.listenerEnded(replacement) }
            default: break
            }
        }
        replacement.start(queue: Self.queue)
    }

    private func listenerReady(_ ready: NWListener) { if listener === ready { restarts = 0 } }
    private func accept(_ connection: NWConnection) {
        guard session != nil else {
            connection.cancel()
            return
        }
        // The player opens a new connection when it gives up on one (a seek, or coming back from the
        // background). One it left open, for example blocked mid-send, must not hold a slot forever.
        while peers.count >= 12, let oldest = arrivals.first {
            arrivals.removeFirst()
            tasks.removeValue(forKey: oldest)?.cancel()
            peers.removeValue(forKey: oldest)?.close()
        }
        let id = UUID(), peer = NetworkWire(connection: connection)
        peers[id] = peer
        arrivals.append(id)
        tasks[id] = Task { await self.handle(id, peer: peer) }
    }

    private func headers(_ peer: NetworkWire) async throws -> Data {
        try await withThrowingTaskGroup(of: Data.self) { group in
            group.addTask {
                try await peer.connect()
                var bytes = Data()
                while bytes.count <= 16 * 1024 {
                    bytes.append(try await peer.receive())
                    if let end = bytes.range(of: Data("\r\n\r\n".utf8)) {
                        return Data(bytes[..<end.upperBound])
                    }
                }
                throw UsenetError.invalidRange
            }
            group.addTask {
                try await Task.sleep(for: .seconds(15))
                peer.close()
                throw UsenetError.timeout
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    /// Answers one request from the player.
    private func handle(_ id: UUID, peer: NetworkWire) async {
        defer {
            peer.close()
            peers[id] = nil
            tasks[id] = nil
            arrivals.removeAll { $0 == id }
        }
        var reply = Reply()
        do {
            let request = try LocalHTTPRequest(try await headers(peer))
            guard let video, let session, isForUs(request) else {
                try await send("HTTP/1.1 404 Not Found", to: peer)
                return
            }
            guard let range = try? HTTPByteRange.resolve(request.headers["range"], size: video.length) else {
                try await send(
                    "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(video.length)", to: peer)
                return
            }
            try await answer(request, with: video, range, from: session, to: peer, reply: &reply)
        } catch {
            if reply.isReadingVideo, !Task.isCancelled, peers[id] != nil,
                let error = error as? UsenetError,
                [.missingArticle, .corrupt, .storage, .authentication, .timeout].contains(error)
            {
                onFailure?(error)
            }
            if !reply.hasStarted { try? await send("HTTP/1.1 503 Service Unavailable", to: peer) }
        }
    }

    /// How far an answer got, to tell the video failing from the player hanging up.
    private struct Reply {
        var hasStarted = false
        var isReadingVideo = false
    }

    private func isForUs(_ request: LocalHTTPRequest) -> Bool {
        let length = request.headers["content-length"]
        return request.path == path && request.headers["host"] == "127.0.0.1:\(port)"
            && (length == nil || length == "0")
    }

    /// Sends an answer that has no content.
    private func send(_ status: String, to peer: NetworkWire) async throws {
        try await peer.send(Data("\(status)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
    }

    private func answer(
        _ request: LocalHTTPRequest, with video: UsenetVideo, _ range: HTTPByteRange,
        from session: UsenetSession, to peer: NetworkWire, reply: inout Reply
    ) async throws {
        // Read before answering, so a video that can't be read is an error and not an empty film. The
        // first piece is small, so the answer starts quickly.
        var first = Data()
        if request.method == "GET" {
            reply.isReadingVideo = true
            first = try await session.read(
                video: video, offset: range.start, count: Int(min(256 * 1024, range.count)))
            reply.isReadingVideo = false
        }
        let isPartial = request.headers["range"] != nil
        try await peer.send(Self.responseHead(for: video, range, isPartial: isPartial))
        reply.hasStarted = true
        if request.method == "HEAD" { return }
        try await peer.send(first)
        try await stream(
            video, from: range.start + Int64(first.count), through: range.end, of: session, to: peer,
            reply: &reply)
    }

    private static func responseHead(for video: UsenetVideo, _ range: HTTPByteRange, isPartial: Bool) -> Data
    {
        var lines = [
            "HTTP/1.1 " + (isPartial ? "206 Partial Content" : "200 OK"),
            "Content-Type: \(video.mimeType)",
            "Accept-Ranges: bytes",
            "Content-Length: \(range.count)",
            "Cache-Control: no-store",
            "Connection: close",
        ]
        if isPartial { lines.append("Content-Range: bytes \(range.start)-\(range.end)/\(video.length)") }
        return Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8)
    }

    /// Reads each piece while the one before it is being sent, so the player and the article cache
    /// work at the same time.
    private func stream(
        _ video: UsenetVideo, from start: Int64, through end: Int64, of session: UsenetSession,
        to peer: NetworkWire, reply: inout Reply
    ) async throws {
        func read(_ offset: Int64) -> Task<Data, Error>? {
            guard offset <= end else { return nil }
            let count = Int(min(1024 * 1024, end - offset + 1))
            return Task { try await session.read(video: video, offset: offset, count: count) }
        }
        var cursor = start
        var upcoming = read(cursor)
        defer { upcoming?.cancel() }
        while let current = upcoming {
            try Task.checkCancellation()
            reply.isReadingVideo = true
            let data = try await withTaskCancellationHandler {
                try await current.value
            } onCancel: {
                current.cancel()
            }
            reply.isReadingVideo = false
            cursor += Int64(data.count)
            upcoming = read(cursor)
            try await peer.send(data)
        }
    }

    public func stop() async {
        listener?.cancel()
        listener = nil
        for task in tasks.values { task.cancel() }
        for peer in peers.values { peer.close() }
        tasks = [:]
        peers = [:]
        arrivals = []
        let previous = session
        session = nil
        video = nil
        onFailure = nil
        await previous?.stop()
    }
}
#else
public actor UsenetHTTPServer {
    public init() {}
    public func start(
        video: UsenetVideo, session: UsenetSession,
        onFailure: @escaping @Sendable (UsenetError) -> Void = { _ in }
    ) async throws -> URL { throw UsenetError.unsupported }
    public func stop() async {}
}
#endif
