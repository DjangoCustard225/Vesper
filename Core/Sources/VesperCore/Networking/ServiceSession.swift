import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Follows a redirect only to an address it was told to allow. By default that's none, so a key or
/// sign-in in a request never travels on to somewhere else.
final class RedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    private let allows: @Sendable (URL) -> Bool

    init(allows: @escaping @Sendable (URL) -> Bool = { _ in false }) { self.allows = allows }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(request.url.map(allows) == true ? request : nil)
    }
}

extension URLSession {
    /// A session for one service's API. It keeps no cookies and no cache of its own; the clients cache
    /// what they decode.
    static func service(
        requestTimeout: TimeInterval = 60, resourceTimeout: TimeInterval? = nil,
        connectionsPerHost: Int? = nil, redirects: RedirectGuard = RedirectGuard()
    ) -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.timeoutIntervalForRequest = requestTimeout
        if let resourceTimeout { configuration.timeoutIntervalForResource = resourceTimeout }
        if let connectionsPerHost { configuration.httpMaximumConnectionsPerHost = connectionsPerHost }
        return URLSession(configuration: configuration, delegate: redirects, delegateQueue: nil)
    }

    /// Sends the next requests over new connections. After the network changes or the app has been
    /// away, an open connection can be dead without saying so, and a request sent over it would wait
    /// out its timeout before trying again.
    func renewConnections() async {
        #if !canImport(FoundationNetworking)
        await flush()
        #endif
    }
}
