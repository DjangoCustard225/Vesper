import Foundation

/// How far someone got in a movie or an episode, or that they have watched it.
public struct WatchRecord: Codable, Identifiable, Sendable, Equatable {
    public let media: MediaItem
    public let videoID: String?
    public let subtitle: String?
    public let elapsed: Double
    public let duration: Double
    public let watched: Bool
    public let updatedAt: Date
    public var importedFromTrakt: Bool? = nil
    public var importedFromSimkl: Bool? = nil
    public var hiddenFromContinueWatching: Bool? = nil

    public var id: String { media.key + ":" + (videoID ?? "watched") }

    // A show's episode identity remains stable when TMDB enrichment adds an IMDb ID.
    public var episodeKey: String? {
        guard media.type == "series", let videoID else { return nil }
        return Self.episodeKey(for: videoID)
    }

    static func episodeKey(for videoID: String) -> String? {
        let parts = videoID.split(separator: ":")
        guard parts.count >= 3, let season = Int(parts[parts.count - 2]), season >= 0,
            let episode = Int(parts[parts.count - 1]), episode > 0
        else { return nil }
        return "\(season):\(episode)"
    }

    public var season: Int? { episodeKey.flatMap { Int($0.split(separator: ":")[0]) } }

    /// How much has been watched, from 0 to 1.
    public var fractionWatched: Double { duration > 0 ? min(1, max(0, elapsed / duration)) : 0 }

    /// What's left to watch, rounded up to a minute: "2h 41m", "2h" or "20m".
    public var timeLeft: String {
        let minutes = Int(min(99_999, max(1, ((duration - elapsed) / 60).rounded(.up))))
        guard minutes >= 60 else { return "\(minutes)m" }
        return minutes % 60 == 0 ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }

    /// `timeLeft`, after the episode for a series: "S1 · E2 · 20m".
    public var resumeLabel: String {
        guard let parts = episodeKey?.split(separator: ":"), parts.count == 2 else { return timeLeft }
        return "S\(parts[0]) · E\(parts[1]) · " + timeLeft
    }

    /// Says that all of a movie or show has been watched, not one episode of it.
    var marksWholeTitle: Bool { watched && (media.type == "movie" || videoID == nil) }

    /// Stopped close enough to the end for Trakt and SIMKL to call it watched, which they do at 80%, but not
    /// for Vesper.
    var isNearlyFinished: Bool {
        !watched && duration > 0 && (0.79..<WatchProgress.watchedFraction).contains(elapsed / duration)
    }

    // A manual episode reset records an explicit choice without inventing playback timing.
    var isManualUnwatched: Bool { media.type == "series" && videoID != nil && !watched && duration == 0 }

    public func playbackID(for item: MediaItem) -> String {
        if let episodeKey { return item.playbackID + ":" + episodeKey }
        return videoID.map { MediaIdentity.videoID($0, for: item) } ?? item.playbackID
    }

    /// `media.isSameTitle(as:)` with the title's aliases worked out once by the caller, so a pass over
    /// the whole history builds one alias set per record instead of two.
    func isTitle(_ media: MediaItem, aliases: Set<String>) -> Bool {
        self.media.type == media.type && !MediaIdentity.aliases(self.media).isDisjoint(with: aliases)
    }

    /// Whether this record is the progress for `videoID`, once it's known to be `media`.
    func matchesVideo(_ videoID: String, of media: MediaItem) -> Bool {
        guard self.videoID != nil else { return false }
        if media.type == "movie" { return true }
        // A record's episode key implies a series, so the other side is read the same way.
        if let episodeKey, let other = Self.episodeKey(for: videoID) { return episodeKey == other }
        return self.videoID == videoID
    }
}
