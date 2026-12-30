import SwiftUI
import VesperCore

/// Play on Discover's hero. A started title shows how far it's been watched and the time left, as on
/// its own page. It reads watch progress itself, so a playback checkpoint doesn't redraw the hero.
struct FeaturedPlayButton: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let media: MediaItem
    let wide: Bool

    /// What Play would pick up: a movie's saved position, or the episode a show was left in.
    private var resume: WatchRecord? {
        if media.type == "movie" {
            return store.watchProgress.resumeRecord(for: media, videoID: media.playbackID)
                .flatMap { $0.duration > $0.elapsed ? $0 : nil }
        }
        return store.continueWatching.first { $0.media.isSameTitle(as: media) }
    }

    var body: some View {
        let resume = resume
        NavigationLink {
            TitlePage(item: media, startPlayback: true, resumeRecord: resume)
        } label: {
            PlayLabel(
                title: resume?.resumeLabel ?? "Play", progress: resume?.fractionWatched,
                wide: wide
            )
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: resume?.resumeLabel)
        }
        .buttonStyle(PrimaryPlayButtonStyle())
        .accessibilityLabel((resume == nil ? "Play " : "Resume ") + media.name)
        .accessibilityValue(resume.map { $0.resumeLabel + " left" } ?? "")
    }
}
