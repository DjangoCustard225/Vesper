import SwiftUI
import VesperCore

struct EpisodeShelf: View {
    let media: MediaItem
    let episodes: [Episode]
    var initialEpisodeID: String? = nil
    let play: (Episode) -> Void
    var chooseOnline: ((Episode) -> Void)? = nil
    var download: ((Episode) -> Void)? = nil
    let showDescription: (Episode) -> Void
    @State private var position = ScrollPosition(idType: String.self, edge: .leading)
    @State private var prefetch = ArtworkPrefetchState()
    @State private var visible = false
    @State private var positionedEpisodeID: String?
    /// The card's width, as `EpisodeCard` sizes it.
    @ScaledMetric(relativeTo: .body) private var cardWidth = 240.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var artworkItems: [MediaItem] {
        episodes.map {
            MediaItem(
                id: $0.id, type: "episode", name: $0.displayTitle,
                poster: $0.thumbnail ?? media.background ?? media.poster)
        }
    }

    private var urls: [URL] { visible ? prefetch.urls(artworkItems) : [] }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12) {
                ForEach(episodes) { episode in
                    EpisodeCard(
                        media: media, episode: episode,
                        play: { play(episode) }, showDescription: { showDescription(episode) },
                        chooseOnline: chooseOnline.map { action in { action(episode) } },
                        download: download.map { action in { action(episode) } }
                    )
                    .id(episode.id)
                    .onScrollVisibilityChange(threshold: 0.01) { active in
                        prefetch.visibility(active, key: "episode:" + episode.id, items: artworkItems)
                    }
                }
            }.scrollTargetLayout()
        }
        .snapsToCards(margin: 20, stride: cardWidth + 12)
        .scrollPosition($position, anchor: .leading)
        .defaultScrollAnchor(.leading, for: .initialOffset)
        .scrollIndicators(.hidden).appScrollEdges()
        .task(id: episodes.first { $0.id == initialEpisodeID }?.id) {
            guard let id = initialEpisodeID, positionedEpisodeID != id,
                episodes.contains(where: { $0.id == id })
            else { return }
            positionedEpisodeID = id
            // Position this horizontal scroll view only, keeping the surrounding detail page still.
            // A short glide shows why the row starts part-way through the season.
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.45)) {
                position.scrollTo(id: id, anchor: .leading)
            }
        }
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .prefetchArtwork(urls)
        .onDisappear {
            visible = false
            prefetch.reset()
        }
    }
}

/// Same footprint as `EpisodeShelf`, shown while a season's episodes load.
struct EpisodeShelfPlaceholder: View {
    @ScaledMetric(relativeTo: .body) private var cardWidth = 240.0
    @ScaledMetric(relativeTo: .body) private var cardHeight = 248.0

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(0..<4, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Design.skeleton)
                        .frame(width: cardWidth, height: cardHeight)
                }
            }.skeletonPulse()
        }
        .contentMargins(.horizontal, 20, for: .scrollContent)
        .scrollIndicators(.hidden).scrollDisabled(true)
        .accessibilityElement().accessibilityLabel("Loading episodes")
    }
}

struct EpisodeCard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let media: MediaItem
    let episode: Episode
    let play: () -> Void
    let showDescription: () -> Void
    var chooseOnline: (() -> Void)? = nil
    var download: (() -> Void)? = nil
    @ScaledMetric(relativeTo: .body) private var cardWidth = 240.0
    @ScaledMetric(relativeTo: .body) private var cardHeight = 248.0
    /// The caption's height, for where the frosted strip behind it begins.
    @State private var captionHeight: CGFloat = 0

    private var watched: Bool { store.isWatched(media, episode: episode) }
    private var artwork: String? { episode.thumbnail ?? media.background ?? media.poster }
    private var artworkURL: URL? { DownloadFiles.artworkURL(artwork) }

    /// A frosted strip behind the caption: the card's art, blurred once and cached with its fade
    /// baked in. A live material and mask redraw on every frame of a scroll.
    private var captionWash: BlurWash {
        let strip = min(cardHeight, captionHeight + 24)
        let top = (cardHeight - strip) / max(cardHeight, 1)
        return BlurWash(
            aspect: cardWidth / max(cardHeight, 1), fade: (top, top + 0.25 * strip / max(cardHeight, 1)),
            saturation: 1.2, dim: 0.25)
    }
    private var downloaded: Bool {
        // The completed-title check only changes when a download finishes, so a show with nothing
        // downloaded doesn't redraw its episodes as other downloads save their progress.
        store.downloads.hasCompletedTitle(media)
            && store.downloads.completed.contains {
                DownloadPlayback.matches($0, media: media, videoID: episode.id, episode: episode)
            }
    }

    private var playbackLabel: String {
        if let runtime = episode.runtimeMinutes { return "\(runtime)m" }
        return "Play"
    }

    private var actions: [TitlePreviewAction] {
        var actions = [TitlePreviewAction(title: "Play episode", systemImage: "play", perform: play)]
        if let chooseOnline {
            actions.append(
                TitlePreviewAction(
                    title: "Choose Online Source", systemImage: "network", perform: chooseOnline))
        }
        if let download {
            actions.append(
                TitlePreviewAction(title: "Download", systemImage: "arrow.down.circle", perform: download))
        }
        if WatchProgress.supports(media), media.type == "series" {
            let watched = watched
            actions.append(
                TitlePreviewAction(
                    title: watched ? "Mark as Unwatched" : "Mark as Watched",
                    systemImage: watched ? "circle" : "checkmark.circle"
                ) {
                    Haptics.play(watched ? .light : .success)
                    store.setWatched(!watched, for: media, episode: episode)
                })
        }
        if let overview = episode.overview, !overview.isEmpty {
            actions.append(
                TitlePreviewAction(
                    title: "Episode description", systemImage: "text.alignleft", perform: showDescription))
        }
        return actions
    }

    @ViewBuilder private var menuActions: some View {
        ForEach(actions) { action in
            Button(action.title, systemImage: action.systemImage, action: action.perform)
        }
    }

    private var preview: TitlePreviewContent {
        TitlePreviewContent(
            artwork: artwork, fallbackArtwork: media.background ?? media.poster, artworkAspect: 16 / 9,
            kicker: episode.episode.map { "Episode \($0)" }, title: episode.displayTitle)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Button(action: play) {
                ZStack(alignment: .bottomLeading) {
                    Artwork(url: artwork)
                        .frame(width: cardWidth, height: cardHeight)
                    LinearGradient(
                        colors: [.clear, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom)
                    if captionHeight > 0 {
                        BlurredArtwork(url: artworkURL, amount: 0.06, wash: captionWash)
                            .frame(width: cardWidth, height: cardHeight).clipped()
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(episode.episode.map { "EPISODE \($0)" } ?? "EPISODE")
                            .font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                        Text(episode.displayTitle).font(.headline).foregroundStyle(.white).lineLimit(1)
                        Text(episode.overview ?? "")
                            .font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineSpacing(2)
                            .lineLimit(3, reservesSpace: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.top, 12).padding(.bottom, 58)
                    .onGeometryChange(for: CGFloat.self) {
                        $0.size.height.rounded()
                    } action: {
                        captionHeight = $0
                    }
                }.frame(width: cardWidth, height: cardHeight).contentShape(.interaction, Rectangle())
            }.buttonStyle(.plain)
                .accessibilityLabel("\(episode.label), \(episode.displayTitle)")
                .accessibilityValue(
                    [watched ? "Watched" : "Unwatched", downloaded ? "Downloaded" : nil].compactMap { $0 }
                        .joined(separator: ", ")
                )
                .accessibilityHint("Plays a downloaded copy when available or opens online sources")
            HStack(spacing: 8) {
                Button(action: play) {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill").font(.caption)
                        Text(playbackLabel).font(.subheadline.weight(.medium))
                    }.frame(
                        minWidth: Design.minimumHitTarget, minHeight: Design.minimumHitTarget,
                        alignment: .leading
                    )
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Play \(episode.displayTitle), \(playbackLabel)")
                Spacer(minLength: 4)
                Menu {
                    menuActions
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.bold))
                        .frame(width: Design.minimumHitTarget, height: Design.minimumHitTarget).contentShape(
                            Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Options for \(episode.displayTitle)")
            }.foregroundStyle(.white.opacity(0.7)).padding(.horizontal, 12).padding(.bottom, 8)
        }
        .frame(width: cardWidth, height: cardHeight)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(
                .white.opacity(0.16), lineWidth: 0.5)
        }
        .overlay(alignment: .topTrailing) {
            // Marking an episode watched pops the badge in and draws its checkmark; an episode that
            // was already watched just shows it.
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
        .overlay(alignment: .topLeading) {
            EpisodeDownloadBadge(media: media, episode: episode, downloaded: downloaded).padding(10)
        }
        .titlePreview(cornerRadius: 14) {
            preview
        } actions: {
            actions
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
        store.downloads.records.first { record in
            guard record.phase != .completed else { return false }
            // The playback match only counts finished files; ask it about this one as if finished.
            var candidate = record
            candidate.phase = .completed
            return DownloadPlayback.matches(candidate, media: media, videoID: episode.id, episode: episode)
        }
    }

    var body: some View {
        if let downloading {
            DownloadProgressBadge(record: downloading)
        } else if downloaded {
            DownloadedBadge()
        }
    }
}
