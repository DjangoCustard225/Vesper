import Foundation
import Observation
import VesperCore

/// What the search page shows before anything is typed. It outlives the page's own views, so clearing
/// a search brings back the same titles and pictures at once.
@MainActor @Observable
final class SearchHomeModel {
    private(set) var trending: [MediaItem] = []
    private(set) var trendingArtwork: String?
    /// A picture for each genre, by the genre's ID.
    private(set) var genreArtwork: [String: String] = [:]
    private(set) var failed = false
    private(set) var loadingTrending = false
    @ObservationIgnored private var revision: UUID?
    @ObservationIgnored private var trendingLoaded = Date.distantPast
    private static let trendingLifetime: TimeInterval = 3600
    /// One title often leads several genres. Each is pictured once, so no two tiles look the same.
    @ObservationIgnored private var pictured: Set<String> = []

    func load(from store: AppStore) async {
        guard store.tmdbCredential != nil else { return }
        await loadTrending(from: store)
        if trendingArtwork == nil { trendingArtwork = await picture(from: trending, store: store) }
        let missing = BrowseGenre.all.filter { genreArtwork[$0.id] == nil }
        guard !missing.isEmpty, !Task.isCancelled else { return }
        await ConcurrentWork.run(
            missing, limit: 3,
            operation: { genre in
                let titles = try? await store.titles(matching: genre.popular)
                return await self.picture(from: titles ?? [], store: store)
            }
        ) { index, picture in
            genreArtwork[missing[index].id] = picture
        }
    }

    /// Also asked for by Trending's own page: opened before this one had finished, it would otherwise
    /// wait for titles nobody was fetching any more.
    func loadTrending(from store: AppStore) async {
        guard store.tmdbCredential != nil else { return }
        if revision != store.tmdbRevision {
            revision = store.tmdbRevision
            trending = []
            trendingArtwork = nil
            genreArtwork = [:]
            pictured = []
        }
        let age = Date.now.timeIntervalSince(trendingLoaded)
        guard trending.isEmpty || age > Self.trendingLifetime else { return }
        loadingTrending = true
        defer { loadingTrending = false }
        do {
            let page = try await store.tmdbTrending()
            let latest = Array(
                MediaIdentity.unique(page.items).filter { $0.background != nil }.prefix(10))
            if latest.map(\.key) != trending.map(\.key) { trending = latest }
            trendingLoaded = .now
            failed = false
            // Yesterday's titles are better than none.
        } catch { if !Task.isCancelled, trending.isEmpty { failed = true } }
    }

    /// The first of these titles with a poster that has no text on it, or else a scene from one.
    private func picture(from titles: [MediaItem], store: AppStore) async -> String? {
        var scene: String?
        var tried = 0
        for title in titles where tried < 6 {
            // Other genres are choosing at the same time, so a title is claimed before it is looked at.
            guard pictured.insert(title.key).inserted else { continue }
            tried += 1
            if let poster = await store.textlessPoster(for: title) { return poster }
            guard !Task.isCancelled else {
                // The page was left. Nothing was learned about this one.
                pictured.remove(title.key)
                return nil
            }
            scene = scene ?? title.background
        }
        return scene
    }
}
