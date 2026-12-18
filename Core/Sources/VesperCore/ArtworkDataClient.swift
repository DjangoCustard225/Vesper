import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public actor ArtworkDataClient {
    public static let shared = ArtworkDataClient()

    private let session: URLSession
    private let ownsSession: Bool
    private let memory = NSCache<NSURL, NSData>()
    private var requests = SharedRequestPool<Data>()
    private var generation = UUID()
    /// One queue per image server, so pictures from a slow or stalled server never hold up the
    /// others. A single queue across all servers let a few stuck downloads keep every picture waiting.
    private var limiters: [String: PriorityRequestLimiter] = [:]

    public init(session: URLSession? = nil) {
        ownsSession = session == nil
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.default
            configuration.urlCache = URLCache(
                memoryCapacity: 16 * 1024 * 1024, diskCapacity: 128 * 1024 * 1024, diskPath: "VesperArtwork")
            configuration.httpCookieStorage = nil
            configuration.httpMaximumConnectionsPerHost = 6
            // How long a download may go without receiving anything. Pictures are small, so a
            // connection quiet this long has most likely died, and the retry opens a new one.
            configuration.timeoutIntervalForRequest = Self.stallTimeout
            configuration.timeoutIntervalForResource = 45
            self.session = URLSession(configuration: configuration)
        }
        memory.totalCostLimit = 24 * 1024 * 1024
        memory.countLimit = 150
    }

    deinit { if ownsSession { session.invalidateAndCancel() } }

    static let stallTimeout: TimeInterval = 8

    private func limiter(for url: URL) -> PriorityRequestLimiter {
        let host = url.host?.lowercased() ?? ""
        if let limiter = limiters[host] { return limiter }
        let limiter = PriorityRequestLimiter(limit: 6, prefetchLimit: 2)
        limiters[host] = limiter
        return limiter
    }

    /// Sends the next downloads over new connections. After the network changes or the app has
    /// been away, an open connection can be dead without saying so, and every picture sent over it
    /// would wait out the stall timeout before trying again.
    public func renewConnections() async {
        #if !canImport(FoundationNetworking)
        await session.flush()
        #endif
    }

    public func clearMemory() { memory.removeAllObjects() }

    public func clearCache() async {
        generation = UUID()
        let previous = requests
        requests = SharedRequestPool()
        memory.removeAllObjects()
        await previous.cancelAll()
        session.configuration.urlCache?.removeAllCachedResponses()
    }

    func subscriberCount(for url: URL) async -> Int {
        await requests.subscriberCount(for: url.absoluteString)
    }

    public func promote(_ url: URL) async {
        await requests.promote(url.absoluteString)
        await limiter(for: url).promote(url.absoluteString)
    }

    public func data(for url: URL, priority: ArtworkPriority = .visible) async throws -> Data {
        _ = try AddonURL.http(url.absoluteString)
        try Task.checkCancellation()
        if let data = memory.object(forKey: url as NSURL) { return data as Data }
        let session = session, limiter = limiter(for: url), token = generation
        return try await requests.value(
            for: url.absoluteString, priority: priority,
            onPromotion: { await limiter.promote(url.absoluteString) }
        ) { demand in
            let queued = ArtworkTimer()
            let (data, queueTime) = try await limiter.run(key: url.absoluteString, demand: demand) {
                let queueTime = queued.milliseconds
                let (data, response) = try await HTTPTransport(
                    session: session, requestTimeout: Self.stallTimeout
                )
                .data(for: URLRequest(url: url), operation: .artwork)
                try Task.checkCancellation()
                guard (200..<300).contains(response.statusCode), !data.isEmpty else {
                    // A missing picture is told apart from a struggling server, so the view moves
                    // on to a stand-in instead of trying the same address again.
                    throw URLError(
                        ArtworkFailure.missingStatuses.contains(response.statusCode)
                            ? .fileDoesNotExist : .badServerResponse)
                }
                return (data, queueTime)
            }
            await DiagnosticRecorder.shared.recordArtwork(
                .downloadQueue, milliseconds: queueTime, priority: demand.priority)
            try Task.checkCancellation()
            try await self.finished(url, data: data, token: token)
            return data
        }
    }

    private func finished(_ url: URL, data: Data, token: UUID) throws {
        guard token == generation else { throw CancellationError() }
        memory.setObject(data as NSData, forKey: url as NSURL, cost: data.count)
    }
}
