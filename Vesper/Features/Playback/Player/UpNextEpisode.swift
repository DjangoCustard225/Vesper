import VesperCore

extension AppStore {
    /// The one the player offers after an episode.
    func nextEpisode(
        for media: MediaItem, video: VideoSelection, knownEpisodes: [Episode],
        details: MetadataEnrichment?
    ) async throws -> Episode? {
        let known = knownEpisodes + (media.videos ?? [])
        guard
            let current = UpNext.currentEpisode(
                media: media, videoID: video.id, episode: video.episode, knownEpisodes: known)
        else { return nil }
        return try await episodeToPlay(after: current, of: media, knownEpisodes: known, details: details)
    }

    /// The next unwatched one, or simply the next while watching again.
    func episodeToPlay(
        after current: Episode, of media: MediaItem, knownEpisodes: [Episode], details: MetadataEnrichment?
    ) async throws -> Episode? {
        if !isWatched(media, episode: current),
            let next = try await nextEpisode(
                for: media, after: current, knownEpisodes: knownEpisodes, details: details)
        {
            return next
        }
        let list = try await EpisodeList(
            store: self, media: media, knownEpisodes: knownEpisodes, details: details)
        return try await UpNext.resolve(
            after: current, seasons: list.seasons, isWatched: { _ in false },
            fetchSeason: { try await list.episodes(of: $0) })
    }

    /// The one to watch after `current`. Without that, the first to come out since the show was marked as
    /// watched.
    func nextEpisode(
        for media: MediaItem, after current: Episode?, knownEpisodes: [Episode],
        details: MetadataEnrichment?
    ) async throws -> Episode? {
        let list = try await EpisodeList(
            store: self, media: media, knownEpisodes: knownEpisodes, details: details)
        guard let current else {
            return try await UpNext.firstNew(
                seasons: list.seasons, isWatched: { self.isWatched(media, episode: $0) },
                fetchSeason: { try await list.episodes(of: $0) })
        }
        return try await UpNext.resolve(
            after: current, seasons: list.seasons, isWatched: { self.isWatched(media, episode: $0) },
            fetchSeason: { try await list.episodes(of: $0) })
    }

    /// The show's first episode that is out and hasn't been watched.
    func firstUnwatchedEpisode(
        of media: MediaItem, knownEpisodes: [Episode], details: MetadataEnrichment?
    ) async throws -> Episode? {
        let list = try await EpisodeList(
            store: self, media: media, knownEpisodes: knownEpisodes, details: details)
        return try await UpNext.firstUnwatched(
            seasons: list.seasons, isWatched: { self.isWatched(media, episode: $0) },
            fetchSeason: { try await list.episodes(of: $0) })
    }
}

/// A show's episodes season by season, from its details when there are any. Stops when the metadata
/// settings change underneath, as the seasons before and after wouldn't belong together.
@MainActor private struct EpisodeList {
    let store: AppStore
    let media: MediaItem
    let knownEpisodes: [Episode]
    private let details: MetadataEnrichment?
    private let revision: String

    init(
        store: AppStore, media: MediaItem, knownEpisodes: [Episode], details: MetadataEnrichment?
    ) async throws {
        self.store = store
        self.media = media
        self.knownEpisodes = knownEpisodes
        revision = store.metadataConfigurationRevision
        var details = details
        if details == nil, store.hasMetadata(for: media) {
            do { details = try await store.enrichedMetadata(for: media) } catch is CancellationError {
                throw CancellationError()
            } catch { if knownEpisodes.isEmpty { throw error } }
        }
        self.details = details
        try Task.checkCancellation()
        guard revision == store.metadataConfigurationRevision else { throw CancellationError() }
    }

    var seasons: [Int] { (details?.seasons ?? []) + knownEpisodes.compactMap(\.season) }

    func episodes(of season: Int) async throws -> [Episode] {
        guard let details else { return knownEpisodes.filter { $0.season == season } }
        let episodes = try await store.episodes(for: media, details: details, season: season)
        guard revision == store.metadataConfigurationRevision else { throw CancellationError() }
        return episodes
    }
}
