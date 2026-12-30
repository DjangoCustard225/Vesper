import SwiftUI
import VesperCore

/// An episode in its season's row: a still, what it is about, and buttons to play it and more.
struct EpisodeCard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let media: MediaItem
    let episode: Episode
    let play: () -> Void
    let showDescription: () -> Void
    var chooseOnline: (() -> Void)? = nil
    var download: (() -> Void)? = nil
    private var card = EpisodeCardMetrics()

    private var watched: Bool { store.isWatched(media, episode: episode) }
    private var artwork: String? { episode.thumbnail ?? media.background ?? media.poster }

    private var downloaded: Bool {
        // The completed-title check only changes when a download finishes, so a show with nothing
        // downloaded doesn't redraw its episodes as other downloads save their progress.
        store.downloads.hasCompletedTitle(media)
            && store.downloads.completed.contains {
                DownloadPlayback.matches($0, media: media, videoID: episode.id, episode: episode)
            }
    }

    /// "5 Jan", while the episode isn't out yet.
    private var comingDate: String? {
        guard let released = episode.released, let date = UpNext.releaseDate(of: episode), date > .now else {
            return nil
        }
        var style = Date.FormatStyle.dateTime.day().month(.abbreviated)
        if date.timeIntervalSinceNow > 300 * 86_400 { style = style.year() }
        // A day without a time is read as GMT, so it is written as GMT too, or it could come out a day early.
        if released.count == 10 || released.dropFirst(10).hasPrefix("T00:00:00") { style.timeZone = .gmt }
        return date.formatted(style)
    }

    private var playbackLabel: String {
        if let runtime = episode.runtimeMinutes { return "\(runtime)m" }
        return "Play"
    }

    private var actions: [TitlePreviewAction] {
        var actions = [TitlePreviewAction(title: "Play Episode", systemImage: "play", perform: play)]
        if let chooseOnline {
            actions.append(
                TitlePreviewAction(
                    title: "Choose Online Source", systemImage: "network", perform: chooseOnline))
        }
        if let download {
            actions.append(
                TitlePreviewAction(
                    title: downloaded ? "Show Download" : "Download",
                    systemImage: downloaded ? "arrow.down.circle.fill" : "arrow.down.circle",
                    perform: download))
        }
        if WatchProgress.supports(media), media.type == "series" {
            actions.append(.toggleWatched(watched) { store.setWatched($0, for: media, episode: episode) })
        }
        if let overview = episode.overview, !overview.isEmpty {
            actions.append(
                TitlePreviewAction(
                    title: "Episode Description", systemImage: "text.alignleft", perform: showDescription))
        }
        return actions
    }

    private var preview: TitlePreviewContent {
        TitlePreviewContent(
            artwork: artwork, fallbackArtwork: media.background ?? media.poster, artworkAspect: 16 / 9,
            kicker: episode.episode.map { "Episode \($0)" }, title: episode.displayTitle,
            details: [comingDate.map { "Coming " + $0 }])
    }

    var body: some View {
        let watched = watched, downloaded = downloaded, comingDate = comingDate
        let layout = card.layout
        let shape = RoundedRectangle(cornerRadius: EpisodeCardLayout.cornerRadius, style: .continuous)
        ZStack(alignment: .bottom) {
            Button(action: play) { picture }
                .buttonStyle(.menuCard)
                .accessibilityLabel("\(episode.label), \(episode.displayTitle)")
                .accessibilityValue(
                    [
                        comingDate.map { "Coming " + $0 } ?? (watched ? "Watched" : "Unwatched"),
                        downloaded ? "Downloaded" : nil,
                    ].compactMap { $0 }.joined(separator: ", ")
                )
                .accessibilityHint("Plays a downloaded copy when available or opens online sources")
            buttons(comingDate: comingDate)
        }
        .frame(width: layout.width, height: layout.height)
        .overlay(alignment: .topTrailing) { watchedBadge(watched) }
        .overlay(alignment: .topLeading) {
            EpisodeDownloadBadge(media: media, episode: episode, downloaded: downloaded).padding(10)
        }
        .contentShape(.hoverEffect, shape).pointerLift()
        .titlePreview(cornerRadius: EpisodeCardLayout.cornerRadius) {
            preview
        } actions: {
            actions
        }
    }

    /// The still with the caption over its foot. Its shading, blur, corners and outline are part of the
    /// picture.
    private var picture: some View {
        let layout = card.layout
        return ZStack(alignment: .bottomLeading) {
            CachedArtworkImage(
                url: DownloadFiles.artworkURL(artwork), decodeSize: card.picture, fadesIn: true
            ) { phase in
                if let image = phase.image {
                    image.resizable()
                } else {
                    EpisodeCardPlaceholder(isLoading: artwork != nil && phase.error == nil)
                }
            }
            .frame(width: layout.width, height: layout.height)
            caption
        }
        .frame(width: layout.width, height: layout.height).contentShape(.interaction, Rectangle())
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: EpisodeCardLayout.captionSpacing) {
            Text(episode.episode.map { "EPISODE \($0)" } ?? "EPISODE")
                .font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            Text(episode.displayTitle).font(.headline).foregroundStyle(.white).lineLimit(1)
            Text(episode.overview ?? "")
                .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                .lineSpacing(EpisodeCardLayout.overviewLineSpacing)
                .lineLimit(EpisodeCardLayout.overviewLines, reservesSpace: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.top, EpisodeCardLayout.captionTop)
        .padding(.bottom, EpisodeCardLayout.captionBottom)
    }

    /// Play, with the episode's length or the day it comes out, and the options.
    private func buttons(comingDate: String?) -> some View {
        HStack(spacing: 8) {
            Button(action: play) {
                HStack(spacing: 5) {
                    Image(systemName: comingDate == nil ? "play.fill" : "calendar").font(.caption)
                    Text(comingDate ?? playbackLabel).font(.subheadline.weight(.medium))
                }
                .frame(
                    minWidth: Design.minimumHitTarget, minHeight: Design.minimumHitTarget, alignment: .leading
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                "Play \(episode.displayTitle), " + (comingDate.map { "coming " + $0 } ?? playbackLabel))
            Spacer(minLength: 4)
            Menu {
                TitlePreviewMenu { actions }
            } label: {
                Image(systemName: "ellipsis").font(.body.weight(.bold))
                    .frame(width: Design.minimumHitTarget, height: Design.minimumHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel("Options for \(episode.displayTitle)")
        }
        .foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 12).padding(.bottom, 8)
    }

    /// Marking an episode watched pops the badge in and draws its checkmark. One that was already
    /// watched just shows it.
    private func watchedBadge(_ watched: Bool) -> some View {
        ZStack {
            if watched {
                Circle().fill(.black.opacity(0.5)).frame(width: 28, height: 28)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .transition(.symbolEffect(.drawOn))
            }
        }
        .environment(\.colorScheme, .dark).padding(10)
        .allowsHitTesting(false).accessibilityHidden(true)
        .animation(reduceMotion ? nil : .spring(duration: 0.45, bounce: 0.3), value: watched)
    }
}

/// An episode card's shape while its still is on the way, or when it has none.
private struct EpisodeCardPlaceholder: View {
    let isLoading: Bool
    private let shape = RoundedRectangle(cornerRadius: EpisodeCardLayout.cornerRadius, style: .continuous)

    var body: some View {
        if isLoading {
            shape.fill(Design.skeleton)
        } else {
            shape.fill(Design.surface.gradient)
                .overlay {
                    Image(systemName: "film").font(.largeTitle).foregroundStyle(.white.opacity(0.18))
                }
                .overlay { shape.strokeBorder(.white.opacity(EpisodeCardLayout.outline), lineWidth: 0.5) }
        }
    }
}

/// An episode's top-left badge, as on Library posters: progress while it downloads, then the
/// downloaded arrow. A view of its own, so download progress redraws the badge, not the card.
private struct EpisodeDownloadBadge: View {
    @Environment(AppStore.self) private var store
    let media: MediaItem
    let episode: Episode
    let downloaded: Bool

    private var downloading: DownloadRecord? {
        let record = store.downloads.record(for: media, video: VideoSelection(episode: episode))
        return record?.phase == .completed ? nil : record
    }

    var body: some View {
        if let downloading {
            DownloadProgressBadge(record: downloading)
        } else if downloaded {
            DownloadedBadge()
        }
    }
}
