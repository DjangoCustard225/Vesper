import SwiftUI
import VesperCore

/// Reads the playback clock in its own view so clock ticks redraw only this, not the player.
struct PlaybackMilestoneWatcher: View {
    let controller: AetherPlaybackController
    let chapters: [VideoChapter]
    let isMovie: Bool
    /// The community's timings, used where the file has no chapter for a part.
    let timings: PlaybackSegments?
    /// Skip buttons are held back while scrubbing, in menus or in Picture in Picture.
    let skipAllowed: Bool
    let upNextAvailable: Bool
    @Binding var skipTarget: SegmentSkip?
    @Binding var offersNextEpisode: Bool
    @Binding var postCreditsAhead: Bool

    var body: some View {
        let timeline = controller.timeline
        let segments = PlaybackSegments(chapters: chapters, duration: timeline.duration, isMovie: isMovie)
            .filled(from: timings)
        let skip = skipAllowed ? segments.skip(in: timeline) : nil
        let offers =
            upNextAvailable
            && UpNext.shouldOffer(
                timeline: timeline, ended: controller.hasEnded,
                creditsStart: segments.creditsStart(in: timeline))
        let postCredits = segments.announcesPostCredits(in: timeline)
        Color.clear.accessibilityHidden(true)
            .onChange(of: skip, initial: true) { _, value in if skipTarget != value { skipTarget = value } }
            .onChange(of: offers, initial: true) { _, value in
                if offersNextEpisode != value { offersNextEpisode = value }
            }
            .onChange(of: postCredits, initial: true) { _, value in
                if postCreditsAhead != value { postCreditsAhead = value }
            }
    }
}
