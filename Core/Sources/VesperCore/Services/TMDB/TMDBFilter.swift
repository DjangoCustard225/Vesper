import Foundation

/// Which movies or series to list, and in what order.
public struct TMDBFilter: Hashable, Sendable {
    public enum Order: String, Sendable {
        case popularity = "popularity.desc"
        case rating = "vote_average.desc"
    }

    /// "movie" or "tv".
    public let type: String
    /// TMDB's numbers. A title is in all of them.
    public let genres: [Int]
    /// The first and last day a title may have come out.
    public var from: Date?
    public var until: Date?
    public var minimumRating: Double?
    /// How many people have rated it, which leaves out titles nobody knows.
    public var minimumVotes: Int?
    public var maximumVotes: Int?
    public var order: Order

    public init(
        type: String, genres: [Int], from: Date? = nil, until: Date? = nil, minimumRating: Double? = nil,
        minimumVotes: Int? = nil, maximumVotes: Int? = nil, order: Order = .popularity
    ) {
        self.type = type
        self.genres = genres
        self.from = from
        self.until = until
        self.minimumRating = minimumRating
        self.minimumVotes = minimumVotes
        self.maximumVotes = maximumVotes
        self.order = order
    }

    var isValid: Bool { (type == "movie" || type == "tv") && !genres.isEmpty && genres.allSatisfy { $0 > 0 } }

    var query: [URLQueryItem] {
        let released = type == "movie" ? "primary_release_date" : "first_air_date"
        let day = Date.ISO8601FormatStyle().year().month().day()
        let limits: [(String, String?)] = [
            ("with_genres", genres.map(String.init).joined(separator: ",")),
            ("sort_by", order.rawValue), ("include_adult", "false"),
            (released + ".gte", from?.formatted(day)), (released + ".lte", until?.formatted(day)),
            ("vote_average.gte", minimumRating.map { String($0) }),
            ("vote_count.gte", minimumVotes.map(String.init)),
            ("vote_count.lte", maximumVotes.map(String.init)),
        ]
        return limits.compactMap { name, value in value.map { URLQueryItem(name: name, value: $0) } }
    }
}
