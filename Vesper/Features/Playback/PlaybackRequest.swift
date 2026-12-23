import Foundation
import VesperCore

typealias PlaybackRestoration = @MainActor (@escaping @MainActor (Bool) -> Void) -> Void

struct PlaybackRequest: Identifiable {
    let id = UUID()
    let url: URL
    let title: String
    let subtitle: String?
    var artworkURL: URL? = nil
    var isLive = false
    var subtitleMedia: MediaItem? = nil
    var subtitleVideoID: String? = nil
    var resumeSeconds: Double = 0
    /// Gets the video's link afresh when it failed, as a link that expired or a stream that broke
    /// never opens again. Without one, such as for a download, the same link is opened.
    var reopen: (@MainActor () async throws -> URL)? = nil
    var onProgress: (@MainActor (PlaybackProgressUpdate) -> Void)? = nil
    var onScrobble: (@MainActor (TraktScrobbleEvent) -> Void)? = nil
    var loadUpNext: (@MainActor () async throws -> Episode?)? = nil
    /// The person wants a different source after this one failed.
    var onChooseSource: (@MainActor () -> Void)? = nil
    var onNextEpisode: (@MainActor (Episode) -> Void)? = nil
    var loadSegments: (@MainActor @Sendable () async throws -> PlaybackSegments?)? = nil
    var introSkippingEnabled: @MainActor () -> Bool = { true }
}
