import SwiftUI
import VesperCore

/// A genre's page: rows of its movies and shows, the most popular first.
struct GenreView: View {
    @Environment(AppStore.self) private var store
    let genre: BrowseGenre
    @State private var model = GenreModel()
    /// How many rows have been built before they were scrolled to.
    @State private var builtAhead = 0

    var body: some View {
        ScrollView {
            // Not lazy, as on a title page: a few rows, kept rather than built again on the way back.
            VStack(alignment: .leading, spacing: 32) {
                if model.failed, !model.isLoading {
                    ErrorNotice(message: "These titles couldn’t be loaded.") { Task { await load() } }
                        .padding(.horizontal, Design.pageMargin)
                } else {
                    ForEach(Array(model.shelves.enumerated()), id: \.element.id) { index, shelf in
                        GenreShelf(shelf: shelf, isBuiltAhead: index < builtAhead) { Task { await load() } }
                            .equatable()
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12).padding(.bottom, 32)
        }
        .measuresScrolling("Genre")
        .appBackground().navigationTitle(genre.name).navigationBarTitleDisplayMode(.inline)
        // Asked again once the network is back after failing, or when the TMDB key changes.
        .task(id: "\(model.needsRetry ? NetworkRecovery.shared.revision : 0)|\(store.tmdbRevision)") {
            await load()
        }
        .task(id: model.isLoading) { await buildAhead() }
    }

    /// Builds the rows further down one at a time while nobody is scrolling, so they are there when
    /// reached. Only once the titles are in: built with the page, the rows out of sight asked for their
    /// pictures along with those on screen, and held them up.
    private func buildAhead() async {
        guard !model.isLoading, NetworkRecovery.shared.prefetchReach > 0 else { return }
        while builtAhead < model.shelves.count {
            try? await Task.sleep(for: .milliseconds(250))
            await UserIdle.wait()
            guard !Task.isCancelled else { return }
            builtAhead += 1
        }
    }

    private func load() async { await model.load(genre, from: store) }
}

/// One of the page's rows: only its space until it is about to scroll in, and from then on kept.
private struct GenreShelf: View {
    let shelf: GenreModel.Shelf
    let isBuiltAhead: Bool
    let retry: () -> Void
    @State private var isNear = false
    @Environment(\.posterWidth) private var posterWidth
    /// How far below the screen a row starts to be built.
    nonisolated private static let reach: CGFloat = 300

    var body: some View {
        if isNear || isBuiltAhead {
            row
        } else {
            // About as tall as the row will be.
            Color.clear.frame(height: 44 + posterWidth * 1.5)
                .onGeometryChange(for: Bool.self) { proxy in
                    let screen = proxy.bounds(of: .scrollView(axis: .vertical))?.height ?? .infinity
                    return proxy.frame(in: .scrollView(axis: .vertical)).minY < screen + Self.reach
                } action: { near in
                    if near { isNear = true }
                }
        }
    }

    private var row: some View {
        LoadingSwap(isLoading: !shelf.failed && shelf.items == nil) {
            titles
        } placeholder: {
            SkeletonShelf(horizontalPadding: Design.pageMargin)
        }
    }

    @ViewBuilder private var titles: some View {
        if shelf.failed {
            VStack(alignment: .leading, spacing: 12) {
                Text(shelf.row.title).sectionHeading().accessibilityAddTraits(.isHeader)
                ErrorNotice(message: "These titles couldn’t be loaded.", retry: retry)
            }
            .padding(.horizontal, Design.pageMargin)
        } else if let items = shelf.items {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink {
                    GenreListView(row: shelf.row)
                } label: {
                    CatalogHeading(title: shelf.row.title)
                }
                .buttonStyle(.card).accessibilityLabel("See all \(shelf.row.title)")
                .padding(.horizontal, Design.pageMargin)
                if shelf.row.isRanked {
                    GenreChartShelf(items: items)
                } else {
                    PosterShelf(items: items, horizontalPadding: Design.pageMargin)
                }
            }
        }
    }
}

/// The same row while its titles are, so another arriving leaves it alone.
extension GenreShelf: @MainActor Equatable {
    static func == (first: Self, second: Self) -> Bool {
        first.shelf == second.shelf && first.isBuiltAhead == second.isBuiltAhead
    }
}

/// Everything in one of a genre's rows.
private struct GenreListView: View {
    @Environment(AppStore.self) private var store
    let row: GenreRow
    @State private var model = CatalogController()
    @State private var loadedRevision: UUID?

    var body: some View {
        ScrollView {
            CatalogContentView(model: model, emptyTitle: "No titles available")
        }
        .id(loadedRevision).appBackground().measuresScrolling("Genre list")
        .navigationTitle(row.title).navigationBarTitleDisplayMode(.inline)
        .task(id: store.tmdbRevision) {
            if loadedRevision == store.tmdbRevision {
                if model.items.isEmpty, model.error == nil { await model.loadMore() }
                return
            }
            loadedRevision = store.tmdbRevision
            await model.load(store.source(matching: row.filter))
        }
        .onDisappear { model.cancel() }
    }
}
