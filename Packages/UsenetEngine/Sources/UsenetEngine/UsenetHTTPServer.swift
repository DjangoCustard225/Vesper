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

    private func handle(_ id: UUID, peer: NetworkWire) async {
        defer {
            peer.close()
            peers[id] = nil
            tasks[id] = nil
            arrivals.removeAll { $0 == id }
        }
        var started = false
        var readingSource = false
        do {
            let request = try LocalHTTPRequest(try await headers(peer))
            guard let video, let session, request.path == path,
                request.headers["host"] == "127.0.0.1:\(port)",
                request.headers["content-length"].map({ $0 == "0" }) ?? true
            else {
                try await peer.send(
                    Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
                return
            }
            let range: HTTPByteRange
            do { range = try HTTPByteRange.resolve(request.headers["range"], size: video.length) } catch {
                try await peer.send(
                    Data(
                        "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(video.length)\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                            .utf8))
                return
            }
            var cursor = range.start
            var first = Data()
            if request.method == "GET" {
                readingSource = true
                first = try await session.read(
                    video: video, offset: cursor, count: Int(min(256 * 1024, range.count)))
            }
            readingSource = false
            let partial = request.headers["range"] != nil
            var response =
                "HTTP/1.1 \(partial ? "206 Partial Content" : "200 OK")\r\nContent-Type: \(video.mimeType)\r\nAccept-Ranges: bytes\r\nContent-Length: \(range.count)\r\nCache-Control: no-store\r\nConnection: close\r\n"
            if partial { response += "Content-Range: bytes \(range.start)-\(range.end)/\(video.length)\r\n" }
            response += "\r\n"
            try await peer.send(Data(response.utf8))
            started = true
            if request.method == "HEAD" { return }
            try await peer.send(first)
            cursor += Int64(first.count)
            // Read the next chunk while the current one is being sent, so the player's socket and
            // the article cache work at the same time. Later chunks are larger than the first,
            // which stays small so the response starts quickly.
            let end = range.end
            func read(_ offset: Int64) -> Task<Data, Error> {
                Task {
                    try await session.read(
                        video: video, offset: offset, count: Int(min(1024 * 1024, end - offset + 1)))
                }
            }
            var upcoming = cursor <= end ? read(cursor) : nil
            defer { upcoming?.cancel() }
            while let current = upcoming {
                try Task.checkCancellation()
                readingSource = true
                let data = try await withTaskCancellationHandler {
                    try await current.value
                } onCancel: {
                    current.cancel()
                }
                readingSource = false
                cursor += Int64(data.count)
                upcoming = cursor <= end ? read(cursor) : nil
                try await peer.send(data)
            }
        } catch {
            if readingSource, !Task.isCancelled, peers[id] != nil,
                let error = error as? UsenetError,
                [.missingArticle, .corrupt, .storage, .authentication, .timeout].contains(error)
            {
                onFailure?(error)
            }
            if !started {
                try? await peer.send(
                    Data(
                        "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
                            .utf8))
            }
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
