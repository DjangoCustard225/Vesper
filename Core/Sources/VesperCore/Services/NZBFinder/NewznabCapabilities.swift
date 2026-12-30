import Foundation

/// What an indexer says it can search by, from its `caps` page.
struct NewznabCapabilities: Sendable {
    /// The most results it gives at once.
    var maximum = 50
    // The parameters each kind of search takes.
    var search: Set<String> = []
    var movie: Set<String> = []
    var tv: Set<String> = []

    /// The best search it can do for a title: by an ID it knows, or else by name.
    func query(_ context: NZBSearchContext, titleOnly: Bool) throws -> [URLQueryItem] {
        let parameters = context.isEpisode ? tv : movie
        let canNumberEpisodes =
            !context.isEpisode
            || (parameters.contains("season") && (context.seasonPack || parameters.contains("ep")))

        var function = context.isEpisode ? "tvsearch" : "movie"
        var values: [(name: String, value: String)] = []
        if !titleOnly, canNumberEpisodes,
            let id = Self.ids(of: context).first(where: { parameters.contains($0.name) })
        {
            values.append(id)
        } else if search.contains("q") {
            function = "search"
            values.append(("q", Self.words(for: context)))
        } else if parameters.contains("q"), canNumberEpisodes {
            values.append(("q", context.isEpisode ? context.title : Self.words(for: context)))
        } else {
            throw NZBFinderError.unsupported
        }
        if function == "tvsearch" {
            values.append(("season", String(context.season!)))
            if !context.seasonPack { values.append(("ep", String(context.episode!))) }
        }
        values += [("t", function), ("cat", context.isEpisode ? "5000" : "2000")]
        return values.map { URLQueryItem(name: $0.name, value: $0.value) }
    }

    /// The title's known IDs, most reliable first.
    private static func ids(of context: NZBSearchContext) -> [(name: String, value: String)] {
        let tvdb = context.isEpisode ? context.tvdbID.map(String.init) : nil
        let ids = [
            ("tvdbid", tvdb),
            ("imdbid", context.imdbID.flatMap(NewznabIdentity.imdb)),
            ("tmdbid", context.tmdbID.map(String.init)),
        ]
        return ids.compactMap { name, value in value.map { (name, $0) } }
    }

    /// "Title S01E02", "Title S01" or "Title 2024".
    private static func words(for context: NZBSearchContext) -> String {
        let suffix =
            context.isEpisode
            ? (context.seasonPack ? context.seasonToken : context.episodeToken) : context.year
        return [context.title, suffix].compactMap { $0 }.joined(separator: " ")
    }
}
