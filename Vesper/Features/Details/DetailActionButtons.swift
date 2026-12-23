import SwiftUI
import VesperCore

/// The play button. It reads watch progress and downloads itself, so a playback checkpoint or a
/// download's progress redraws the button, not the whole title page.
struct DetailPlayButton: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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

    /// "Resume" once the default video has saved progress, and the episode for a series.
    private var title: String {
        guard let choice else { return "Play" }
        let verb =
            store.watchProgress.resumePosition(for: media, videoID: choice.id) > 0 ? "Resume" : "Play"
        if media.type == "series", let episode = choice.episode, episode.season != nil,
            episode.episode != nil
        {
            return verb + " " + episode.label
        }
        return verb
    }

    /// The saved position playback would resume from, for the bar and time left under the label.
    private var resume: WatchRecord? {
        guard let choice else { return nil }
        guard let record = store.watchProgress.resumeRecord(for: media, videoID: choice.id),
            record.duration > 0, record.elapsed < record.duration
        else { return nil }
        return record
    }

    private static func timeLeft(_ record: WatchRecord) -> String {
        let minutes = max(1, Int(((record.duration - record.elapsed) / 60).rounded(.up)))
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m left" : "\(minutes)m left"
    }

    var body: some View {
        let title = title
        let resume = resume
        Button(action: play) {
            VStack(spacing: 5) {
                Label(title, systemImage: "play.fill").font(.headline)
                    .contentTransition(.interpolate)
                if let resume {
                    HStack(spacing: 7) {
                        Capsule().fill(.black.opacity(0.15)).frame(width: 52, height: 3)
                            .overlay(alignment: .leading) {
                                Capsule().fill(.black)
                                    .frame(width: 52 * min(1, max(0.04, resume.elapsed / resume.duration)))
                            }
                        Text(Self.timeLeft(resume)).font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.black.opacity(0.6))
                    }
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: title)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: resume == nil)
            .frame(maxWidth: .infinity).frame(minHeight: 50).padding(.vertical, resume == nil ? 0 : 6)
        }
        // The layout centres it in portrait and keeps it under the title in landscape.
        .frame(maxWidth: 280)
        .buttonStyle(PrimaryPlayButtonStyle())
        .accessibilityValue(resume.map(Self.timeLeft) ?? "")
        .disabled(!hasLocalMovie && (busy || choice == nil))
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
