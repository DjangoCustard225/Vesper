import Foundation
import VesperCore

/// One row of a genre's page.
struct GenreRow: Identifiable, Hashable {
    let title: String
    let filter: TMDBFilter
    /// Shown as a chart, with its first ten numbered.
    var isRanked = false

    var id: String { title }
}

extension BrowseGenre {
    /// The genre's most popular titles.
    var popular: TMDBFilter {
        TMDBFilter(type: movies == nil ? "tv" : "movie", genres: [movies ?? series].compactMap { $0 })
    }

    func rows(on day: Date) -> [GenreRow] {
        var top: [GenreRow] = []
        var new: [GenreRow] = []
        var rated: [GenreRow] = []
        var more: [GenreRow] = []
        if let movies {
            top.append(
                GenreRow(
                    title: "Top \(name) Movies",
                    filter: TMDBFilter(type: "movie", genres: [movies], until: day, minimumVotes: 50),
                    isRanked: true))
            new.append(
                GenreRow(
                    title: "New Movie Releases",
                    filter: TMDBFilter(
                        type: "movie", genres: [movies], from: day.days(-120), until: day, minimumVotes: 10)))
            rated.append(
                GenreRow(
                    title: "Highest Rated Movies",
                    filter: TMDBFilter(
                        type: "movie", genres: [movies], minimumVotes: wellKnown, order: .rating)))
            more = mixes.map {
                GenreRow(
                    title: $0.title,
                    filter: TMDBFilter(
                        type: "movie", genres: [movies, $0.genre], until: day,
                        minimumVotes: wellKnown / 10))
            }
            more.append(
                GenreRow(
                    title: "80s and 90s \(name)",
                    filter: TMDBFilter(
                        type: "movie", genres: [movies], from: .year(1980), until: .year(2000).days(-1),
                        minimumVotes: wellKnown / 10)))
            more.append(
                GenreRow(
                    title: "Hidden Gems",
                    filter: TMDBFilter(
                        type: "movie", genres: [movies], until: day.years(-1), minimumRating: 7.3,
                        minimumVotes: 150, maximumVotes: 800)))
        }
        if let series {
            top.append(
                GenreRow(
                    title: "Top \(name) Shows",
                    filter: TMDBFilter(type: "tv", genres: [series], until: day, minimumVotes: 100),
                    isRanked: true))
            new.append(
                GenreRow(
                    title: "New Shows",
                    filter: TMDBFilter(
                        type: "tv", genres: [series], from: day.days(-240), until: day, minimumVotes: 10)))
            rated.append(
                GenreRow(
                    title: "Highest Rated Shows",
                    filter: TMDBFilter(
                        type: "tv", genres: [series], minimumVotes: min(500, wellKnown / 2), order: .rating)))
        }
        return top + new + rated + more
    }
}

extension Date {
    fileprivate func days(_ count: Int) -> Date { addingTimeInterval(Double(count) * 86_400) }
    fileprivate func years(_ count: Int) -> Date { days(count * 365) }
    fileprivate static func year(_ year: Int) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar.date(from: DateComponents(year: year)) ?? .distantPast
    }
}
