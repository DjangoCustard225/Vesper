import SwiftUI
import VesperCore

/// The play button. It reads watch progress and downloads itself, so a playback checkpoint or a
/// download's progress redraws the button, not the whole title page.
struct DetailPlayButton: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    let media: MediaItem
    let choice: DetailPlaybackChoice?
    /// Details or the episode to play are still loading.
    let busy: Bool
    let play: () -> Void

    private var hasLocalMovie: Bool {
        media.type == "movie"
            && !store.downloads.candidates(
                media: media, video: VideoSelection(id: media.playbackID, title: nil, embedded: nil)
            ).isEmpty
    }

    /// "Resume" once the default video has saved progress, and the episode for a series. A show that
    /// starts from the beginning says so in words.
    private var title: String {
        guard let choice else { return "Play" }
        let verb =
            store.watchProgress.resumePosition(for: media, videoID: choice.id) > 0 ? "Resume" : "Play"
        if media.type == "series", let episode = choice.episode, episode.season != nil,
            episode.episode != nil
        {
            if verb == "Play", episode.season == 1, episode.episode == 1 { return "Play First Episode" }
            return verb + " " + episode.label
        }
        return verb
    }

    /// The saved position playback would resume from, for the bar and the time left.
    private var resume: WatchRecord? {
        guard let choice else { return nil }
        guard let record = store.watchProgress.resumeRecord(for: media, videoID: choice.id),
            record.duration > 0, record.elapsed < record.duration
        else { return nil }
        return record
    }

    /// "2h 41m", and which episode it is for a series.
    private func remaining(_ record: WatchRecord) -> String {
        guard media.type == "series", let episode = choice?.episode, episode.season != nil,
            episode.episode != nil
        else { return record.timeLeft }
        return episode.label + " · " + record.timeLeft
    }

    var body: some View {
        let title = title
        let resume = resume
        let wide = widthClass == .regular && heightClass == .regular
        Button(action: play) {
            PlayLabel(
                title: resume.map(remaining) ?? title, progress: resume?.fractionWatched,
                wide: wide, minWidth: wide ? 250 : 160
            )
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: title)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: resume == nil)
        }
        .buttonStyle(PrimaryPlayButtonStyle())
        .accessibilityLabel(title)
        .accessibilityValue(resume.map { remaining($0) + " left" } ?? "")
        .disabled(!hasLocalMovie && (busy || choice == nil))
    }
}

/// Adds the title to the library or takes it out, beside Play on an iPhone.
struct DetailLibraryButton: View {
    @Environment(AppStore.self) private var store
    let media: MediaItem

    var body: some View {
        let saved = store.contains(media)
        Button {
            Haptics.play(saved ? .light : .success)
            store.toggleLibrary(media)
        } label: {
            LibraryToggleSymbol(saved: saved)
        }
        .accessibilityLabel(saved ? "Remove from library" : "Add to library")
    }
}

/// The download button. Once something of this title is downloading, or what it would download already
/// is, it shows that instead of offering sources again. Reads downloads itself, so their progress
/// doesn't redraw the page.
struct DetailDownloadButton: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let media: MediaItem
    let choice: DetailPlaybackChoice?
    /// The page has loaded and has something that can be downloaded.
    let ready: Bool
    let show: () -> Void
    let download: (DetailPlaybackChoice) -> Void

    var body: some View {
        let active = libraryDownload(for: media, records: store.downloads.records)
        let existing =
            active ?? choice.flatMap { store.downloads.record(for: media, video: VideoSelection(choice: $0)) }
        Button {
            if existing != nil { show() } else if let choice { download(choice) }
        } label: {
            ZStack {
                if let active {
                    DownloadRing(record: active).transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    Image(systemName: existing == nil ? "arrow.down" : "arrow.down.circle.fill")
                        .contentTransition(.symbolEffect(.replace))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .spring(duration: 0.35), value: active?.id)
            .frame(width: 44, height: 44)
        }
        .disabled(existing == nil && (!store.downloads.networkAvailable || !ready || choice == nil))
        .accessibilityLabel(existing == nil ? "Download" : "Show Download")
    }
}
