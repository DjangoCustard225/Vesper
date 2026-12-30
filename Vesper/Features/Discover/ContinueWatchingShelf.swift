import SwiftUI
import VesperCore

struct ContinueWatchingShelf: View {
    let records: [WatchRecord]
    @State private var prefetch = ArtworkPrefetchState()
    /// The cards' width, which follows the screen's.
    @State private var cardWidth: CGFloat = 0
    /// The title a card's pop-up asked to open, pushed from here, outside the lazy row.
    @State private var detail: MediaItem?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var artworkItems: [MediaItem] {
        records.map { record in
            var item = record.media
            item.poster = item.background ?? item.poster
            return item
        }
    }

    var body: some View {
        let artwork = artworkItems
        ScrollView(.horizontal) {
            LazyHStack(spacing: 14) {
                ForEach(records, id: \.media.key) { record in
                    ContinueWatchingCard(record: record) { detail = $0 }.equatable()
                        .onGeometryChange(for: CGFloat.self) {
                            $0.size.width
                        } action: {
                            cardWidth = $0
                        }
                        .onAppear { prefetch.visibility(true, key: record.media.key, items: artwork) }
                        .onDisappear { prefetch.visibility(false, key: record.media.key, items: artwork) }
                }
            }.scrollTargetLayout()
                .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: records.map(\.media.key))
        }
        .snapsToCards(margin: 20, stride: cardWidth + 14)
        .scrollIndicators(.hidden).appScrollEdges()
        .onScrollVisibilityChange(threshold: 0.01) { prefetch.isVisible = $0 }
        .modifier(CardShelfPrefetch(prefetch: prefetch, artwork: artwork, titles: records.map(\.media)))
        .navigationDestination(item: $detail) { DetailView(item: $0) }
        .onDisappear { prefetch.reset() }
    }
}

private struct ContinueWatchingCard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let record: WatchRecord
    let viewDetails: (MediaItem) -> Void

    private var media: MediaItem { record.media }

    var body: some View {
        NavigationLink {
            TitlePage(item: media, startPlayback: true, resumeRecord: record)
        } label: {
            HomePlaybackCard(item: media, subtitle: record.resumeLabel, progress: record.fractionWatched)
        }
        .buttonStyle(.menuCard).pointerLift()
        .accessibilityLabel("Resume \(media.name)")
        .accessibilityValue(record.resumeLabel + " left")
        .overlay(alignment: .bottomTrailing) {
            PlaybackCardOptions(name: media.name) { TitlePreviewMenu { actions } }
        }
        // After the options button, so the pop-up lifts the whole card.
        .titlePreview(cornerRadius: 16) {
            TitlePreviewContent(
                artwork: media.background ?? media.poster, fallbackArtwork: media.poster,
                artworkAspect: 16 / 9,
                title: media.name, details: [record.resumeLabel + " left"])
        } actions: {
            actions
        }
    }

    private var actions: [TitlePreviewAction] {
        [TitlePreviewAction(title: "View Details", systemImage: "info.circle") { viewDetails(media) }]
            + MediaMenuActions.actions(for: media, store: store)
            + [
                TitlePreviewAction(title: "Remove from Continue Watching", systemImage: "minus.circle") {
                    // The last one takes its row along, and the rows below move up.
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) {
                        store.removeFromContinueWatching(media)
                    }
                }
            ]
    }
}

/// The same card while its record is, so progress in one title leaves the others alone.
extension ContinueWatchingCard: @MainActor Equatable {
    static func == (first: Self, second: Self) -> Bool { first.record == second.record }
}
