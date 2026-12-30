import SwiftUI

/// The search page before anything is typed: a wall of tall tiles, what's trending and then genres, as
/// in the Apple TV app.
struct SearchHome: View {
    @Environment(AppStore.self) private var store
    @Environment(\.posterWidth) private var posterWidth
    let model: SearchHomeModel
    @State private var width: CGFloat = 0

    /// As many tiles across as fit, or one more where the last would be left on a row by itself.
    private var columns: [GridItem] {
        guard width > 0 else { return Design.columns(posterWidth: posterWidth) }
        let spacing = Design.posterSpacing, tiles = BrowseGenre.all.count + 1
        var count = max(2, Int((width + spacing) / (posterWidth + spacing)))
        if count > 3, tiles % count == 1 { count += 1 }
        return Array(repeating: GridItem(.flexible(), spacing: spacing, alignment: .top), count: count)
    }

    var body: some View {
        LazyVGrid(columns: columns, spacing: Design.posterSpacing) {
            NavigationLink {
                TrendingView(model: model)
            } label: {
                BrowseTile(
                    name: "Trending Today", symbol: "chart.line.uptrend.xyaxis",
                    artwork: model.trendingArtwork, tint: nil)
            }
            ForEach(BrowseGenre.all) { genre in
                NavigationLink {
                    GenreView(genre: genre)
                } label: {
                    BrowseTile(
                        name: genre.name, symbol: genre.symbol, artwork: model.genreArtwork[genre.id],
                        tint: genre.tint)
                }
            }
        }
        .buttonStyle(.card)
        .onGeometryChange(for: CGFloat.self) {
            $0.size.width
        } action: {
            width = $0
        }
        // Asked again once the network is back after failing, when the TMDB key changes, and when Vesper
        // comes back after a while, as Home is.
        .task(
            id:
                "\(model.failed ? NetworkRecovery.shared.revision : 0)|\(store.tmdbRevision)|\(store.homeFreshness)"
        ) {
            await model.load(from: store)
        }
    }
}
