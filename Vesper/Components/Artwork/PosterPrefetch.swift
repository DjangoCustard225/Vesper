import SwiftUI
import UIKit
import VesperCore

/// Which cards of a row or grid are on screen, for readying the pictures that come next.
///
/// Cards report as they come and go, dozens of times a second in a fast scroll. What the views read
/// follows a moment behind, so a flick costs a few updates rather than one for every card.
@MainActor @Observable
final class ArtworkPrefetchState {
    var isVisible = false
    private var visibleIDs: Set<String> = []
    private var forward = true
    @ObservationIgnored private var current: Set<String> = []
    @ObservationIgnored private var leadingIndex: Int?
    @ObservationIgnored private var publishing: Task<Void, Never>?
    @ObservationIgnored private var reports = 0
    /// Where each title is in the list, worked out again only when the list changes.
    @ObservationIgnored private var positions: [String: Int] = [:]
    @ObservationIgnored private var listed: [MediaItem] = []

    func visibility(_ visible: Bool, key: String, items: [MediaItem]) {
        index(items)
        update(visible, id: key)
    }

    func visibility(_ visible: Bool, id: String, rows: [ArtworkPrefetchWindow.Row]) {
        positions = Dictionary(rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        update(visible, id: id)
    }

    func position(of key: String, in items: [MediaItem]) -> Int? {
        index(items)
        return positions[key]
    }

    func urls(_ items: [MediaItem]) -> [URL] {
        guard NetworkRecovery.shared.prefetchReach > 0 else { return [] }
        return ArtworkPrefetchWindow.urls(items: items, visible: indices(in: items), forward: forward)
    }

    func urls(rows: [ArtworkPrefetchWindow.Row], width: CGFloat, posterWidth: CGFloat) -> [URL] {
        guard NetworkRecovery.shared.prefetchReach > 0 else { return [] }
        let count = max(1, Int(ceil(max(0, width - 40) / (posterWidth + Design.posterSpacing))))
        return ArtworkPrefetchWindow.urls(
            rows: rows, visibleRows: visibleIDs, forward: forward, posterCount: count)
    }

    /// The screens after the next one, nearest first, as far as the connection makes worthwhile.
    func later(_ items: [MediaItem]) -> [URL] {
        let visible = indices(in: items)
        return distances.flatMap {
            ArtworkPrefetchWindow.urls(items: items, visible: visible, forward: forward, distance: $0)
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
    func visibleItems(_ items: [MediaItem]) -> [MediaItem] { indices(in: items).map { items[$0] } }

    /// The same for a row whose cards show other pictures than their titles' own.
    func visible(_ titles: [MediaItem], shownAs artwork: [MediaItem]) -> [MediaItem] {
        guard titles.count == artwork.count else { return [] }
        return indices(in: artwork).map { titles[$0] }
    }

    func reset() {
        publishing?.cancel()
        publishing = nil
        isVisible = false
        current = []
        visibleIDs = []
        leadingIndex = nil
        forward = true
    }

    private func indices(in items: [MediaItem]) -> [Int] {
        index(items)
        return visibleIDs.compactMap { positions[$0] }.sorted()
    }

    private func index(_ items: [MediaItem]) {
        // The same list is recognised at once, however long it is.
        let changed = items != listed
        listed = items
        guard changed else { return }
        positions = Dictionary(
            items.enumerated().map { ($1.key, $0) }, uniquingKeysWith: { first, _ in first })
    }

    private func update(_ visible: Bool, id: String) {
        if visible { current.insert(id) } else { current.remove(id) }
        reports &+= 1
        guard publishing == nil else { return }
        publishing = Task { [weak self] in
            // At full speed the next screen is gone before its pictures are ready, so they wait for the
            // cards to come by more slowly, though never long.
            for _ in 0..<5 {
                let seen = self?.reports
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
                if self?.reports == seen { break }
            }
            guard let self else { return }
            publishing = nil
            publish()
        }
    }

    private func publish() {
        current = current.filter { positions[$0] != nil }
        if let next = current.compactMap({ positions[$0] }).min() {
            if let leadingIndex, next != leadingIndex, forward != (next > leadingIndex) {
                forward = next > leadingIndex
            }
            leadingIndex = next
        }
        if visibleIDs != current { visibleIDs = current }
    }
}

/// Reads the prefetch window for a row of cards, so one scrolling in or out redraws only this, not the
/// row and every card in it.
struct CardShelfPrefetch: ViewModifier {
    let prefetch: ArtworkPrefetchState
    /// Each card's picture, as its poster.
    let artwork: [MediaItem]
    /// How the cards draw their pictures.
    var size: ArtworkDecodeSize? = nil
    /// The same cards' titles, when their pages should be readied too.
    var titles: [MediaItem] = []

    func body(content: Content) -> some View {
        content.prefetchArtwork(prefetch.isVisible ? prefetch.urls(artwork) : [], size: size)
            .preparesTitlePages(prefetch.isVisible ? prefetch.visible(titles, shownAs: artwork) : [])
    }
}

struct PosterShelf: View {
    let items: [MediaItem]
    var horizontalPadding: CGFloat = 20
    @State private var prefetch = ArtworkPrefetchState()
    @State private var place = ShelfPlace()
    @Environment(\.displayScale) private var displayScale
    @Environment(\.posterWidth) private var posterWidth

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: Design.posterSpacing) {
                ForEach(items, id: \.key) { item in
                    NavigationLink {
                        TitlePage(item: item)
                    } label: {
                        PosterCard(
                            item: item, width: posterWidth,
                            decodeSize: PosterFinish.size(width: posterWidth, scale: displayScale))
                    }.buttonStyle(.menuCard).pointerLift()
                        .modifier(MediaContextMenu(item: item))
                        .onAppear { prefetch.visibility(true, key: item.key, items: items) }
                        .onDisappear { prefetch.visibility(false, key: item.key, items: items) }
                }
            }.scrollTargetLayout()
        }.snapsToCards(margin: horizontalPadding, stride: posterWidth + Design.posterSpacing).frame(
            height: posterWidth * 1.5
        )
        .scrollPosition(id: place.binding, anchor: .leading)
        .scrollIndicators(.hidden).appScrollEdges()
        .onScrollVisibilityChange(threshold: 0.01) { prefetch.isVisible = $0 }
        .modifier(
            PosterShelfPrefetch(prefetch: prefetch, items: items, width: posterWidth, scale: displayScale)
        )
        .onDisappear { prefetch.reset() }
    }
}

/// Where a row has been scrolled to. A reference, as keeping it in the row's state built the whole row
/// again for every card that passed.
@MainActor private final class ShelfPlace {
    private var card: String?
    var binding: Binding<String?> { Binding(get: { self.card }, set: { self.card = $0 }) }
}

/// Prefetch bookkeeping must not rebuild the shelf's navigation links during a scroll.
private struct PosterShelfPrefetch: ViewModifier {
    let prefetch: ArtworkPrefetchState
    let items: [MediaItem]
    let width: CGFloat
    let scale: CGFloat

    func body(content: Content) -> some View {
        let size = PosterFinish.size(width: width, scale: scale)
        RowPictures.shown = (width, scale)
        return content.prefetchArtwork(
            prefetch.isVisible ? prefetch.urls(items) : [], size: size,
            later: prefetch.isVisible ? prefetch.later(items) : []
        )
        .preparesTitlePages(prefetch.isVisible ? prefetch.visibleItems(items) : [])
    }
}

/// The sizes rows draw their pictures at, so a title page's can be made ready before it opens.
@MainActor enum RowPictures {
    /// The poster width and display scale of the last row shown.
    static var shown: (posterWidth: CGFloat, scale: CGFloat)?

    static var poster: ArtworkDecodeSize? {
        shown.flatMap { PosterFinish.size(width: $0.posterWidth, scale: $0.scale) }
    }

    static var portrait: ArtworkDecodeSize? {
        shown.flatMap { portrait(width: $0.posterWidth, scale: $0.scale) }
    }

    static var episode: ArtworkDecodeSize? {
        shown.flatMap {
            EpisodeCardLayout.fitting(
                posterWidth: $0.posterWidth, textSize: UIApplication.shared.preferredContentSizeCategory
            ).picture(scale: $0.scale)
        }
    }

    static func portrait(width: CGFloat, scale: CGFloat) -> ArtworkDecodeSize? {
        ArtworkDecodeSize(width: width, height: width, scale: scale, finish: .round)
    }
}
