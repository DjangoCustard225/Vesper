import Foundation
import VesperCore

/// Clearing and refreshing what the services sent.
extension AppStore {
    func metadataRevision(for ids: [String?]) -> String {
        ids.compactMap { $0 }.sorted().compactMap { cacheVersions.version(of: $0)?.uuidString }.joined()
    }

    func clearCache() async throws {
        guard !isClearingCache else { return }
        isClearingCache = true
        defer { isClearingCache = false }
        cacheUpdateTask?.cancel()
        cacheUpdateTask = nil
        pendingCacheUpdates = []
        home.cancel()
        // Old requests keep their own client; they cannot refill the new client's memory.
        let previous = tmdbClient
        let previousTVDB = tvdbClient
        tvdbClient = TVDBClient(cache: tvdbCache)
        tmdbClient = TMDBClient(cache: tmdbCache)
        tvdbRevision = UUID()
        var failed = false
        addonDetails.removeAll()
        forgetTitlePages()
        do { try await client.clearCache() } catch { failed = true }
        do { try await previous.clearCache() } catch { failed = true }
        do { try await previousTVDB.clearCache() } catch { failed = true }
        do { try await detailPosters.clearCache() } catch { failed = true }
        do { try await introClient.clearCache() } catch { failed = true }
        do { try await ratingsClient.clearCache() } catch { failed = true }
        await ArtworkPipeline.shared.clearCache()
        CacheMaintenance.clearedByHand()
        cacheVersions.reset()
        tmdbRevision = UUID()
        home.cancel()
        if failed { throw CacheClearingError.incomplete }
    }

    func metadataDidRefresh(_ update: MetadataUpdate) {
        guard !isClearingCache else { return }
        forgetTitlePages(madeFrom: update.cacheID)
        pendingCacheUpdates.insert(update.cacheID)
        cacheUpdateTask?.cancel()
        cacheUpdateTask = Task {
            do {
                try await Task.sleep(for: .milliseconds(200))
                try Task.checkCancellation()
            } catch {
                return
            }
            let ids = pendingCacheUpdates
            pendingCacheUpdates = []
            cacheVersions.renew(ids)
            cacheChanges = MetadataChanges(ids: ids)
            cacheUpdateTask = nil
            home.refresh(cacheIDs: ids)
        }
    }

    /// Drops the pages made from an answer that has since been refreshed. The rest stay readied.
    private func forgetTitlePages(madeFrom cacheID: String) {
        let titles = titlePageSources.titles(madeFrom: cacheID)
        guard !titles.isEmpty else { return }
        let isTheirs = { (key: String) in titles.contains { key.hasPrefix($0 + "|") } }
        PreparedTitleModels.remove(titles)
        artworkMemory.removeAll(where: isTheirs)
        enrichmentMemory.removeAll(where: isTheirs)
        episodeMemory.removeAll(where: isTheirs)
    }

    private func forgetTitlePages() {
        titlePageSources.removeAll()
        PreparedTitleModels.removeAll()
        artworkMemory.removeAll()
        enrichmentMemory.removeAll()
        episodeMemory.removeAll()
        relatedMemory.removeAll()
    }
}

private enum CacheClearingError: LocalizedError {
    case incomplete

    var errorDescription: String? { "Some cached files couldn’t be cleared. Try again." }
}
