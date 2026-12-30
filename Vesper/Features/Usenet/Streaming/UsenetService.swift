import Foundation
import Observation
import UsenetEngine
import VesperCore

@MainActor @Observable final class UsenetService {
    static let shared = UsenetService()
    private(set) var provider: UsenetProvider?
    private(set) var backupProviders: [UsenetProvider] = []
    private(set) var storageError: String?
    private var token: UUID?
    private var session: UsenetSession?
    private var server: UsenetHTTPServer?
    private var pool: FallbackArticleSource?
    private var opened: ContinuousClock.Instant?
    /// Connections opened while a list of sources is on screen, for whichever one is chosen.
    private var ready: (providers: [UsenetProvider], pool: FallbackArticleSource, expiry: Task<Void, Never>)?
    private let root: URL
    private let cleanup: Task<Void, Never>
    private init() {
        do { provider = try SecureStorage.load(.usenetProvider) } catch {
            storageError = error.localizedDescription
        }
        do { backupProviders = try SecureStorage.load(.usenetBackupProviders) ?? [] } catch {
            storageError = error.localizedDescription
        }
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "UsenetStreaming", directoryHint: .isDirectory)
        self.root = root
        cleanup = Task.detached {
            try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            for url
                in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil))
                ?? []
            {
                if UUID(uuidString: url.lastPathComponent) != nil {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }
        raiseConnectionsOnce()
    }

    /// One-time move of saved providers to the 50-connection default. The pool lowers the count
    /// on its own if a provider allows fewer, and the Settings value can still be changed.
    private func raiseConnectionsOnce() {
        let flag = "usenetConnectionsRaisedTo50"
        guard storageError == nil, !UserDefaults.standard.bool(forKey: flag) else { return }
        let target = UsenetProvider.defaultConnections
        do {
            if var primary = provider, primary.connections < target {
                primary.connections = target
                try save(primary)
            }
            let raised = backupProviders.map { backup in
                var backup = backup
                backup.connections = max(backup.connections, target)
                return backup
            }
            if raised != backupProviders { try saveBackupProviders(raised) }
            UserDefaults.standard.set(true, forKey: flag)
        } catch {
            storageError = error.localizedDescription
        }
    }

    func save(_ value: UsenetProvider) throws {
        let validated = try value.validated()
        try SecureStorage.save(validated, for: .usenetProvider)
        provider = validated
        storageError = nil
    }

    func removeProvider() throws {
        try SecureStorage.delete(.usenetProvider)
        provider = nil
        storageError = nil
    }

    /// Picks up providers a restored backup saved.
    func reload() {
        do {
            let primary = try SecureStorage.load(.usenetProvider)
            let backups = try SecureStorage.load(.usenetBackupProviders) ?? []
            provider = primary
            backupProviders = backups
            storageError = nil
        } catch {
            // Unreadable while locked: keep the providers already loaded.
        }
    }

    func saveBackupProviders(_ providers: [UsenetProvider]) throws {
        let values = try providers.map { try $0.validated() }
        try SecureStorage.save(values, for: .usenetBackupProviders)
        backupProviders = values
    }

    func test(_ value: UsenetProvider) async throws {
        let pool = try NNTPPool(provider: value.validated())
        do {
            try await pool.test()
            try Task.checkCancellation()
        } catch {
            await pool.stop()
            throw error
        }
        await pool.stop()
    }

    /// Finds the videos in a release and gets ready to stream one, in place of whatever was open.
    ///
    /// `token` stands for this attempt. Another can start while this one waits, and then this one stops at
    /// its next `check`.
    func prepare(
        token: UUID, source: StreamSource? = nil, data: Data? = nil, name: String? = nil,
        passwords: [String] = [], episodeTarget: UsenetEpisodeTarget? = nil,
        onStage: (@MainActor (UsenetPreparationStage) -> Void)? = nil
    ) async throws -> [UsenetVideo] {
        var prepared = false
        defer { if !prepared { DownloadManager.shared.releaseUsenetPlayback(token) } }
        await closePrevious(for: token)
        await cleanup.value
        try check(token)
        try await DownloadManager.shared.reserveUsenetPlayback(token)
        try check(token)

        let providers = try UsenetProvider.selection(
            servers: source?.servers ?? [], saved: provider, backups: backupProviders)
        // Open connections while the NZB downloads and the files are checked, so logins are
        // finished before the first article is needed.
        let pool = try takeReady(for: providers) ?? FallbackArticleSource(providers: providers)
        self.pool = pool
        Task { await pool.warm(Self.warmConnections) }

        let manifest = try await manifest(
            source: source, data: data, name: name, passwords: passwords, onStage: onStage)
        try check(token)
        onStage?(.checkingFiles)

        // An add-on that names the file knows better than the episode number.
        let namesFile = source?.fileIdx != nil || source?.fileMustInclude != nil
        let free = await Task.detached { StreamingCacheFiles.freeSpace() }.value
        try check(token)
        let session = try UsenetSession(
            manifest: manifest, source: pool,
            cacheDirectory: root.appending(path: token.uuidString, directoryHint: .isDirectory),
            cacheLimit: StreamingCache.usenetBytes(free: free),
            episodeTarget: namesFile ? nil : episodeTarget)
        self.session = session
        let catalog = try await session.catalog(
            includingAuxiliaryVideos: source?.fileIdx != nil, selectedVideoIndex: source?.fileIdx)
        try Task.checkCancellation()
        guard self.token == token else {
            await session.stop()
            throw CancellationError()
        }
        let videos = try UsenetSelection.candidates(
            catalog, fileIndex: nil, pattern: source?.fileMustInclude)
        prepared = true
        return videos
    }

    private func check(_ token: UUID) throws {
        try Task.checkCancellation()
        guard self.token == token else { throw CancellationError() }
    }

    private func closePrevious(for token: UUID) async {
        let oldToken = self.token, oldServer = server, oldSession = session, oldPool = pool
        self.token = token
        server = nil
        session = nil
        pool = nil
        opened = nil
        await oldServer?.stop()
        await oldSession?.stop()
        await oldPool?.stop()
        if let oldToken { DownloadManager.shared.releaseUsenetPlayback(oldToken) }
    }

    /// The release's list of articles, from `data` or the source's link.
    private func manifest(
        source: StreamSource?, data: Data?, name: String?, passwords: [String],
        onStage: (@MainActor (UsenetPreparationStage) -> Void)?
    ) async throws -> NZBManifest {
        let bytes: Data
        var passwords = passwords
        if let data {
            bytes = data
        } else if let link = source?.nzbUrl {
            onStage?(.fetchingNZB)
            let download = try await Self.fetch(try AddonURL.http(link))
            bytes = download.data
            if let password = download.password { passwords.append(password) }
        } else {
            throw UsenetError.invalidNZB
        }
        let hints = passwords, title = name ?? source?.title ?? source?.name
        return try await Task.detached {
            try NZBManifest.parse(bytes, name: title, passwords: hints)
        }.value
    }

    func open(_ video: UsenetVideo, token: UUID, onFailure: @escaping @MainActor @Sendable (String) -> Void)
        async throws -> URL
    {
        guard self.token == token, let session else { throw UsenetError.cancelled }
        // The player reads the file's start and, for most containers, its index at the end first.
        Task { await session.warmUp(video: video) }
        opened = ContinuousClock.now
        let server = UsenetHTTPServer()
        self.server = server
        let url = try await server.start(video: video, session: session) { [weak self] error in
            Task { @MainActor in if self?.token == token { onFailure(error.localizedDescription) } }
        }
        guard self.token == token else {
            await server.stop()
            throw CancellationError()
        }
        return url
    }

    func stop(_ token: UUID?) async {
        guard let token, token == self.token else { return }
        let oldServer = server, oldSession = session, oldPool = pool
        self.token = nil
        server = nil
        session = nil
        pool = nil
        await oldServer?.stop()
        if let oldSession, let started = opened {
            await Self.record(oldSession, pool: oldPool, since: started)
        }
        opened = nil
        await oldSession?.stop()
        await oldPool?.stop()
        DownloadManager.shared.releaseUsenetPlayback(token)
    }
    private static let warmConnections = 20

    /// Signs in to the provider ahead of a choice, which otherwise takes several round trips after it.
    /// Providers limit connections per account, so downloads in progress keep them all to themselves.
    func warmUp() {
        guard token == nil, ready == nil, provider != nil, !DownloadManager.shared.isDownloadingFromUsenet,
            let providers = try? UsenetProvider.selection(
                servers: [], saved: provider, backups: backupProviders),
            let pool = try? FallbackArticleSource(providers: providers)
        else { return }
        Task { await pool.warm(Self.warmConnections) }
        // Providers drop quiet connections, so ones nobody used are closed.
        let expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled else { return }
            self?.ready = nil
            await pool.stop()
        }
        ready = (providers, pool, expiry)
    }

    private func takeReady(for providers: [UsenetProvider]) -> FallbackArticleSource? {
        guard let ready else { return nil }
        self.ready = nil
        ready.expiry.cancel()
        guard ready.providers == providers else {
            Task { await ready.pool.stop() }
            return nil
        }
        return ready.pool
    }

    /// Saves how the session performed to the exportable diagnostics log.
    private static func record(
        _ session: UsenetSession, pool: FallbackArticleSource?, since: ContinuousClock.Instant
    )
        async
    {
        let stats = await session.statistics
        guard stats.cache.articles > 0 else { return }
        func milliseconds(_ value: Duration) -> Int {
            Int(value.components.seconds * 1000 + value.components.attoseconds / 1_000_000_000_000_000)
        }
        let summary = UsenetStreamDiagnostics(
            firstReadMilliseconds: stats.firstRead.map(milliseconds),
            articles: stats.cache.articles, megabytes: Double(stats.cache.bytes) / 1_048_576,
            averageArticleMilliseconds: milliseconds(stats.cache.averageFetch), hedges: stats.cache.hedges,
            hedgeWins: stats.cache.hedgeWins, slowReads: stats.slowReads, spilled: stats.cache.spilled,
            connections: await pool?.connectionLimit ?? 0,
            playbackMegabitsPerSecond: stats.playbackRate.map { $0 * 8 / 1_000_000 })
        await DiagnosticRecorder.shared.recordUsenet(
            summary, milliseconds: milliseconds(since.duration(to: .now)))
    }

    nonisolated static func fetch(_ url: URL) async throws -> NZBDownload {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 45)
        // Read as chunks arrive. Iterating a byte at a time held up large season packs before playback.
        let data: Data, response: HTTPURLResponse
        do {
            (data, response) = try await BoundedDownload.data(
                for: request, session: session, limit: 16 * 1024 * 1024)
        } catch let error as URLError where error.code == .dataLengthExceedsMaximum {
            throw UsenetError.invalidNZB
        }
        guard response.statusCode == 200 else { throw UsenetError.invalidNZB }
        return NZBDownload(data: data, password: response.value(forHTTPHeaderField: "x-dnzb-password"))
    }

    nonisolated static func importFile(_ url: URL) throws -> Data {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 16 * 1024 * 1024 + 1) ?? Data()
        guard !data.isEmpty, data.count <= 16 * 1024 * 1024 else { throw UsenetError.invalidNZB }
        return data
    }
}
