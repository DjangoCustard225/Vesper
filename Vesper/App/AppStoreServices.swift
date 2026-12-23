import Foundation
import VesperCore

/// Keys for the services that supply details, ratings and subtitles.
extension AppStore {
    func hasMetadata(for item: MediaItem) -> Bool {
        tmdbCredential != nil || (item.type == "series" && tvdbCredentials != nil)
    }
    func saveMDBListKey(_ input: String) async throws {
        let key = try MDBListClient.normalizedKey(input)
        // Verify before replacing a working saved key.
        try await MDBListClient().validate(key: key)
        try Task.checkCancellation()
        try SecureStorage.save(key, for: .mdblistKey)
        mdblistKey = key
    }

    func removeMDBListKey() throws {
        try SecureStorage.delete(.mdblistKey)
        mdblistKey = nil
    }

    /// IMDb, Rotten Tomatoes and Letterboxd scores for a title, or nil without an MDBList key.
    func ratings(for media: MediaItem, details: MetadataEnrichment?) async -> TitleRatings? {
        guard let key = mdblistKey,
            let title = RatingsTitle(
                type: media.type,
                imdbID: MediaIdentity.validIMDb(media.imdbID) ?? MediaIdentity.validIMDb(details?.imdbID)
                    ?? MediaIdentity.validIMDb(media.id),
                tmdbID: details?.tmdbID ?? media.tmdbID)
        else { return nil }
        return try? await ratingsClient.ratings(for: title, key: key)
    }

    func saveSubDLKey(_ input: String) async throws {
        let key = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // Verify before replacing a working saved key.
        try await SubDLClient(key: key).validate()
        try Task.checkCancellation()
        try SecureStorage.save(key, for: .subdlAPIKey)
        subdlConfigured = true
    }

    func removeSubDLKey() throws {
        try SecureStorage.delete(.subdlAPIKey)
        subdlConfigured = false
    }

    func saveTMDBCredential(_ input: String) async throws {
        let credential = try TMDBClient.normalizedCredential(input)
        // Verify before replacing a working saved key.
        try await TMDBClient().validate(credential: credential)
        try Task.checkCancellation()
        try SecureStorage.save(credential, for: .tmdbCredential)
        useTMDBCredential(credential)
    }

    /// The person's own TMDB key, or nil while the built-in one is in use.
    var ownTMDBCredential: String? { tmdbCredential == BuiltInKeys.tmdb ? nil : tmdbCredential }

    /// Goes back to the built-in key.
    func removeTMDBCredential() throws {
        try SecureStorage.delete(.tmdbCredential)
        useTMDBCredential(BuiltInKeys.tmdb)
    }

    /// Starts over with a new client, so nothing in flight under the old key is kept.
    private func useTMDBCredential(_ credential: String?) {
        let previous = tmdbClient
        tmdbClient = TMDBClient(cache: tmdbCache)
        tmdbCredential = credential
        tmdbRevision = UUID()
        home.cancel()
        Task { await previous.invalidate() }
    }

    /// Picks up keys a restored backup saved. They were verified before, so they're used as they are.
    func reloadCredentials() {
        let keychain = SecureStorage.snapshot()
        // The saved value, which may be none, or nil if it couldn't be read.
        func stored<Value>(_ key: SecureStorage.Key<Value>) -> Value?? {
            do { return .some(try keychain.load(key)) } catch { return .none }
        }
        if case .some(let saved) = stored(.tmdbCredential) {
            let credential = saved ?? BuiltInKeys.tmdb
            if credential != tmdbCredential { useTMDBCredential(credential) }
        }
        if case .some(let key) = stored(.mdblistKey), key != mdblistKey { mdblistKey = key }
        if case .some(let key) = stored(.subdlAPIKey) { subdlConfigured = key != nil }
        if case .some(let credentials) = stored(.tvdbCredentials), credentials != tvdbCredentials {
            tvdbCredentialRequest = UUID()
            let previous = tvdbClient
            tvdbClient = TVDBClient(cache: tvdbCache)
            tvdbCredentials = credentials
            tvdbRevision = UUID()
            Task { await previous.invalidate() }
        }
        NZBFinderService.shared.reload()
        UsenetService.shared.reload()
    }

    /// Title requests go over new connections after the network changes or Vesper has been away.
    func renewConnections() async {
        await tmdbClient.renewConnections()
        await tvdbClient.renewConnections()
        await client.renewConnections()
    }

    func saveTVDBCredentials(apiKey: String, pin: String) async throws {
        let credentials = try TVDBCredentials(apiKey: apiKey, pin: pin)
        let request = UUID()
        tvdbCredentialRequest = request
        let candidate = TVDBClient(cache: tvdbCache)
        try await candidate.validate(credentials: credentials)
        try Task.checkCancellation()
        guard tvdbCredentialRequest == request else { throw CancellationError() }
        try SecureStorage.save(credentials, for: .tvdbCredentials)
        let previous = tvdbClient
        tvdbClient = candidate
        tvdbCredentials = credentials
        tvdbRevision = UUID()
        await previous.invalidate()
    }

    func removeTVDBCredentials() throws {
        try SecureStorage.delete(.tvdbCredentials)
        tvdbCredentialRequest = UUID()
        tvdbCredentials = nil
        let previous = tvdbClient
        tvdbClient = TVDBClient(cache: tvdbCache)
        tvdbRevision = UUID()
        Task { await previous.invalidate() }
    }

    func withTVDB<Result>(_ operation: (TVDBClient, TVDBCredentials) async throws -> Result)
        async throws -> Result
    {
        guard !isClearingCache else { throw CancellationError() }
        guard let credentials = tvdbCredentials else { throw TVDBError.invalidCredential }
        let revision = metadataConfigurationRevision
        let result = try await operation(tvdbClient, credentials)
        try Task.checkCancellation()
        guard !isClearingCache, metadataConfigurationRevision == revision else { throw CancellationError() }
        return result
    }

    // Every TMDB operation uses one credential snapshot and discards results
    // if Settings replaced that credential while a request was in flight.
    func withTMDB<Result>(_ operation: (TMDBClient, String) async throws -> Result) async throws
        -> Result
    {
        guard !isClearingCache else { throw CancellationError() }
        guard let credential = tmdbCredential else { throw TMDBError.invalidCredential }
        let revision = tmdbRevision
        let result = try await operation(tmdbClient, credential)
        try Task.checkCancellation()
        guard !isClearingCache, revision == tmdbRevision else { throw CancellationError() }
        return result
    }
}
