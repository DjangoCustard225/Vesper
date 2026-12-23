import SwiftUI
import VesperCore

/// The search page before anything is typed: a wall of tall tiles, what's trending and then genres, as
/// in the Apple TV app.
struct SearchHome: View {
    @Environment(AppStore.self) private var store
    @Environment(\.posterWidth) private var posterWidth
    let model: SearchHomeModel

    var body: some View {
        LazyVGrid(columns: Design.columns(posterWidth: posterWidth), spacing: Design.posterSpacing) {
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
        .buttonStyle(.plain)
        // Asked again once the network is back after failing, or when the TMDB key changes.
        .task(id: "\(model.failed ? NetworkRecovery.shared.revision : 0)|\(store.tmdbRevision)") {
            await model.load(from: store)
        }
    }
}
