/// TMDB's genres by number, as its lists give only those.
public enum TMDBGenreName {
    private static let names: [Int: String] = [
        12: "Adventure", 14: "Fantasy", 16: "Animation", 18: "Drama", 27: "Horror", 28: "Action",
        35: "Comedy", 36: "History", 37: "Western", 53: "Thriller", 80: "Crime", 99: "Documentary",
        878: "Science Fiction", 9648: "Mystery", 10402: "Music", 10749: "Romance", 10751: "Family",
        10752: "War", 10759: "Action & Adventure", 10762: "Kids", 10763: "News", 10764: "Reality",
        10765: "Sci-Fi & Fantasy", 10766: "Soap", 10767: "Talk", 10768: "War & Politics", 10770: "TV Movie",
    ]

    static func all(_ ids: [Int]?) -> [String]? {
        let found = (ids ?? []).compactMap { names[$0] }
        return found.isEmpty ? nil : found
    }

    /// A name short enough for a poster: "Sci-Fi" for "Science Fiction", "Action" for "Action & Adventure".
    public static func short(_ name: String) -> String {
        if name == "Science Fiction" { return "Sci-Fi" }
        return name.components(separatedBy: " & ").first ?? name
    }
}
