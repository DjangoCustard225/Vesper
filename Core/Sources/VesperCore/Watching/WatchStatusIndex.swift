import Foundation

/// A derived, in-memory lookup for poster and episode badges. It never changes persisted history.
struct WatchStatusIndex: Sendable, Equatable {
    private struct Entry: Sendable, Equatable {
        let order: Int
        let watched: Bool
    }

    private struct Title: Sendable, Equatable {
        /// When all of it was last marked as watched.
        var markedAt: Date?
        var hasEpisodeReset = false
        /// From its `ShowNote`.
        var isFinished = false
        var hasNewEpisode = false
        var movieEpisode: Entry?
        var episodes: [String: Entry] = [:]

        /// Without the specials.
        var watchedEpisodes: Int { episodes.count { $0.value.watched && !$0.key.hasPrefix("episode:0:") } }
    }

    private var titles: [String: Title] = [:]

    init(_ progress: WatchProgress = WatchProgress()) {
        for (order, record) in progress.records.enumerated() {
            let entry = Entry(order: order, watched: record.watched)
            let key = record.videoID.map(Self.episodeKey)
            for alias in MediaIdentity.aliases(record.media) {
                if record.marksWholeTitle {
                    let marked = titles[alias]?.markedAt ?? .distantPast
                    titles[alias, default: Title()].markedAt = max(marked, record.updatedAt)
                }
                if record.isManualUnwatched { titles[alias, default: Title()].hasEpisodeReset = true }
                if record.media.type == "movie", record.videoID != nil,
                    titles[alias, default: Title()].movieEpisode == nil
                {
                    titles[alias, default: Title()].movieEpisode = entry
                }
                if let key, titles[alias, default: Title()].episodes[key] == nil {
                    titles[alias, default: Title()].episodes[key] = entry
                }
            }
        }
        for (alias, note) in progress.notes ?? [:] {
            guard let title = titles[alias] else { continue }
            titles[alias]?.hasNewEpisode = note.hasNewEpisode == true
            titles[alias]?.isFinished =
                note.finishedEpisodes.map { $0 > 0 && title.watchedEpisodes >= $0 } ?? false
        }
    }

    func isWatched(_ media: MediaItem, episode: Episode? = nil) -> Bool {
        let matches = matches(for: media)
        guard !matches.isEmpty else { return false }
        let markedAt = matches.compactMap(\.markedAt).max()
        guard let episode else {
            if matches.contains(where: \.isFinished) { return true }
            return markedAt != nil && !matches.contains { $0.hasEpisodeReset || $0.hasNewEpisode }
        }
        let keys = Set([Self.episodeKey(episode.id), Self.episodeKey(episode.watchHistoryID(for: media))])
        var first: Entry?
        for title in matches {
            let candidates =
                media.type == "movie"
                ? [title.movieEpisode].compactMap { $0 }
                : keys.compactMap { title.episodes[$0] }
            for candidate in candidates where candidate.order < (first?.order ?? Int.max) {
                first = candidate
            }
        }
        if let first { return first.watched }
        guard let markedAt else { return false }
        // Marking a show doesn't cover what comes out later.
        guard media.type == "series", let released = UpNext.releaseDate(of: episode) else { return true }
        return released <= markedAt
    }

    /// Whether all of a show was watched at some point, so only episodes out since then can be left.
    func hasOnlyNewEpisodesLeft(_ show: MediaItem) -> Bool {
        let matches = matches(for: show)
        guard !matches.contains(where: { $0.episodes.values.contains { !$0.watched } }) else { return false }
        return matches.contains(where: \.isFinished)
            || matches.contains { $0.markedAt != nil } && !matches.contains(where: \.hasEpisodeReset)
    }

    /// How many of a show's episodes were watched, one at a time and without its specials.
    func watchedEpisodes(of show: MediaItem) -> Int {
        matches(for: show).map(\.watchedEpisodes).max() ?? 0
    }

    private func matches(for media: MediaItem) -> [Title] {
        guard !titles.isEmpty else { return [] }
        return MediaIdentity.aliases(media).compactMap { titles[$0] }
    }

    private static func episodeKey(_ videoID: String) -> String {
        if let position = WatchRecord.episodeKey(for: videoID) { return "episode:" + position }
        return "raw:" + videoID
    }
}
