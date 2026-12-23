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
                memoryCapacity: 16 * 1024 * 1024, diskCapacity: 256 * 1024 * 1024, diskPath: "VesperArtwork")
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

    /// How long each try waits for a server that has gone quiet. The first gives up soonest, as a
    /// connection that died looks the same as a slow one, and a new one usually answers at once.
    static let stallTimeouts: [TimeInterval] = [5, 8, 12]
    static let stallTimeout: TimeInterval = 12

    private func limiter(for url: URL) -> PriorityRequestLimiter {
        let host = url.host?.lowercased() ?? ""
        if let limiter = limiters[host] { return limiter }
        // TMDB answers any number over one connection. An add-on's server may be somebody's own.
        let limiter =
            host == "image.tmdb.org"
            ? PriorityRequestLimiter(limit: 10, prefetchLimit: 4)
            : PriorityRequestLimiter(limit: 6, prefetchLimit: 2)
        limiters[host] = limiter
        return limiter
    }

    /// Sends the next downloads over new connections.
    public func renewConnections() async { await session.renewConnections() }

    /// Opens a connection to TMDB's picture server before the first picture is wanted. Connecting takes
    /// several round trips, which can be done while the lists of titles are still loading.
    public func connectToTMDB() async {
        guard let url = URL(string: "https://image.tmdb.org/") else { return }
        var request = URLRequest(
            url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData, timeoutInterval: 5)
        request.httpMethod = "HEAD"
        _ = try? await session.data(for: request)
    }

    /// Deletes the pictures kept on disk. What is on screen, and downloads under way, carry on.
    public func clearSavedPictures() {
        session.configuration.urlCache?.removeAllCachedResponses()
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
                let (data, response) = try await self.download(url, session: session)
                try Task.checkCancellation()
                guard (200..<300).contains(response.statusCode), !data.isEmpty else {
                    // A missing picture is told apart from a struggling server, so the view doesn't
                    // keep trying an address that has nothing to give.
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

    private nonisolated func download(_ url: URL, session: URLSession) async throws -> (Data, HTTPURLResponse)
    {
        var request = URLRequest(url: url)
        // A TMDB address always means the same picture, so a saved copy never needs checking.
        if url.host == "image.tmdb.org" { request.cachePolicy = .returnCacheDataElseLoad }
        for (attempt, timeout) in Self.stallTimeouts.enumerated() {
            do {
                // Server errors are retried in there; failures to connect are retried here.
                let result = try await HTTPTransport(
                    session: session, policy: RetryPolicy(attempts: 3, connectionAttempts: 1),
                    requestTimeout: timeout
                ).data(for: request, operation: .artwork)
                return result
            } catch {
                guard ArtworkFailure.isConnectionFailure(error) else {
                    if let saved = Self.saved(request, in: session) { return saved }
                    throw error
                }
                // A copy saved earlier beats another wait, however old it is.
                if let saved = Self.saved(request, in: session) { return saved }
                guard attempt + 1 < Self.stallTimeouts.count else { throw error }
                await session.renewConnections()
                try Task.checkCancellation()
            }
        }
        throw URLError(.timedOut)
    }

    private static func saved(_ request: URLRequest, in session: URLSession) -> (Data, HTTPURLResponse)? {
        guard let cached = session.configuration.urlCache?.cachedResponse(for: request),
            let response = cached.response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
            !cached.data.isEmpty
        else { return nil }
        return (cached.data, response)
    }

    private func finished(_ url: URL, data: Data, token: UUID) throws {
        guard token == generation else { throw CancellationError() }
        memory.setObject(data as NSData, forKey: url as NSURL, cost: data.count)
    }
}
