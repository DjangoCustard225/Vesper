import SwiftUI
import VesperCore

@MainActor @Observable
final class ArtworkPrefetchState {
    var isVisible = false
    private var visibleIDs: Set<String> = []
    private var leadingIndex: Int?
    private var forward = true

    func visibility(_ visible: Bool, key: String, items: [MediaItem]) {
        update(visible, id: key, orderedIDs: items.map(\.key))
    }

    func visibility(_ visible: Bool, id: String, rows: [ArtworkPrefetchWindow.Row]) {
        update(visible, id: id, orderedIDs: rows.map(\.id))
    }

    func urls(_ items: [MediaItem]) -> [URL] {
        guard NetworkRecovery.shared.prefetchReach > 0 else { return [] }
        return ArtworkPrefetchWindow.urls(items: items, visibleKeys: visibleIDs, forward: forward)
    }

    func urls(rows: [ArtworkPrefetchWindow.Row], width: CGFloat, posterWidth: CGFloat) -> [URL] {
        guard NetworkRecovery.shared.prefetchReach > 0 else { return [] }
        let count = max(1, Int(ceil(max(0, width - 40) / (posterWidth + Design.posterSpacing))))
        return ArtworkPrefetchWindow.urls(
            rows: rows, visibleRows: visibleIDs, forward: forward, posterCount: count)
    }

    /// The screens after the next one, nearest first, as far as the connection makes worthwhile.
    func later(_ items: [MediaItem]) -> [URL] {
        distances.flatMap {
            ArtworkPrefetchWindow.urls(
                items: items, visibleKeys: visibleIDs, forward: forward, distance: $0)
        }
    }

    func later(rows: [ArtworkPrefetchWindow.Row], width: CGFloat, posterWidth: CGFloat) -> [URL] {
        let count = max(1, Int(ceil(max(0, width - 40) / (posterWidth + Design.posterSpacing))))
        return distances.flatMap {
            ArtworkPrefetchWindow.urls(
                rows: rows, visibleRows: visibleIDs, forward: forward, posterCount: count, distance: $0)
        }
    }

    private var distances: [Int] {
        let reach = NetworkRecovery.shared.prefetchReach
        return reach > 1 ? Array(2...reach) : []
    }

    /// The titles on screen now, in the order they're shown.
    func visibleItems(_ items: [MediaItem]) -> [MediaItem] { items.filter { visibleIDs.contains($0.key) } }

    func reset() {
        isVisible = false
        visibleIDs = []
        leadingIndex = nil
        forward = true
    }

    private func update(_ visible: Bool, id: String, orderedIDs: [String]) {
        if visible { visibleIDs.insert(id) } else { visibleIDs.remove(id) }
        visibleIDs.formIntersection(orderedIDs)
        if let next = orderedIDs.firstIndex(where: { visibleIDs.contains($0) }) {
            if let leadingIndex, next != leadingIndex { forward = next > leadingIndex }
            leadingIndex = next
        }
    }
}

struct PosterShelf: View {
    let items: [MediaItem]
    var horizontalPadding: CGFloat = 20
    @State private var prefetch = ArtworkPrefetchState()
    @State private var visibleItem: String?
    @Environment(\.displayScale) private var displayScale
    @Environment(\.posterWidth) private var posterWidth

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Design.posterSpacing) {
                ForEach(items, id: \.key) { item in
                    NavigationLink {
                        DetailView(item: item)
                    } label: {
                        PosterCard(item: item, width: posterWidth)
                    }.buttonStyle(.plain).hoverEffect(.lift)
                        .modifier(MediaContextMenu(item: item))
                        .shelfScrollMotion()
                        .id(item.key)
                        .onScrollVisibilityChange(threshold: 0.01) { active in
                            prefetch.visibility(active, key: item.key, items: items)
                        }
                }
            }.scrollTargetLayout()
        }.snapsToCards(margin: horizontalPadding, stride: posterWidth + Design.posterSpacing).frame(
            height: posterWidth * 1.5
        )
        .scrollPosition(id: $visibleItem, anchor: .leading)
        .scrollIndicators(.hidden).appScrollEdges()
        .onScrollVisibilityChange(threshold: 0.01) { prefetch.isVisible = $0 }
        .modifier(
            PosterShelfPrefetch(prefetch: prefetch, items: items, width: posterWidth, scale: displayScale)
        )
        .onDisappear { prefetch.reset() }
    }
}

/// Prefetch bookkeeping must not rebuild the shelf's navigation links during a scroll.
private struct PosterShelfPrefetch: ViewModifier {
    let prefetch: ArtworkPrefetchState
    let items: [MediaItem]
    let width: CGFloat
    let scale: CGFloat

    func body(content: Content) -> some View {
        let size = ArtworkDecodeSize(width: width, height: width * 1.5, scale: scale)
        ShelfPosterDecode.last = size
        return content.prefetchArtwork(
            prefetch.isVisible ? prefetch.urls(items) : [], size: size,
            later: prefetch.isVisible ? prefetch.later(items) : []
        )
        .preparesTitlePages(prefetch.isVisible ? prefetch.visibleItems(items) : [])
    }
}

/// The size a poster shelf decodes its posters at, so a title page's Related row can be readied in
/// the same size before it opens.
@MainActor enum ShelfPosterDecode {
    static var last: ArtworkDecodeSize?
}
