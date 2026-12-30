import Foundation

/// Uses episode order and exact playback identities, including add-on-specific IDs.
@MainActor public enum UpNext {
    public struct Seed: Hashable, Sendable {
        public let media: MediaItem
        /// The latest one watched. Nil for a show marked as watched, which goes on once a new one is out.
        public let episode: Episode?
        public let updatedAt: Date
    }

    /// The latest activity for a show wins. An unfinished episode or one marked unwatched blocks older plays.
    nonisolated public static func homeSeeds(in history: WatchProgress, limit: Int = 20) -> [Seed] {
        guard limit > 0 else { return [] }
        var seen = Set<String>()
        var result: [Seed] = []
        let markedLimit = markedLimit(limit)
        var watching = 0, marked = 0
        for record in history.records.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            guard record.media.type == "series", WatchProgress.supports(record.media) else { continue }
            if watching == limit, marked == markedLimit { break }
            let aliases = MediaIdentity.aliases(record.media)
            let alreadySeen = !seen.isDisjoint(with: aliases)
            seen.formUnion(aliases)
            guard !alreadySeen, record.watched, record.hiddenFromContinueWatching != true,
                !history.isRemovedFromUpNext(aliases: aliases, since: record.updatedAt)
            else { continue }
            if let videoID = record.videoID {
                guard watching < limit,
                    let episode = currentEpisode(
                        media: record.media, videoID: videoID, knownEpisodes: record.media.videos ?? [])
                else { continue }
                watching += 1
                result.append(Seed(media: record.media, episode: episode, updatedAt: record.updatedAt))
            } else if marked < markedLimit {
                marked += 1
                result.append(Seed(media: record.media, episode: nil, updatedAt: record.updatedAt))
            }
        }
        return result
    }

    /// Shows marked as watched rarely have anything new, so they are counted apart from the others, which
    /// would lose their places to them.
    nonisolated private static func markedLimit(_ limit: Int) -> Int { (limit + 1) / 2 }

    /// As many of `homeSeeds` as it would give with this limit.
    nonisolated public static func first(_ limit: Int, of seeds: [Seed]) -> [Seed] {
        var watching = 0, marked = 0
        return seeds.filter { seed in
            guard seed.episode == nil else {
                watching += 1
                return watching <= limit
            }
            marked += 1
            return marked <= markedLimit(limit)
        }
    }

    nonisolated public static func currentEpisode(
        media: MediaItem, videoID: String, episode: Episode? = nil, knownEpisodes: [Episode] = []
    ) -> Episode? {
        guard media.type == "series", WatchProgress.supports(media) else { return nil }
        let normalized = MediaIdentity.videoID(videoID, for: media)
        if let match = ([episode].compactMap { $0 } + knownEpisodes).first(where: {
            $0.id == videoID || MediaIdentity.videoID($0.id, for: media) == normalized
                || $0.watchHistoryID(for: media) == normalized
        }) {
            return match
        }
        let prefix = media.playbackID + ":"
        guard normalized.hasPrefix(prefix) else { return nil }
        let parts = normalized.dropFirst(prefix.count).split(separator: ":")
        guard parts.count == 2, let season = Int(parts[0]), season >= 0,
            let number = Int(parts[1]), number > 0
        else { return nil }
        return Episode(
            id: videoID, title: nil, name: nil, season: season, episode: number, overview: nil,
            thumbnail: nil, released: nil, streams: nil, runtimeMinutes: nil)
    }

    public static func resolve(
        after current: Episode, seasons: [Int], now: Date = Date(),
        isWatched: @MainActor (Episode) -> Bool,
        fetchSeason: @MainActor (Int) async throws -> [Episode]
    ) async throws -> Episode? {
        guard let season = current.season, season >= 0, let number = current.episode, number > 0 else {
            return nil
        }
        // Specials have no reliable place in normal season chronology. Continue within specials only.
        let remainingSeasons = Set(seasons + [season]).filter {
            season == 0 ? $0 == 0 : $0 >= season && $0 > 0
        }.sorted()
        for nextSeason in remainingSeasons {
            try Task.checkCancellation()
            let episodes = try await fetchSeason(nextSeason)
            try Task.checkCancellation()
            let found = firstUnwatched(
                in: episodes, season: nextSeason, now: now,
                where: { (nextSeason > season || $1 > number) && $0.id != current.id }, isWatched: isWatched)
            switch found {
            case .episode(let episode): return episode
            case .notAired: return nil
            case .none: continue
            }
        }
        return nil
    }

    /// Finds the earliest unwatched regular episode, without placing specials before season one.
    public static func firstUnwatched(
        seasons: [Int], now: Date = Date(),
        isWatched: @MainActor (Episode) -> Bool,
        fetchSeason: @MainActor (Int) async throws -> [Episode]
    ) async throws -> Episode? {
        let regular = Set(seasons).filter { $0 > 0 }.sorted()
        let ordered = regular.isEmpty && seasons.contains(0) ? [0] : regular
        for season in ordered {
            try Task.checkCancellation()
            let episodes = try await fetchSeason(season)
            try Task.checkCancellation()
            switch firstUnwatched(in: episodes, season: season, now: now, isWatched: isWatched) {
            case .episode(let episode): return episode
            case .notAired: return nil
            case .none: continue
            }
        }
        return nil
    }

    /// The first episode to have come out since a show was marked as watched, if there is one. Goes back from
    /// the latest season only as far as it has to, as everything before was watched.
    public static func firstNew(
        seasons: [Int], now: Date = Date(),
        isWatched: @MainActor (Episode) -> Bool,
        fetchSeason: @MainActor (Int) async throws -> [Episode]
    ) async throws -> Episode? {
        var found: Episode?
        for season in Set(seasons).filter({ $0 > 0 }).sorted(by: >) {
            try Task.checkCancellation()
            let episodes = try await fetchSeason(season)
            try Task.checkCancellation()
            switch firstUnwatched(in: episodes, season: season, now: now, isWatched: isWatched) {
            case .episode(let episode): found = episode
            case .notAired: continue
            case .none: if !episodes.isEmpty { return found }
            }
        }
        return found
    }

    /// The latest episode that is out, where a show with nothing left to watch opens.
    nonisolated static func lastAired(in episodes: [Episode], now: Date = Date()) -> Episode? {
        episodes.filter { ($0.episode ?? 0) > 0 && !$0.id.isEmpty && hasAired($0, now: now) }
            .max { ($0.episode ?? 0) < ($1.episode ?? 0) }
    }

    /// Where a show starts, for watching it again: the first of these episodes that is out.
    nonisolated static func firstAired(in episodes: [Episode], now: Date = Date()) -> Episode? {
        episodes.filter { ($0.episode ?? 0) > 0 && !$0.id.isEmpty && hasAired($0, now: now) }
            .min { ($0.episode ?? 0) < ($1.episode ?? 0) }
    }

    private enum SeasonResult {
        case episode(Episode)
        /// The next one isn't out yet. Later episodes with missing dates must not be offered past it.
        case notAired
        case none
    }

    private static func firstUnwatched(
        in episodes: [Episode], season: Int, now: Date,
        where accepts: (Episode, Int) -> Bool = { _, _ in true },
        isWatched: @MainActor (Episode) -> Bool
    ) -> SeasonResult {
        var seen = Set<Int>()
        for candidate in episodes.sorted(by: {
            if $0.episode != $1.episode { return ($0.episode ?? 0) < ($1.episode ?? 0) }
            return $0.id < $1.id
        }) {
            guard candidate.season == season, let number = candidate.episode, number > 0,
                !candidate.id.isEmpty, accepts(candidate, number), seen.insert(number).inserted,
                !isWatched(candidate)
            else { continue }
            return hasAired(candidate, now: now) ? .episode(candidate) : .notAired
        }
        return .none
    }

    /// With `creditsStart` (from IntroDB), the next episode is offered when the credits begin;
    /// otherwise in the last 30 seconds.
    public static func shouldOffer(
        timeline: PlaybackTimeline, ended: Bool, creditsStart: Double? = nil
    ) -> Bool {
        if ended { return true }
        guard timeline.isSeekable, timeline.duration > 0 else { return false }
        if let creditsStart, timeline.elapsed >= creditsStart { return true }
        return timeline.remaining <= min(30, timeline.duration * 0.05)
    }

    /// Whether an episode is out. One without a date is taken to be.
    nonisolated public static func hasAired(_ episode: Episode, now: Date = Date()) -> Bool {
        guard let value = episode.released, !value.isEmpty else { return true }
        guard let date = releaseDate(of: episode) else { return false }
        return date <= now
    }

    /// Aired within the past week: recent enough to call out as new.
    public static func isNewEpisode(_ episode: Episode, now: Date = Date()) -> Bool {
        guard let date = releaseDate(of: episode), date <= now else { return false }
        return now.timeIntervalSince(date) < 7 * 86_400
    }

    /// The episode's air date, from a full timestamp or a "yyyy-MM-dd" day.
    nonisolated public static func releaseDate(of episode: Episode) -> Date? {
        guard let value = episode.released, !value.isEmpty else { return nil }
        if let date = TraktDates.parse(value) { return date }
        guard value.count == 10 else { return nil }
        return try? dayDate.parse(value)
    }

    private nonisolated static let dayDate = Date.ISO8601FormatStyle().year().month().day()
}
