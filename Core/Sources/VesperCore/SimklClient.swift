import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct SimklTokens: Codable, Sendable {
    public let accessToken: String
    public let refreshToken: String
    public let expiresAt: Date
}

public struct SimklDeviceCode: Decodable, Sendable {
    public let deviceCode: String
    public let userCode: String
    public let verificationURI: URL
    public let expiresIn: Int
    public let interval: Int
    enum CodingKeys: String, CodingKey {
        case deviceCode = "device_code", userCode = "user_code"
        case verificationURI = "verification_uri", expiresIn = "expires_in", interval
    }

    /// The approval page with the code already filled in.
    public var approvalURL: URL {
        verificationURI.appending(queryItems: [URLQueryItem(name: "user_code", value: userCode)])
    }
}

public struct SimklAccount: Equatable, Sendable {
    public let id: String
    public let name: String?
}

public enum SimklError: LocalizedError {
    case response, reconnect, pending, slowDown, expired, unidentified, rateLimited, rejected(Int)
    public var errorDescription: String? {
        switch self {
        case .response: "SIMKL returned an unexpected response."
        case .reconnect: "Reconnect your SIMKL account to continue."
        case .pending: "Waiting for SIMKL authorization."
        case .slowDown, .rateLimited: "SIMKL is limiting requests. Try again shortly."
        case .expired: "The sign-in code expired. Start again."
        case .unidentified: "This title or episode could not be identified for SIMKL."
        case .rejected(let code): "SIMKL could not complete the request (\(code))."
        }
    }
}

/// Account tokens belong in Keychain. The client never persists request bodies or playback URLs.
public actor SimklClient {
    public static let clientID = "1111418e74175b198ea5b7a66f7ef559f4dcd0af76f76ceb8d3e7aee0b3007c7"
    private let ownsSession: Bool
    private let session: URLSession
    /// Tries a read again after a timeout, dropped connection or server error. Writes are sent once,
    /// as the transport only repeats GET requests.
    private let transport: HTTPTransport
    private let persist: @Sendable (SimklTokens?) throws -> Void
    private var tokens: SimklTokens?
    private var generation = UUID()
    private var refresh: (id: UUID, task: Task<SimklTokens, Error>)?
    private var pendingRotation: SimklTokens?

    public init(
        tokens: SimklTokens? = nil, session: URLSession? = nil,
        persist: @escaping @Sendable (SimklTokens?) throws -> Void = { _ in }
    ) {
        ownsSession = session == nil
        self.tokens = tokens
        self.persist = persist
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 30
        let session =
            session
            ?? URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
        self.session = session
        transport = HTTPTransport(session: session, requestTimeout: 30)
    }

    deinit { if ownsSession { session.invalidateAndCancel() } }

    public func beginAuthorization() async throws -> SimklDeviceCode {
        let data = try await request(
            "oauth2/device", body: ["client_id": Self.clientID, "scope": "media:read media:write"])
        let code = try JSONDecoder().decode(SimklDeviceCode.self, from: data)
        guard code.verificationURI.scheme == "https", code.verificationURI.host == "simkl.com",
            code.verificationURI.path == "/pin", code.expiresIn > 0, code.interval > 0
        else { throw SimklError.response }
        return code
    }

    public func poll(_ code: SimklDeviceCode) async throws {
        let revision = generation
        let value = try await exchange([
            "grant_type": "urn:ietf:params:oauth:grant-type:device_code", "device_code": code.deviceCode,
        ])
        try Task.checkCancellation()
        guard revision == generation else { throw CancellationError() }
        try persist(value)
        tokens = value
        // A fresh authorization supersedes any rotated pair still waiting for a storage retry.
        pendingRotation = nil
    }

    /// Keep the same code alive across temporary disconnections while the user approves in Safari.
    public func waitForAuthorization(
        _ code: SimklDeviceCode,
        wait: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            try await Task.sleep(for: .seconds(seconds))
        }
    ) async throws {
        let revision = generation
        let deadline = Date().addingTimeInterval(Double(min(code.expiresIn, 900)))
        let minimum = Double(max(5, code.interval))
        var interval = minimum
        while Date() < deadline {
            try await wait(interval)
            try Task.checkCancellation()
            guard generation == revision else { throw CancellationError() }
            guard Date() < deadline else { throw SimklError.expired }
            do {
                try await poll(code)
                return
            } catch SimklError.pending {
                continue
            } catch SimklError.slowDown {
                interval = min(60, interval + 5)
            } catch SimklError.rateLimited {
                interval = max(60, interval)
            } catch {
                try Task.checkCancellation()
                let failure = error as NSError
                guard failure.domain == NSURLErrorDomain,
                    [
                        URLError.networkConnectionLost, .timedOut, .notConnectedToInternet,
                        .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed, .cancelled,
                    ]
                    .contains(where: { $0.rawValue == failure.code })
                else { throw error }
                interval = min(60, max(minimum, interval * 2))
            }
        }
        throw SimklError.expired
    }

    var hasTokens: Bool { tokens != nil }

    /// Takes tokens read after launch, for when Keychain was still locked as the app started.
    public func adopt(_ value: SimklTokens) {
        guard tokens == nil else { return }
        tokens = value
    }

    public func disconnect() throws {
        // Drop the unsaved rotation first so a storage failure here cannot resurrect it later.
        pendingRotation = nil
        let previous = tokens
        try persist(nil)
        generation = UUID()
        refresh?.task.cancel()
        refresh = nil
        tokens = nil
        pendingRotation = nil
        // Ends the grant on SIMKL too. Best effort: the local sign-out has already happened.
        if let previous {
            Task { _ = try? await self.request("oauth2/revoke", body: ["token": previous.refreshToken]) }
        }
    }

    public func scrobble(_ event: TraktScrobbleEvent, media: MediaItem, videoID: String) async throws {
        // SIMKL takes at most two decimals, and a Double can print more.
        let progress = event.progress.isFinite ? min(100, max(0, event.progress)) : 0
        let hundredths = Decimal(Int((progress * 100).rounded()))
        var body: [String: Any] = ["progress": NSDecimalNumber(decimal: hundredths / 100)]
        body[media.type == "movie" ? "movie" : "show"] = try Self.identity(media)
        if media.type == "series" {
            guard let episode = TraktClient.episode(videoID) else { throw SimklError.unidentified }
            body["episode"] = ["season": episode.season, "number": episode.number]
        }
        let payload = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        do {
            data = try await authorized("scrobble/\(event.action.rawValue)", payload: payload)
        } catch SimklError.rejected(409) where event.action == .stop {
            // Already recorded within the past hour.
            return
        }
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            let action = result["action"] as? String,
            ["start", "pause", "stop", "scrobble"].contains(action)
        else { throw SimklError.response }
    }

    public func setWatched(_ watched: Bool, media: MediaItem, videoID: String?) async throws {
        var item = try Self.identity(media)
        if media.type == "series", let videoID {
            guard let episode = TraktClient.episode(videoID) else { throw SimklError.unidentified }
            item["seasons"] = [["number": episode.season, "episodes": [["number": episode.number]]]]
        }
        let payload = try JSONSerialization.data(withJSONObject: [
            media.type == "movie" ? "movies" : "shows": [item]
        ])
        let data = try await authorized(watched ? "sync/history" : "sync/history/remove", payload: payload)
        struct Counts: Decodable {
            let movies: Int?
            let shows: Int?
            let episodes: Int?
            var values: [Int] { [movies, shows, episodes].compactMap { $0 } }
        }
        guard let result = try JSONSerialization.jsonObject(with: data) as? [String: Any],
            result["error"] == nil,
            let counts = result[watched ? "added" : "deleted"] as? [String: Any],
            let encoded = try? JSONSerialization.data(withJSONObject: counts),
            let decoded = try? JSONDecoder().decode(Counts.self, from: encoded),
            !decoded.values.isEmpty, decoded.values.allSatisfy({ $0 >= 0 })
        else { throw SimklError.response }
        if let raw = result["not_found"] {
            guard let missing = raw as? [String: [Any]] else { throw SimklError.response }
            if missing.values.contains(where: { !$0.isEmpty }) { throw SimklError.unidentified }
        }
    }

    public func account() async throws -> SimklAccount {
        let data = try await get("users/settings")
        let root = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard let account = root?["account"] as? [String: Any], let id = account["id"], !(id is NSNull) else {
            throw SimklError.response
        }
        let name = (root?["user"] as? [String: Any])?["name"] as? String
        return SimklAccount(id: String(describing: id), name: name?.isEmpty == false ? name : nil)
    }

    public func get(_ path: String, query: [URLQueryItem] = []) async throws -> Data {
        try await authorized(path, payload: Data(), method: "GET", query: query)
    }

    /// Sends a request as the signed-in account. If SIMKL rejects a token that hasn't reached its
    /// expiry, such as one replaced elsewhere, it's refreshed once and the request tried again.
    private func authorized(
        _ path: String, payload: Data, method: String = "POST", query: [URLQueryItem] = []
    ) async throws -> Data {
        let token = try await accessToken()
        do {
            return try await request(path, payload: payload, token: token, method: method, query: query)
        } catch SimklError.reconnect {
            let refreshed = try await accessToken(replacing: token)
            return try await request(path, payload: payload, token: refreshed, method: method, query: query)
        }
    }

    static func identity(_ media: MediaItem) throws -> [String: Any] {
        guard media.type == "movie" || media.type == "series" else { throw SimklError.unidentified }
        var ids: [String: Any] = [:]
        if let imdb = MediaIdentity.validIMDb(media.imdbID) ?? MediaIdentity.validIMDb(media.id) {
            ids["imdb"] = imdb
        }
        if let tmdb = MediaIdentity.tmdbID(media), tmdb > 0 { ids["tmdb"] = tmdb }
        if let tvdb = MediaIdentity.tvdbID(media), tvdb > 0 { ids["tvdb"] = tvdb }
        guard !ids.isEmpty else { throw SimklError.unidentified }
        return ["ids": ids]
    }

    /// The current access token, refreshed first when it's about to expire or when `replacing` is
    /// the token SIMKL just rejected.
    private func accessToken(replacing rejected: String? = nil) async throws -> String {
        guard let tokens else { throw SimklError.reconnect }
        if let rejected, tokens.accessToken != rejected { return tokens.accessToken }
        if rejected == nil, tokens.expiresAt.timeIntervalSinceNow > 60 { return tokens.accessToken }
        let revision = generation
        if refresh == nil {
            let task = Task { try await self.rotate(tokens, generation: revision) }
            refresh = (UUID(), task)
        }
        let current = refresh!
        defer { if refresh?.id == current.id { refresh = nil } }
        let value = try await current.task.value
        try Task.checkCancellation()
        guard revision == generation else { throw CancellationError() }
        return value.accessToken
    }

    private func rotate(_ previous: SimklTokens, generation revision: UUID) async throws -> SimklTokens {
        let value: SimklTokens
        if let pendingRotation {
            value = pendingRotation
        } else {
            do {
                value = try await exchange([
                    "grant_type": "refresh_token", "refresh_token": previous.refreshToken,
                ])
            } catch SimklError.rejected(let status) where status == 400 {
                // `invalid_grant`: the sign-in was revoked or has lapsed.
                throw SimklError.reconnect
            }
        }
        try Task.checkCancellation()
        guard revision == generation else { throw CancellationError() }
        // Keep the rotated pair for a storage retry; never reuse its now-retired refresh token.
        pendingRotation = value
        try persist(value)
        tokens = value
        pendingRotation = nil
        return value
    }

    private func exchange(_ fields: [String: String]) async throws -> SimklTokens {
        var body = fields
        body["client_id"] = Self.clientID
        let data = try await request("oauth2/token", body: body)
        struct Response: Decodable {
            let access_token: String
            let refresh_token: String
            let expires_in: Int
            let scope: String
        }
        let value = try JSONDecoder().decode(Response.self, from: data)
        guard !value.access_token.isEmpty, !value.refresh_token.isEmpty, value.expires_in > 0,
            value.scope.split(separator: " ").contains("media:write")
        else { throw SimklError.reconnect }
        return SimklTokens(
            accessToken: value.access_token, refreshToken: value.refresh_token,
            expiresAt: Date().addingTimeInterval(Double(value.expires_in)))
    }

    /// Sign-in requests, which SIMKL takes as form fields.
    private func request(_ path: String, body: [String: String]) async throws -> Data {
        var form = URLComponents()
        form.queryItems = body.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        // `+` would otherwise be read as a space.
        let encoded = (form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        return try await request(
            path, payload: Data(encoded.utf8), contentType: "application/x-www-form-urlencoded")
    }

    private static let appVersion =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.5"

    private func request(
        _ path: String, payload: Data, token: String? = nil, method: String = "POST",
        query: [URLQueryItem] = [], contentType: String = "application/json"
    ) async throws -> Data {
        var url = URLComponents(string: "https://api.simkl.com/\(path)")!
        url.queryItems = [
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "app-name", value: "Vesper"),
            URLQueryItem(name: "app-version", value: Self.appVersion),
        ]
        url.queryItems! += query
        var request = URLRequest(url: url.url!)
        request.httpMethod = method
        request.httpBody = method == "GET" ? nil : payload
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        request.setValue("Vesper/" + Self.appVersion, forHTTPHeaderField: "User-Agent")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await transport.data(
            for: request, operation: .simkl, byteLimit: 64 * 1024 * 1024)
        try Task.checkCancellation()

        guard (200..<300).contains(response.statusCode) else {
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            switch object?["error"] as? String {
            case "authorization_pending": throw SimklError.pending
            case "slow_down": throw SimklError.slowDown
            case "expired_token": throw SimklError.expired
            // One update at a time for each account; sent with status 400, not 429.
            case "RATE_LIMIT", "rate_limit": throw SimklError.rateLimited
            case "id_err": throw SimklError.unidentified
            default: break
            }
            if response.statusCode == 401 { throw SimklError.reconnect }
            if response.statusCode == 429 { throw SimklError.rateLimited }
            throw SimklError.rejected(response.statusCode)
        }
        return data
    }
}
