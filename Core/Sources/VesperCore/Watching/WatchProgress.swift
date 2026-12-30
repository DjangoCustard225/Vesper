import Foundation

/// Everything watched, newest first. `WatchProgress+Trackers.swift` brings in history from Trakt and Simkl.
public struct WatchProgress: Codable, Sendable {
    public internal(set) var records: [WatchRecord] = []
    /// By every ID a show is known under. See `ShowNote.swift`.
    var notes: [String: ShowNote]?

    public init() {}

    public var continueWatching: [WatchRecord] {
        var result: [WatchRecord] = []
        var settledAliases = Set<String>()
        for record in records.sorted(by: { $0.updatedAt > $1.updatedAt }) {
            let isUnfinished =
                record.videoID != nil && !record.watched && record.duration > 0
                && record.hiddenFromContinueWatching != true
            // A title marked watched stays away, unless it is being watched again since.
            guard isUnfinished || record.marksWholeTitle else { continue }
            let aliases = MediaIdentity.aliases(record.media)
            guard aliases.isDisjoint(with: settledAliases) else { continue }
            settledAliases.formUnion(aliases)
            if isUnfinished { result.append(record) }
        }
        return result
    }

    public mutating func removeFromContinueWatching(for media: MediaItem) {
        let aliases = MediaIdentity.aliases(media)
        for index in records.indices
        where !records[index].watched && records[index].isTitle(media, aliases: aliases) {
            records[index].hiddenFromContinueWatching = true
        }
    }

    /// Whoever asks often keeps the `WatchStatusIndex`, which this makes for one question.
    public func isWatched(_ media: MediaItem, episode: Episode? = nil) -> Bool {
        WatchStatusIndex(self).isWatched(media, episode: episode)
    }

    /// The title's records in history order. Each record's identity is compared once.
    private func records(of media: MediaItem) -> [WatchRecord] {
        let aliases = MediaIdentity.aliases(media)
        return records.filter { $0.isTitle(media, aliases: aliases) }
    }

    public func resumePosition(for media: MediaItem, videoID: String) -> Double {
        resumeRecord(for: media, videoID: videoID)?.elapsed ?? 0
    }

    /// The unfinished record playback would resume from, with its position and length.
    public func resumeRecord(for media: MediaItem, videoID: String) -> WatchRecord? {
        let own = records(of: media)
        guard let record = own.first(where: { $0.matchesVideo(videoID, of: media) }),
            !record.watched, record.elapsed > 0,
            !own.contains(where: { $0.marksWholeTitle && $0.updatedAt >= record.updatedAt })
        else { return nil }
        return record
    }

    public mutating func setWatched(
        _ watched: Bool, for media: MediaItem, episode: Episode? = nil, now: Date = Date()
    ) {
        guard Self.supports(media) else { return }
        if episode == nil || !watched { clearStanding(of: media) }
        if let episode {
            guard media.type == "series", !episode.id.isEmpty else { return }
            let videoID = episode.watchHistoryID(for: media)
            let aliases = MediaIdentity.aliases(media)
            records.removeAll {
                $0.isTitle(media, aliases: aliases)
                    && ($0.matchesVideo(episode.id, of: media) || $0.matchesVideo(videoID, of: media))
            }
            records.insert(
                WatchRecord(
                    media: Self.compact(media), videoID: videoID, subtitle: episode.displayTitle,
                    elapsed: 0, duration: 0, watched: watched, updatedAt: now), at: 0)
            trim()
            return
        }
        let aliases = MediaIdentity.aliases(media)
        records.removeAll { $0.isTitle(media, aliases: aliases) }
        if watched {
            records.insert(
                WatchRecord(
                    media: Self.compact(media), videoID: nil, subtitle: nil,
                    elapsed: 0, duration: 0, watched: true, updatedAt: now), at: 0)
        }
        trim()
    }

    @discardableResult public mutating func record(
        media: MediaItem, videoID: String, subtitle: String?,
        elapsed: Double, duration: Double, ended: Bool = false,
        now: Date = Date()
    ) -> Bool {
        guard Self.supports(media), !videoID.isEmpty, elapsed.isFinite, duration.isFinite,
            duration > 0, elapsed >= 0, elapsed >= 5 || ended
        else { return false }
        let elapsed = min(elapsed, duration)
        let watched = ended || elapsed / duration >= Self.watchedFraction
        // Runs on every playback checkpoint, so the title's identity is worked out once.
        let aliases = MediaIdentity.aliases(media)
        // A show marked watched stays so while one of its episodes is watched again.
        records.removeAll {
            $0.isTitle(media, aliases: aliases)
                && ($0.videoID == nil ? media.type == "movie" : $0.matchesVideo(videoID, of: media))
        }
        records.insert(
            WatchRecord(
                media: Self.compact(media), videoID: videoID, subtitle: subtitle,
                elapsed: elapsed, duration: duration, watched: watched, updatedAt: now), at: 0)
        trim()
        return true
    }

    public static func supports(_ media: MediaItem) -> Bool {
        (media.type == "movie" || media.type == "series") && media.behaviorHints?.isLive != true
    }

    /// A title without what takes up space and isn't needed to show it in the history.
    static func compact(_ media: MediaItem) -> MediaItem {
        var result = media
        result.videos = nil
        result.behaviorHints = nil
        result.description = nil
        return result
    }

    /// Keeps the newest records, so the history can't grow without end.
    mutating func trim() { records = Array(records.prefix(Self.limit)) }

    static let limit = 2_000

    /// From here on a video counts as watched.
    static let watchedFraction = 0.95

    var isValid: Bool {
        records.count <= Self.limit
            && records.allSatisfy {
                Self.supports($0.media) && !$0.media.id.isEmpty && !$0.media.name.isEmpty
                    && $0.media.videos == nil && $0.elapsed.isFinite && $0.duration.isFinite
                    && $0.elapsed >= 0 && $0.duration >= 0 && $0.elapsed <= $0.duration
                    && ($0.videoID == nil
                        ? $0.watched
                        : ($0.videoID != "" && ($0.duration > 0 || $0.watched || $0.isManualUnwatched)))
            }
    }
}
