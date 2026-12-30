import Foundation
import Observation

/// A title IntroDB can be asked about: one episode of a series, or a movie.
public struct IntroEpisode: Hashable, Sendable {
    public let imdbID: String
    /// 0 for a movie.
    public let season: Int
    /// 0 for a movie.
    public let episode: Int
    public let isMovie: Bool

    /// IntroDB numbers seasons from 1, so Specials (season 0) have no timings to look up.
    public init?(imdbID: String, season: Int, episode: Int) {
        guard MediaIdentity.validIMDb(imdbID) != nil, season >= 1, episode > 0 else { return nil }
        self.imdbID = imdbID
        self.season = season
        self.episode = episode
        isMovie = false
    }

    public init?(movieIMDbID imdbID: String) {
        guard MediaIdentity.validIMDb(imdbID) != nil else { return nil }
        self.imdbID = imdbID
        season = 0
        episode = 0
        isMovie = true
    }

    var key: String {
        isMovie ? "segments:v2:\(imdbID):movie" : "segments:v2:\(imdbID):\(season):\(episode)"
    }
}

/// The community timings for one episode or movie. Each part is nil when nobody has timed it,
/// when IntroDB confirmed the title has none, or when its timing is too uncertain to act on.
public struct PlaybackSegments: Codable, Equatable, Sendable {
    public var intro: IntroSegment?
    public var recap: IntroSegment?
    /// End credits.
    public var credits: IntroSegment?
    /// A movie's scene after the credits.
    public var postCredits: IntroSegment?

    public init(
        intro: IntroSegment? = nil, recap: IntroSegment? = nil, credits: IntroSegment? = nil,
        postCredits: IntroSegment? = nil
    ) {
        self.intro = intro
        self.recap = recap
        self.credits = credits
        self.postCredits = postCredits
    }

    public var isEmpty: Bool { intro == nil && recap == nil && credits == nil && postCredits == nil }

    /// The part the player can skip right now, recap first when the two overlap.
    public func skip(in timeline: PlaybackTimeline) -> SegmentSkip? {
        if let fraction = recap?.seekFraction(in: timeline) {
            return SegmentSkip(kind: .recap, fraction: fraction)
        }
        if let fraction = intro?.seekFraction(in: timeline) {
            return SegmentSkip(kind: .intro, fraction: fraction)
        }
        return nil
    }

    /// When the end credits begin, if that is a believable point to offer the next episode:
    /// inside the video and in its second half.
    public func creditsStart(in timeline: PlaybackTimeline) -> Double? {
        guard let start = credits?.startSeconds, timeline.duration > 0, start < timeline.duration,
            start >= timeline.duration / 2
        else { return nil }
        return start
    }

    /// True from the start of the credits (or the last 90 seconds before the scene, without credit
    /// timings) until the scene after them begins.
    public func announcesPostCredits(in timeline: PlaybackTimeline) -> Bool {
        guard let scene = postCredits?.startSeconds, timeline.duration > 0, scene < timeline.duration,
            timeline.elapsed < scene
        else { return false }
        let from = creditsStart(in: timeline).map { min($0, scene) } ?? max(0, scene - 90)
        return timeline.elapsed >= from
    }
}

public struct SegmentSkip: Equatable, Sendable {
    public enum Kind: Sendable { case intro, recap }
    public let kind: Kind
    /// Where to seek, as a fraction of the duration.
    public let fraction: Double
}

public struct IntroSegment: Codable, Equatable, Sendable {
    public let startSeconds: Double
    public let endSeconds: Double

    public init?(startMilliseconds: Double, endMilliseconds: Double) {
        guard startMilliseconds.isFinite, endMilliseconds.isFinite,
            startMilliseconds >= 0, endMilliseconds > startMilliseconds
        else { return nil }
        startSeconds = startMilliseconds / 1000
        endSeconds = endMilliseconds / 1000
    }

    public func seekFraction(in timeline: PlaybackTimeline) -> Double? {
        guard startSeconds.isFinite, endSeconds.isFinite, startSeconds >= 0, endSeconds > startSeconds,
            timeline.isSeekable, endSeconds <= timeline.duration,
            timeline.elapsed >= startSeconds, timeline.elapsed < endSeconds
        else { return nil }
        return endSeconds / timeline.duration
    }
}

/// A dismissed or superseded playback session cannot publish a late lookup.
@MainActor @Observable
public final class IntroSkipController {
    public private(set) var segments: PlaybackSegments?
    @ObservationIgnored private var generation = UUID()

    public init() {}

    public func load(_ lookup: (@MainActor () async throws -> PlaybackSegments?)?) async {
        let token = UUID()
        generation = token
        segments = nil
        guard let lookup else { return }
        do {
            let result = try await lookup()
            guard generation == token, !Task.isCancelled else { return }
            segments = result
        } catch {
            // Optional segment metadata never becomes a playback error.
        }
    }

    public func cancel() {
        generation = UUID()
        segments = nil
    }
}
