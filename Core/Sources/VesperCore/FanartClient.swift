import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Identifies a title for a fanart.tv lookup. Films are found by TMDB or IMDb ID, series only
/// by TVDB ID.
public struct FanartTitle: Sendable, Hashable {
    let path: String

    public init?(type: String, tmdbID: Int?, imdbID: String?, tvdbID: Int?) {
        switch type {
        case "movie":
            if let tmdbID, tmdbID > 0 {
                path = "movies/\(tmdbID)"
            } else if let imdb = MediaIdentity.validIMDb(imdbID) {
                path = "movies/\(imdb)"
            } else {
                return nil
            }
        case "series":
            guard let tvdbID, tvdbID > 0 else { return nil }
            path = "tv/\(tvdbID)"
        default: return nil
        }
    }
}

public enum FanartError: LocalizedError, Equatable {
    case invalidKey, limitReached, http(Int), invalidResponse
    public var errorDescription: String? {
        switch self {
        case .invalidKey: "fanart.tv did not accept this API key."
        case .limitReached: "fanart.tv is limiting requests from this key. Try again later."
        case .http(let status): "fanart.tv returned an error (\(status))."
        case .invalidResponse: "fanart.tv returned an unexpected response."
        }
    }
}

/// Reads posters from fanart.tv under a free, user-supplied API key. Only posters marked as
/// having no language are kept, since a title page sets its own title logo over the poster.
/// Results are cached for three days.
public actor FanartClient {
    private struct Image: Decodable {
        let url: String?
        let lang: String?
        let likes: String?
    }
    private struct Response: Decodable {
        let movieposter: [Image]?
        let tvposter: [Image]?
    }
    private static let lifetime: TimeInterval = 3 * 24 * 3600
    private let session: URLSession
    private let ownsSession: Bool
    private let transport: HTTPTransport
    private let disk: ResponseCache?
    private var memory = ExpiringCache<[String]>(lifetime: FanartClient.lifetime, capacity: 256)
    private var requests = SharedRequestPool<[String]>()
    private var generation = UUID()
    /// After fanart.tv limits the key, titles wait this long before asking again.
    static let limitPause: TimeInterval = 10 * 60
    /// Keys whose limit was reached, with when to ask again.
    private var pausedUntil: [String: Date] = [:]

    public init(session: URLSession? = nil, cache: ResponseCache? = nil) {
        ownsSession = session == nil
        if let session {
            self.session = session
        } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.urlCache = nil
            configuration.httpCookieStorage = nil
            configuration.httpShouldSetCookies = false
            configuration.timeoutIntervalForRequest = 8
            configuration.timeoutIntervalForResource = 10
            // The key travels in the query, so never follow a redirect with it.
            self.session = URLSession(
                configuration: configuration, delegate: TMDBRedirectGuard(), delegateQueue: nil)
        }
        disk = cache
        transport = HTTPTransport(
            session: self.session, policy: RetryPolicy(attempts: 2, budget: 10), requestTimeout: 8)
    }

    deinit { if ownsSession { session.invalidateAndCancel() } }

    public nonisolated static func normalizedKey(_ input: String) throws -> String {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (16...64).contains(key.count), key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) })
        else { throw FanartError.invalidKey }
        return key
    }

    /// Confirms the key works by looking up a well-known film.
    public func validate(key: String) async throws {
        guard let title = FanartTitle(type: "movie", tmdbID: 550, imdbID: nil, tvdbID: nil) else { return }
        _ = try await fetch(title, key: key)
    }

    /// Textless poster URLs for a title, most liked first. Empty when fanart.tv has none.
    public func posters(for title: FanartTitle, key: String, now: Date = Date()) async throws -> [String] {
        try Task.checkCancellation()
        if let cached = memory.value(for: title.path, now: now) { return cached }
        let token = generation, requests = requests
        let diskToken = await disk?.token()
        let cached = await disk?.value([String].self, key: title.path, ttl: Self.lifetime, now: now)
        if let cached, cached.isFresh {
            guard token == generation else { throw CancellationError() }
            memory.insert(cached.value, for: title.path, now: cached.savedAt)
            return cached.value
        }
        do {
            guard Date() >= pausedUntil[key, default: .distantPast] else { throw FanartError.limitReached }
            let value = try await requests.value(for: title.path) { try await self.fetch(title, key: key) }
            try Task.checkCancellation()
            guard token == generation else { throw CancellationError() }
            memory.insert(value, for: title.path, now: now)
            await disk?.save(value, key: title.path, token: diskToken, now: now)
            return value
        } catch {
            if error as? FanartError == .limitReached, token == generation,
                Date() >= pausedUntil[key, default: .distantPast]
            {
                pausedUntil = [key: Date().addingTimeInterval(Self.limitPause)]
            }
            // While fanart.tv is down, limited or out of reach, an older answer beats none. A
            // rejected key is not hidden this way, so Settings can still report it.
            guard let cached, token == generation, !Task.isCancelled, error as? FanartError != .invalidKey,
                !(error is CancellationError)
            else { throw error }
            return cached.value
        }
    }

    public func clearCache() async throws {
        generation = UUID()
        pausedUntil = [:]
        let previous = requests
        requests = SharedRequestPool()
        memory.removeAll()
        await previous.cancelAll()
        try await disk?.removeAll()
    }

    private func fetch(_ title: FanartTitle, key: String) async throws -> [String] {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "webservice.fanart.tv"
        components.path = "/v3/\(title.path)"
        components.queryItems = [URLQueryItem(name: "api_key", value: key)]
        guard let url = components.url else { throw FanartError.invalidResponse }
        let (data, response) = try await transport.data(
            for: URLRequest(url: url), operation: .artwork, byteLimit: 1024 * 1024)
        switch response.statusCode {
        case 200: break
        case 404: return []
        case 401, 403: throw FanartError.invalidKey
        case 429: throw FanartError.limitReached
        default: throw FanartError.http(response.statusCode)
        }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data) else {
            throw FanartError.invalidResponse
        }
        return Self.textless(decoded.movieposter ?? decoded.tvposter ?? [])
    }

    /// fanart.tv marks artwork without a language as "00".
    private static func textless(_ images: [Image]) -> [String] {
        images.filter { $0.lang == "00" }
            .compactMap { image -> (url: String, likes: Int)? in
                guard let raw = image.url, let url = URL(string: raw), url.scheme == "https",
                    url.host?.lowercased() == "assets.fanart.tv"
                else { return nil }
                return (raw, Int(image.likes ?? "") ?? 0)
            }
            .enumerated().sorted { first, second in
                let (a, b) = (first.element.likes, second.element.likes)
                return a != b ? a > b : first.offset < second.offset
            }
            .map(\.element.url)
    }
}
