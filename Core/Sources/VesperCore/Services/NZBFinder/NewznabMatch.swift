import Foundation

/// Decides whether a search result is the title that was searched for.
struct NewznabMatch {
    let item: NewznabItem
    let context: NZBSearchContext
    let titleSearch: Bool

    var isWanted: Bool {
        // A search by name is the way round wrong IDs, so there they don't rule anything out.
        if !titleSearch, hasAnotherTitlesID { return false }
        if context.isEpisode {
            guard hasRightEpisode, !hasAnotherVersionsYear else { return false }
        }
        return hasRightTitle
    }

    // MARK: - IDs

    /// The IDs both sides give, and whether they agree. An indexer leaves out IMDb's leading zeros, and
    /// uses 0 for "unknown".
    private var comparedIDs: [Bool] {
        func number(_ name: String) -> Int? {
            Int(item.attributes[name] ?? "").flatMap { $0 > 0 ? $0 : nil }
        }
        let imdb = NewznabIdentity.imdb(item.attributes["imdb"] ?? item.attributes["imdbid"])
        return [
            zip(imdb, NewznabIdentity.imdb(context.imdbID)).map { $0 == $1 },
            zip(number("tvdbid"), context.tvdbID).map { $0 == $1 },
            zip(number("tmdbid"), context.tmdbID).map { $0 == $1 },
        ].compactMap { $0 }
    }

    private func zip<Value>(_ first: Value?, _ second: Value?) -> (Value, Value)? {
        guard let first, let second else { return nil }
        return (first, second)
    }

    private var hasAnotherTitlesID: Bool { comparedIDs.contains(false) }
    private var hasSameID: Bool { comparedIDs.contains(true) }

    // MARK: - Episode

    private var hasRightEpisode: Bool {
        let season = Int(item.attributes["season"] ?? "")
        let episode = Int(item.attributes["episode"] ?? "")
        if let season, season != context.season { return false }
        if context.seasonPack { return isSeasonPack(season: season, episode: episode) }
        if item.attributes["episode"] != nil, episode != context.episode { return false }
        // Without both numbers, the release's name has to say which episode it is.
        return (season != nil && episode != nil) || nameHasEpisode || nameHasAirDate
    }

    /// Whether the release is a whole season. Many indexers answer with single episodes as well, some
    /// numbered 0, so the name must have the season and no episode.
    private func isSeasonPack(season: Int?, episode: Int?) -> Bool {
        let singleEpisode = #"(?i)(?<![a-z0-9])(?:s[0-9]+[ ._-]*e[0-9]+|[0-9]+x[0-9]+)(?![0-9])"#
        guard !nameMatches(singleEpisode), episode == nil || episode == 0 else { return false }
        let number = context.season!
        return season == number
            || nameMatches("(?i)(?<![a-z0-9])(?:s0*\(number)|season[ ._-]*0*\(number))(?![a-z0-9])")
    }

    private var nameHasEpisode: Bool {
        let season = context.season!, episode = context.episode!
        return nameMatches(
            "(?i)(?<![a-z0-9])(?:s0*\(season)[ ._-]*e0*\(episode)|0*\(season)x0*\(episode))(?![0-9])")
    }

    /// Daily shows go by date.
    private var nameHasAirDate: Bool {
        guard let date = context.airDate, date.count == 10 else { return false }
        let name = item.title.replacingOccurrences(of: ".", with: "-")
            .replacingOccurrences(of: "_", with: "-")
        return name.contains(date)
    }

    private func nameMatches(_ pattern: String) -> Bool {
        item.title.range(of: pattern, options: .regularExpression) != nil
    }

    // MARK: - Title

    private var hasRightTitle: Bool {
        let expected = NewznabTitle.keywords(context.title)
        let actual = NewznabTitle.keywords(item.title)
        // An episode search can return every show with that episode number, so without the show's ID
        // the name must start with the show's.
        if context.isEpisode, !titleSearch, !hasSameID {
            return !expected.isEmpty && actual.starts(with: expected)
        }
        guard titleSearch || (!context.isEpisode && !hasSameID) else { return true }

        let words = Set(NewznabTitle.words(item.title))
        // A title of nothing but small words is compared whole.
        let required = expected.isEmpty ? NewznabTitle.words(context.title) : expected
        guard required.allSatisfy(words.contains) else { return false }
        if context.isEpisode { return true }
        guard actual.starts(with: required) else { return false }
        guard let year = context.year else { return true }
        return words.contains(year) || item.attributes["year"] == year
    }

    /// Whether the name has a different year right after the show's title. The original and the 2024
    /// "Avatar" series share a name, and only that tells them apart.
    private var hasAnotherVersionsYear: Bool {
        guard let year = context.year,
            let found = NewznabTitle.yearAfterTitle(in: item.title, title: context.title)
        else { return false }
        return found != year
    }
}

/// Splits titles and release names into words that can be compared.
private enum NewznabTitle {
    private static let smallWords: Set<String> = ["the", "a", "an", "of", "and"]

    static func words(_ value: String) -> [String] {
        value.folding(
            options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")
        )
        .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    /// The words that count, as releases leave small ones out or add them.
    static func keywords(_ value: String) -> [String] {
        words(value).filter { !smallWords.contains($0) }
    }

    static func yearAfterTitle(in release: String, title: String) -> String? {
        let expected = keywords(title), actual = keywords(release)
        guard !expected.isEmpty, actual.count > expected.count, actual.starts(with: expected) else {
            return nil
        }
        let candidate = actual[expected.count]
        // Other numbers there are usually a picture size, such as 1080 or 2160.
        guard let year = Int(candidate), (1800...2099).contains(year) else { return nil }
        return candidate
    }
}
