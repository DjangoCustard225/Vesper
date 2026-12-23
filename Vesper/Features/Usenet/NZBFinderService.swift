import Foundation
import Observation
import UsenetEngine
import VesperCore

@MainActor @Observable final class NZBFinderService {
    static let shared = NZBFinderService()
    private(set) var apiKey: String?
    private(set) var enabled = false
    private(set) var revision = UUID()
    @ObservationIgnored private let client = NZBFinderClient()
    /// The last few NZBs, so playing a release again, or trying it again, starts sooner and doesn't use
    /// up another download from the indexer.
    @ObservationIgnored private var recent = ExpiringCache<NZBDownload>(lifetime: 6 * 3600, capacity: 3)
    private static let packsKey = "NZBFinder.seasonPacks"
    private(set) var includeSeasonPacks =
        UserDefaults.standard.object(forKey: NZBFinderService.packsKey) as? Bool ?? true
    private static let enabledKey = "NZBFinder.enabled"
    private init() {
        apiKey = try? SecureStorage.load(.nzbfinderAPIKey)
        enabled = apiKey != nil && UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    func save(_ key: String) async throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try await client.verify(apiKey: key)
        try Task.checkCancellation()
        await client.invalidate()
        try Task.checkCancellation()
        try SecureStorage.save(key, for: .nzbfinderAPIKey)
        apiKey = key
        setEnabled(true)
    }

    /// Picks up a key a restored backup saved. A key arriving where there was none is
    /// switched on, as it would be when entered here.
    func reload() {
        let key: String?
        do { key = try SecureStorage.load(.nzbfinderAPIKey) } catch { return }
        guard key != apiKey else { return }
        let added = apiKey == nil
        apiKey = key
        setEnabled(added || enabled)
        Task { await client.invalidate() }
    }

    func setEnabled(_ value: Bool) {
        enabled = value && apiKey != nil
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        revision = UUID()
    }

    func setIncludeSeasonPacks(_ value: Bool) {
        includeSeasonPacks = value
        UserDefaults.standard.set(value, forKey: Self.packsKey)
        revision = UUID()
    }

    func remove() async throws {
        try SecureStorage.delete(.nzbfinderAPIKey)
        apiKey = nil
        setEnabled(false)
        await client.invalidate()
    }

    func search(_ context: NZBSearchContext, cursor: NZBSearchCursor?, refresh: Bool = false) async throws
        -> NZBSearchPage
    {
        guard enabled, let apiKey else { throw NZBFinderError.missingKey }
        let revision = revision
        let page = try await client.search(context, apiKey: apiKey, cursor: cursor, refresh: refresh)
        guard self.revision == revision, enabled else { throw CancellationError() }
        return page
    }

    func nzb(_ release: NZBRelease) async throws -> NZBDownload {
        // Do not spend an indexer download before playback has a usable provider.
        guard let provider = UsenetService.shared.provider else { throw UsenetError.providerRequired }
        _ = try provider.validated()
        guard enabled, let apiKey else { throw NZBFinderError.missingKey }
        if let saved = recent.value(for: release.id) { return saved }
        let revision = revision
        let bytes = try await client.download(release, apiKey: apiKey)
        guard self.revision == revision, enabled else { throw CancellationError() }
        recent.insert(bytes, for: release.id)
        return bytes
    }
}
