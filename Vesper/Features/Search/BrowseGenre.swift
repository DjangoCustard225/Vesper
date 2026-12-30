import Foundation

/// A genre to browse, with TMDB's number for it. Movies and series are numbered apart, and a few
/// genres exist for only one of them.
struct BrowseGenre: Identifiable, Hashable {
    let name: String
    let symbol: String
    let tint: BrowseTint
    var movies: Int? = nil
    var series: Int? = nil
    /// Rows of movies that are in another genre too.
    var mixes: [Mix] = []
    /// How many ratings a well-known movie has. Some genres are watched by far fewer people.
    var wellKnown = 2000

    struct Mix: Hashable {
        let title: String
        let genre: Int
    }

    var id: String { name }

    static let all = [
        BrowseGenre(
            name: "Action", symbol: "bolt.fill", tint: BrowseTint(0xF6D88C, 0xEE4A1E), movies: 28,
            series: 10759,
            mixes: [
                Mix(title: "Action Comedies", genre: 35), Mix(title: "Sci-Fi Action", genre: 878),
                Mix(title: "War Action", genre: 10752), Mix(title: "Western Action", genre: 37),
            ]),
        BrowseGenre(
            name: "Comedy", symbol: "face.smiling", tint: BrowseTint(0x86ECF7, 0x3FAE58), movies: 35,
            series: 35,
            mixes: [
                Mix(title: "Romantic Comedies", genre: 10749), Mix(title: "Action Comedies", genre: 28),
                Mix(title: "Family Comedies", genre: 10751), Mix(title: "Crime Comedies", genre: 80),
            ]),
        BrowseGenre(
            name: "Drama", symbol: "theatermasks.fill", tint: BrowseTint(0xD2D4D6, 0x2C80E6), movies: 18,
            series: 18,
            mixes: [
                Mix(title: "Crime Dramas", genre: 80), Mix(title: "Romantic Dramas", genre: 10749),
                Mix(title: "Historical Dramas", genre: 36), Mix(title: "War Dramas", genre: 10752),
            ]),
        BrowseGenre(
            name: "Sci-Fi", symbol: "sparkles", tint: BrowseTint(0xA6EAF0, 0x23808F), movies: 878,
            series: 10765,
            mixes: [
                Mix(title: "Sci-Fi Action", genre: 28), Mix(title: "Sci-Fi Adventures", genre: 12),
                Mix(title: "Sci-Fi Horror", genre: 27), Mix(title: "Sci-Fi Comedies", genre: 35),
            ]),
        BrowseGenre(
            name: "Kids & Family", symbol: "figure.2.and.child.holdinghands",
            tint: BrowseTint(0xFFEDB4, 0xDE4785), movies: 10751, series: 10751,
            mixes: [
                Mix(title: "Animated Favorites", genre: 16), Mix(title: "Family Adventures", genre: 12),
                Mix(title: "Family Comedies", genre: 35), Mix(title: "Sing-Alongs", genre: 10402),
            ]),
        BrowseGenre(
            name: "Horror", symbol: "moon.fill", tint: BrowseTint(0xFFA08C, 0xB80F1C), movies: 27,
            mixes: [
                Mix(title: "Horror Mysteries", genre: 9648), Mix(title: "Sci-Fi Horror", genre: 878),
                Mix(title: "Horror Comedies", genre: 35),
            ]),
        BrowseGenre(
            name: "Thriller", symbol: "eye.fill", tint: BrowseTint(0xDDE985, 0x1F8A6E), movies: 53,
            mixes: [
                Mix(title: "Crime Thrillers", genre: 80), Mix(title: "Action Thrillers", genre: 28),
                Mix(title: "Mystery Thrillers", genre: 9648), Mix(title: "Sci-Fi Thrillers", genre: 878),
            ]),
        BrowseGenre(
            name: "Crime", symbol: "magnifyingglass", tint: BrowseTint(0xEADBB8, 0x86603A), movies: 80,
            series: 80,
            mixes: [
                Mix(title: "Crime Thrillers", genre: 53), Mix(title: "Crime Dramas", genre: 18),
                Mix(title: "Crime Comedies", genre: 35), Mix(title: "Crime Mysteries", genre: 9648),
            ]),
        BrowseGenre(
            name: "Romance", symbol: "heart.fill", tint: BrowseTint(0xFFD6DE, 0xE8396F), movies: 10749,
            mixes: [
                Mix(title: "Romantic Comedies", genre: 35), Mix(title: "Romantic Dramas", genre: 18),
                Mix(title: "Romantic Fantasies", genre: 14),
            ]),
        BrowseGenre(
            name: "Animation", symbol: "paintpalette.fill", tint: BrowseTint(0xFFE27A, 0xE8731A), movies: 16,
            series: 16,
            mixes: [
                Mix(title: "Animated Adventures", genre: 12), Mix(title: "Animated Comedies", genre: 35),
                Mix(title: "Animated Fantasies", genre: 14), Mix(title: "Animated Sci-Fi", genre: 878),
            ]),
        BrowseGenre(
            name: "Fantasy", symbol: "wand.and.stars", tint: BrowseTint(0xDCC8FF, 0x6E40DA), movies: 14,
            mixes: [
                Mix(title: "Fantasy Adventures", genre: 12), Mix(title: "Family Fantasies", genre: 10751),
                Mix(title: "Dark Fantasies", genre: 27), Mix(title: "Romantic Fantasies", genre: 10749),
            ]),
        BrowseGenre(
            name: "Mystery", symbol: "questionmark", tint: BrowseTint(0xB4C0FF, 0x3142B4), movies: 9648,
            series: 9648,
            mixes: [
                Mix(title: "Mystery Thrillers", genre: 53), Mix(title: "Crime Mysteries", genre: 80),
                Mix(title: "Horror Mysteries", genre: 27),
            ]),
        BrowseGenre(
            name: "Documentary", symbol: "globe", tint: BrowseTint(0xEAF2CF, 0x5C933A), movies: 99,
            series: 99,
            mixes: [
                Mix(title: "Music Documentaries", genre: 10402),
                Mix(title: "History Documentaries", genre: 36),
                Mix(title: "True Crime Documentaries", genre: 80),
            ], wellKnown: 300),
        BrowseGenre(
            name: "Reality", symbol: "video.fill", tint: BrowseTint(0xFFC8F2, 0xAC30C8), series: 10764),
    ]
}
