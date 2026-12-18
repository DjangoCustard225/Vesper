import SwiftUI
import VesperCore

struct ContinueWatchingShelf: View {
    let records: [WatchRecord]
    @State private var prefetch = ArtworkPrefetchState()
    @State private var visible = false
    /// The cards' width, which follows the screen's.
    @State private var cardWidth: CGFloat = 0
    /// The title a card's pop-up asked to open, pushed from here, outside the lazy row.
    @State private var detail: MediaItem?

    private var artworkItems: [MediaItem] {
        records.map { record in
            var item = record.media
            item.poster = item.background ?? item.poster
            return item
        }
    }

    private var urls: [URL] { visible ? prefetch.urls(artworkItems) : [] }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 14) {
                ForEach(records, id: \.media.key) { record in
                    ContinueWatchingCard(record: record) { detail = $0 }
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.width
                        } action: {
                            cardWidth = $0
                        }
                        .onScrollVisibilityChange(threshold: 0.01) { active in
                            prefetch.visibility(active, key: record.media.key, items: artworkItems)
                        }
                }
            }.scrollTargetLayout()
        }
        .snapsToCards(margin: 20, stride: cardWidth + 14)
        .scrollIndicators(.hidden).appScrollEdges()
        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .prefetchArtwork(urls)
        .preparesTitlePages(visible ? records.map(\.media) : [])
        .navigationDestination(item: $detail) { DetailView(item: $0) }
        .onDisappear {
            visible = false
            prefetch.reset()
        }
    }
}

private struct ContinueWatchingCard: View {
    @Environment(AppStore.self) private var store
    let record: WatchRecord
    let viewDetails: (MediaItem) -> Void
    @Namespace private var zoom

    private var media: MediaItem { record.media }

    private var progress: Double { min(1, max(0, record.elapsed / record.duration)) }

    private var playbackLabel: String {
        let minutes = Int(min(99_999, ceil(max(0, record.duration - record.elapsed) / 60)))
        let remaining = "\(minutes)m"
        guard let episode = record.episodeKey?.split(separator: ":"), episode.count == 2 else {
            return remaining
        }
        return "S\(episode[0]) · E\(episode[1]) · " + remaining
    }

    var body: some View {
        NavigationLink {
            DetailView(item: media, startPlayback: true, resumeRecord: record)
                .zoomTransition(from: "card", in: zoom)
        } label: {
            HomePlaybackCard(item: media, subtitle: playbackLabel, progress: progress)
                .zoomSource("card", in: zoom)
        }
        .buttonStyle(.plain).hoverEffect(.lift)
        .accessibilityLabel("Resume \(media.name)")
        .accessibilityValue(playbackLabel + " remaining")
        .overlay(alignment: .bottomTrailing) {
            PlaybackCardOptions(name: media.name) {
                NavigationLink {
                    DetailView(item: media).zoomTransition(from: "card", in: zoom)
                } label: {
                    Label("View Details", systemImage: "info.circle")
                }
                MediaMenuActions(item: media)
                removeFromContinueWatching
            }
        }
        // After the options button, so the pop-up lifts the whole card.
        .titlePreview(cornerRadius: 16) {
            TitlePreviewContent(
                artwork: media.background ?? media.poster, fallbackArtwork: media.poster,
                artworkAspect: 16 / 9,
                title: media.name, details: [playbackLabel + " left"])
        } actions: {
            [TitlePreviewAction(title: "View Details", systemImage: "info.circle") { viewDetails(media) }]
                + MediaMenuActions.actions(for: media, store: store)
                + [
                    TitlePreviewAction(title: "Remove from Continue Watching", systemImage: "minus.circle") {
                        store.removeFromContinueWatching(media)
                    }
                ]
        }
    }

    private var removeFromContinueWatching: some View {
        Button("Remove from Continue Watching", systemImage: "minus.circle") {
            store.removeFromContinueWatching(media)
        }
    }
}
