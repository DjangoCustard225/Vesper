import SwiftUI
import VesperCore

/// A genre to browse, with TMDB's number for it. Movies and series are numbered apart, and a few
/// genres exist for only one of them.
struct BrowseGenre: Identifiable, Hashable {
    let name: String
    let symbol: String
    let tint: BrowseTint
    var movies: Int? = nil
    var series: Int? = nil

    var id: String { name }

    static let all = [
        BrowseGenre(
            name: "Action", symbol: "bolt.fill", tint: BrowseTint(0xF6D88C, 0xEE4A1E), movies: 28,
            series: 10759),
        BrowseGenre(
            name: "Comedy", symbol: "face.smiling", tint: BrowseTint(0x86ECF7, 0x3FAE58), movies: 35,
            series: 35),
        BrowseGenre(
            name: "Drama", symbol: "theatermasks.fill", tint: BrowseTint(0xD2D4D6, 0x2C80E6), movies: 18,
            series: 18),
        BrowseGenre(
            name: "Sci-Fi", symbol: "sparkles", tint: BrowseTint(0xA6EAF0, 0x23808F), movies: 878,
            series: 10765),
        BrowseGenre(
            name: "Kids & Family", symbol: "figure.2.and.child.holdinghands",
            tint: BrowseTint(0xFFEDB4, 0xDE4785), movies: 10751, series: 10751),
        BrowseGenre(name: "Horror", symbol: "moon.fill", tint: BrowseTint(0xFFA08C, 0xB80F1C), movies: 27),
        BrowseGenre(name: "Thriller", symbol: "eye.fill", tint: BrowseTint(0xDDE985, 0x1F8A6E), movies: 53),
        BrowseGenre(
            name: "Crime", symbol: "magnifyingglass", tint: BrowseTint(0xEADBB8, 0x86603A), movies: 80,
            series: 80),
        BrowseGenre(
            name: "Romance", symbol: "heart.fill", tint: BrowseTint(0xFFD6DE, 0xE8396F), movies: 10749),
        BrowseGenre(
            name: "Animation", symbol: "paintpalette.fill", tint: BrowseTint(0xFFE27A, 0xE8731A), movies: 16,
            series: 16),
        BrowseGenre(
            name: "Fantasy", symbol: "wand.and.stars", tint: BrowseTint(0xDCC8FF, 0x6E40DA), movies: 14),
        BrowseGenre(
            name: "Mystery", symbol: "questionmark", tint: BrowseTint(0xB4C0FF, 0x3142B4), movies: 9648,
            series: 9648),
        BrowseGenre(
            name: "Documentary", symbol: "globe", tint: BrowseTint(0xEAF2CF, 0x5C933A), movies: 99, series: 99
        ),
        BrowseGenre(
            name: "Reality", symbol: "video.fill", tint: BrowseTint(0xFFC8F2, 0xAC30C8), series: 10764),
    ]
}

/// The most popular titles in a genre, as movies or series.
struct GenreView: View {
    @Environment(AppStore.self) private var store
    let genre: BrowseGenre
    @State private var type: String
    @State private var model = CatalogController()
    @State private var loaded: String?

    init(genre: BrowseGenre) {
        self.genre = genre
        _type = State(initialValue: genre.movies == nil ? "tv" : "movie")
    }

    private var key: String { type + store.tmdbRevision.uuidString }

    var body: some View {
        ScrollView {
            if genre.movies != nil, genre.series != nil {
                Picker("Type", selection: $type) {
                    Text("Movies").tag("movie")
                    Text("Series").tag("tv")
                }
                .pickerStyle(.segmented).controlSize(.large).frame(maxWidth: 420)
                .padding(.horizontal, 20).padding(.top, 8)
            }
            CatalogContentView(model: model, emptyTitle: "No titles available").id(loaded)
        }
        .appBackground().navigationTitle(genre.name)
        .task(id: key) {
            guard loaded != key, let id = type == "movie" ? genre.movies : genre.series else { return }
            loaded = key
            await model.load(store.genreSource(id, type: type))
        }
    }
}
