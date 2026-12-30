import Foundation
import Observation

public struct DetailPlaybackChoice: Sendable {
    public let id: String
    public let title: String?
    public let embedded: [StreamSource]?
    public let episode: Episode?

    public init(id: String, title: String? = nil, embedded: [StreamSource]? = nil, episode: Episode? = nil) {
        self.id = id
        self.title = title
        self.embedded = embedded
        self.episode = episode
    }
}

/// Loads a title page: the add-on's details, then TMDB's, then a season's episodes and the one to play.
///
/// Each of these can be asked for again before it is done, so each has an ID that changes with every
/// request. A result is only used if its ID is still the current one.
@MainActor @Observable
public final class DetailLoadingController {
    public let item: MediaItem
    public private(set) var full: MediaItem?
    public private(set) var loading = false
    public private(set) var error: String?
    public var season: Int?
    public private(set) var enrichment: MetadataEnrichment?
    public private(set) var enriching = false
    public private(set) var metadataError: String?
    public private(set) var seasonLoading = false
    public private(set) var seasonError: String?
    public private(set) var seasonEpisodes: [Episode] = []
    /// The one Play starts.
    public private(set) var initialEpisode: Episode?
    /// The show's first, once there is nothing new left to watch.
    private var replayEpisode: Episode?
    /// The one the row of episodes opens on.
    public private(set) var shelfEpisode: Episode?
    /// Whether every episode that is out has been watched. Nil until that is known, and while one is
    /// partway.
    public private(set) var isFinished: Bool?
    public private(set) var selectingInitialEpisode = false
    public private(set) var initialEpisodeError: String?
    @ObservationIgnored private var resolvedInitialEpisode = false
    @ObservationIgnored private var userSelectedSeason = false
    @ObservationIgnored private var initialEpisodeRequestID = UUID()
    @ObservationIgnored private let startPlayback: Bool
    @ObservationIgnored private let resumeRecord: WatchRecord?
    @ObservationIgnored private var didStartPlayback = false
    @ObservationIgnored private var generation = UUID()
    @ObservationIgnored private var enrichmentRequestID = UUID()
    @ObservationIgnored private var seasonRequestID = UUID()
    @ObservationIgnored private var loadedContext: String?

    public init(item: MediaItem, startPlayback: Bool = false, resumeRecord: WatchRecord? = nil) {
        self.item = item
        self.startPlayback = startPlayback
        self.resumeRecord = resumeRecord
    }

    public var media: MediaItem { full ?? item }

    /// Whether this model already finished loading under the given configuration.
    public func isLoaded(for context: String) -> Bool { loadedContext == context }

    public var isLive: Bool { media.type == "tv" || media.behaviorHints?.isLive == true }

    public var seasons: [Int] {
        if let enrichment, !enrichment.seasons.isEmpty { return enrichment.seasons }
        return Array(Set((media.videos ?? []).compactMap(\.season))).sorted()
    }

    public var episodes: [Episode] {
        (enrichment?.mediaType == "tv" ? seasonEpisodes : media.videos ?? [])
            .filter { season == nil || $0.season == season }
            .sorted {
                if $0.season != $1.season { return ($0.season ?? 0) < ($1.season ?? 0) }
                return ($0.episode ?? 0) < ($1.episode ?? 0)
            }
    }

    public func load(
        context: String? = nil,
        metadata: @MainActor (MediaItem) async -> (MediaItem, String?),
        enrich: (@MainActor (MediaItem) async throws -> MetadataEnrichment?)? = nil
    ) async {
        // SwiftUI restarts appearance tasks when returning from another detail page.
        // Reuse completed data for the same provider configuration, including the episode shelf.
        if let context, loadedContext == context { return }
        loadedContext = nil
        generation = UUID()
        let current = generation
        loading = true
        defer { if generation == current { loading = false } }
        error = nil
        full = nil
        enrichment = nil
        enriching = false
        metadataError = nil
        enrichmentRequestID = UUID()
        seasonRequestID = UUID()
        seasonEpisodes = []
        initialEpisode = nil
        replayEpisode = nil
        shelfEpisode = nil
        isFinished = nil
        selectingInitialEpisode = false
        initialEpisodeError = nil
        resolvedInitialEpisode = false
        initialEpisodeRequestID = UUID()
        seasonLoading = false
        seasonError = nil
        // A title that already carries its IMDb or TMDB ID needs nothing from its add-on to be
        // looked up, so its details are fetched alongside the add-on's rather than after them.
        let early = enrich.flatMap { enrich in
            Self.enrichesEarly(item) ? Task { try await enrich(item) } : nil
        }
        defer { early?.cancel() }
        let (result, failure) = await metadata(item)
        guard !Task.isCancelled, generation == current else { return }
        full = result
        error = failure
        loading = false
        if season == nil { season = resumeRecord?.season }
        if season == nil { season = seasons.first(where: { $0 > 0 }) ?? seasons.first }
        if let early {
            await refreshEnrichment { _ in
                try await withTaskCancellationHandler {
                    try await early.value
                } onCancel: {
                    early.cancel()
                }
            }
        } else if let enrich {
            await refreshEnrichment(using: enrich)
        }
        if !Task.isCancelled, generation == current, error == nil, metadataError == nil {
            loadedContext = context
        }
    }

    private static func enrichesEarly(_ item: MediaItem) -> Bool {
        (item.type == "movie" || item.type == "series")
            && (MediaIdentity.validIMDb(item.id) != nil || MediaIdentity.validIMDb(item.imdbID) != nil
                || MediaIdentity.tmdbID(item) != nil)
    }

    public func refreshEnrichment(using fetch: @MainActor (MediaItem) async throws -> MetadataEnrichment?)
        async
    {
        guard media.type == "movie" || media.type == "series" else { return }
        let current = generation, request = UUID(), original = media
        enrichmentRequestID = request
        enriching = true
        metadataError = nil
        defer {
            if generation == current && enrichmentRequestID == request { enriching = false }
        }
        do {
            let result = try await fetch(original)
            guard !Task.isCancelled, generation == current, enrichmentRequestID == request else { return }
            enrichment = result
            if let result {
                full = result.applying(to: original)
                if season.map({ !result.seasons.contains($0) }) ?? true {
                    season = result.seasons.first(where: { $0 > 0 }) ?? result.seasons.first
                }
            }
        } catch is CancellationError { return } catch {
            if generation == current && enrichmentRequestID == request {
                metadataError = error.localizedDescription
            }
        }
    }

    public func loadSeason(
        preserveExisting: Bool = false,
        fetch: @MainActor (MediaItem, MetadataEnrichment, Int) async throws -> [Episode]
    ) async {
        let current = generation, request = UUID()
        seasonRequestID = request
        if !preserveExisting { seasonEpisodes = [] }
        seasonError = nil
        seasonLoading = false
        guard let enrichment, enrichment.mediaType == "tv", let season else { return }
        seasonLoading = true
        defer {
            if generation == current && seasonRequestID == request { seasonLoading = false }
        }
        do {
            let videos = try await fetch(media, enrichment, season)
            guard !Task.isCancelled, generation == current, seasonRequestID == request,
                self.season == season, self.enrichment?.reference == enrichment.reference
            else { return }
            seasonEpisodes = videos
        } catch is CancellationError { return } catch {
            if generation == current && seasonRequestID == request {
                seasonError = error.localizedDescription
            }
        }
    }

    public func selectSeason(_ season: Int?) {
        if season != self.season, enrichment?.mediaType == "tv" {
            // Its episodes are asked for next, and until then it isn't a season without any.
            seasonLoading = true
        }
        self.season = season
        userSelectedSeason = true
    }

    /// Run after watched-state synchronization. A user-selected season is never overwritten by a late result.
    public func selectInitialEpisode(
        history: WatchProgress,
        fetch: @MainActor (MediaItem, MetadataEnrichment?, Int) async throws -> [Episode]
    ) async {
        guard media.type == "series", !isLive else { return }
        let request = UUID()
        initialEpisodeRequestID = request
        selectingInitialEpisode = true
        initialEpisodeError = nil
        resolvedInitialEpisode = true
        let current = generation
        defer {
            if generation == current, initialEpisodeRequestID == request { selectingInitialEpisode = false }
        }
        do {
            try await chooseEpisode(
                request: request, asked: resumeRecord, history: history, movesShelf: true, fetch: fetch)
        } catch is CancellationError {
        } catch {
            if generation == current, initialEpisodeRequestID == request {
                initialEpisodeError = error.localizedDescription
            }
        }
    }

    /// Chooses again once something was watched, or marked so, with the page open. Until then, or if it
    /// can't be worked out, the one before stays. The row only goes along when `movesShelf` says so, as it
    /// shouldn't slide away from someone marking its episodes.
    public func updateInitialEpisode(
        history: WatchProgress, movesShelf: Bool,
        fetch: @MainActor (MediaItem, MetadataEnrichment?, Int) async throws -> [Episode]
    ) async {
        guard media.type == "series", !isLive, resolvedInitialEpisode, !selectingInitialEpisode,
            initialEpisodeError == nil
        else { return }
        let request = UUID()
        initialEpisodeRequestID = request
        // Not what the page was opened for: that has been watched, or left for another.
        try? await chooseEpisode(
            request: request, asked: nil, history: history, movesShelf: movesShelf, fetch: fetch)
    }

    /// `asked` is the unfinished episode the page was opened for, if any.
    private func chooseEpisode(
        request: UUID, asked: WatchRecord?, history: WatchProgress, movesShelf: Bool,
        fetch: @MainActor (MediaItem, MetadataEnrichment?, Int) async throws -> [Episode]
    ) async throws {
        let current = generation, originalSeason = season
        let original = media, details = enrichment
        let index = WatchStatusIndex(history)
        var loaded: [Int: [Episode]] = [:]
        func episodes(of season: Int) async throws -> [Episode] {
            if let episodes = loaded[season] { return episodes }
            let episodes = try await fetch(original, details, season)
            loaded[season] = episodes
            return episodes
        }
        var chosen = try await continuingEpisode(
            of: original, records: [asked].compactMap { $0 } + history.continueWatching, index: index,
            episodes: episodes)
        var finished: Bool?
        if chosen == nil {
            chosen = try await nextUnwatchedEpisode(of: original, index: index, episodes: episodes)
            finished = chosen == nil
        }
        // With nothing left to watch, the row opens on the latest, and Play starts over.
        let latest =
            chosen == nil
            ? loaded.filter { $0.key > 0 }.sorted { $0.key > $1.key }
                .lazy.compactMap { UpNext.lastAired(in: $0.value) }.first : nil
        var replay: Episode?
        if chosen == nil, let first = seasons.first(where: { $0 > 0 }) ?? seasons.first {
            // Only a nicety, so failing to load it is no reason to fail the rest.
            replay = (try? await episodes(of: first)).flatMap { UpNext.firstAired(in: $0) }
        }
        guard !Task.isCancelled, generation == current, initialEpisodeRequestID == request,
            enrichment?.reference == details?.reference
        else { return }
        initialEpisode = chosen
        replayEpisode = replay
        isFinished = finished
        resolvedInitialEpisode = chosen != nil || !seasons.isEmpty || !(original.videos ?? []).isEmpty
        guard movesShelf else { return }
        shelfEpisode = chosen ?? latest
        if !userSelectedSeason, season == originalSeason, let number = shelfEpisode?.season {
            season = number
            if details?.mediaType == "tv", let episodes = loaded[number] { show(episodes) }
        }
    }

    /// The episode that was stopped partway, if there is one.
    private func continuingEpisode(
        of media: MediaItem, records: [WatchRecord], index: WatchStatusIndex,
        episodes: @MainActor (Int) async throws -> [Episode]
    ) async throws -> Episode? {
        let unfinished = records.first {
            $0.media.isSameTitle(as: media) && !$0.watched && $0.duration > 0
        }
        guard let unfinished,
            let episode = UpNext.currentEpisode(
                media: media, videoID: unfinished.playbackID(for: media),
                knownEpisodes: (media.videos ?? []) + seasonEpisodes),
            !index.isWatched(media, episode: episode)
        else { return nil }
        // The season's own entry has the picture and description, which the history doesn't.
        guard let season = episode.season else { return episode }
        let historyID = episode.watchHistoryID(for: media)
        return try await episodes(season).first {
            $0.id == episode.id || $0.watchHistoryID(for: media) == historyID
        } ?? episode
    }

    private func nextUnwatchedEpisode(
        of media: MediaItem, index: WatchStatusIndex, episodes: @MainActor (Int) async throws -> [Episode]
    ) async throws -> Episode? {
        // Some add-ons expose custom episode IDs without season numbering.
        guard !seasons.isEmpty else {
            return (media.videos ?? []).first { !$0.id.isEmpty && !index.isWatched(media, episode: $0) }
        }
        // Reading every season of a long show takes a while.
        if index.hasOnlyNewEpisodesLeft(media) {
            return try await UpNext.firstNew(
                seasons: seasons, isWatched: { index.isWatched(media, episode: $0) }, fetchSeason: episodes)
        }
        return try await UpNext.firstUnwatched(
            seasons: seasons, isWatched: { index.isWatched(media, episode: $0) }, fetchSeason: episodes)
    }

    /// Shows a season's episodes that are already loaded, in place of any still on their way.
    private func show(_ episodes: [Episode]) {
        seasonRequestID = UUID()
        seasonEpisodes = episodes
        seasonLoading = false
        seasonError = nil
    }

    private func playback(for episode: Episode) -> DetailPlaybackChoice {
        DetailPlaybackChoice(
            id: episode.id, title: episode.label + " · " + episode.displayTitle,
            embedded: episode.streams, episode: episode)
    }

    public func defaultPlayback() -> DetailPlaybackChoice? {
        if media.type == "series", !isLive {
            guard !selectingInitialEpisode, initialEpisodeError == nil else { return nil }
            if let initialEpisode { return playback(for: initialEpisode) }
            if resolvedInitialEpisode { return nil }
        }
        let rawID = media.behaviorHints?.defaultVideoId ?? media.playbackID
        let id = isLive ? media.id : MediaIdentity.videoID(rawID, for: media)
        let episode = media.videos?.first { $0.id == id }
        return DetailPlaybackChoice(
            id: id, title: episode.map { $0.label + " · " + $0.displayTitle },
            embedded: episode?.streams, episode: episode)
    }

    /// What the Play button starts. A show with nothing new left to watch starts over, though never by itself.
    public func playButtonChoice() -> DetailPlaybackChoice? {
        defaultPlayback() ?? (selectingInitialEpisode ? nil : replayEpisode.map(playback))
    }

    public func requestedPlayback() -> DetailPlaybackChoice? {
        guard startPlayback, !didStartPlayback, !loading, !enriching, !selectingInitialEpisode,
            initialEpisodeError == nil, error == nil, metadataError == nil
        else { return nil }
        let choice: DetailPlaybackChoice?
        if media.type == "series", !isLive, resolvedInitialEpisode {
            choice = initialEpisode.map(playback)
        } else if let resumeRecord {
            let id = resumeRecord.playbackID(for: media)
            let episode = (media.videos ?? []).first { MediaIdentity.videoID($0.id, for: media) == id }
            choice = DetailPlaybackChoice(
                id: id, title: resumeRecord.subtitle, embedded: episode?.streams, episode: episode)
        } else if media.type != "series" || isLive || media.behaviorHints?.defaultVideoId != nil {
            choice = defaultPlayback()
        } else {
            choice = episodes.first.map(playback)
        }
        if choice != nil { didStartPlayback = true }
        return choice
    }
}
