import Foundation
import Observation

public struct PersonCredit: Codable, Hashable, Identifiable, Sendable {
    public let media: MediaItem
    public let genreIDs: [Int]
    public let popularity: Double
    public let releaseDate: String?
    public let voteCount: Int

    public var id: String { media.key }
}

public enum FilmographySort: String, CaseIterable, Identifiable, Sendable {
    case popularity, rating, newest, oldest, title

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .popularity: "Popularity"
        case .rating: "Rating"
        case .newest: "Newest first"
        case .oldest: "Oldest first"
        case .title: "Title A–Z"
        }
    }
}

/// What someone did behind the camera.
public struct PersonWork: Codable, Hashable, Sendable {
    public enum Job: String, Codable, CaseIterable, Sendable {
        case director = "Director"
        case producer = "Producer"
        case writer = "Writer"

        /// From TMDB's name for a job. There are dozens, and most don't make a row of their own.
        init?(job: String?, department: String?) {
            switch job {
            case "Director": self = .director
            case let job? where job.hasSuffix("Producer"): self = .producer
            case "Creator": self = .writer
            default:
                guard department == "Writing" else { return nil }
                self = .writer
            }
        }
    }

    public let job: Job
    public let credits: [PersonCredit]
}

/// One row of titles on someone's page.
public struct PersonRow: Hashable, Identifiable, Sendable {
    public let title: String
    let credits: [PersonCredit]
    public var id: String { title }

    public func items(sort: FilmographySort = .popularity) -> [MediaItem] {
        credits.sorted { lhs, rhs in
            switch sort {
            case .popularity:
                if lhs.popularity != rhs.popularity { return lhs.popularity > rhs.popularity }
            case .rating:
                let left = lhs.media.tmdbRating ?? -1, right = rhs.media.tmdbRating ?? -1
                if left != right { return left > right }
                if lhs.voteCount != rhs.voteCount { return lhs.voteCount > rhs.voteCount }
            case .newest, .oldest:
                if lhs.releaseDate != rhs.releaseDate {
                    guard let left = lhs.releaseDate else { return false }
                    guard let right = rhs.releaseDate else { return true }
                    return sort == .newest ? left > right : left < right
                }
            case .title:
                let order = lhs.media.name.localizedStandardCompare(rhs.media.name)
                if order != .orderedSame { return order == .orderedAscending }
            }
            if lhs.popularity != rhs.popularity { return lhs.popularity > rhs.popularity }
            let order = lhs.media.name.localizedStandardCompare(rhs.media.name)
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }.map(\.media)
    }
}

public struct PersonFilmography: Codable, Sendable {
    /// Titles they act in.
    public let credits: [PersonCredit]
    /// Titles they are in as themselves, which would otherwise crowd out the ones they act in.
    public let appearances: [PersonCredit]
    public let work: [PersonWork]

    init(credits: [PersonCredit], appearances: [PersonCredit] = [], work: [PersonWork] = []) {
        self.credits = credits
        self.appearances = appearances
        self.work = work
    }

    private static let genres: [(title: String, ids: Set<Int>)] = [
        ("Kids & Family", [10751, 10762]), ("Action", [28, 10759]), ("Comedy", [35]), ("Drama", [18]),
        ("Sci-Fi", [878, 10765]), ("Thriller", [53]), ("Horror", [27]), ("Romance", [10749]),
        ("Crime", [80]), ("Animation", [16]), ("Documentary", [99]),
    ]

    /// Movies and series, the genres they appear in most, and what they made. Someone known for making
    /// them has that first.
    public var rows: [PersonRow] {
        var screen = [
            PersonRow(title: "Movies", credits: credits.filter { $0.media.type == "movie" }),
            PersonRow(title: "Shows", credits: credits.filter { $0.media.type == "series" }),
        ]
        screen += Self.genres.map { genre in
            PersonRow(
                title: genre.title, credits: credits.filter { !genre.ids.isDisjoint(with: $0.genreIDs) })
        }.filter { $0.credits.count >= 4 }.enumerated().sorted {
            ($1.element.credits.count, $0.offset) < ($0.element.credits.count, $1.offset)
        }.prefix(3).map(\.element)
        let made = PersonWork.Job.allCases.compactMap { job in
            work.first { $0.job == job }.map { PersonRow(title: job.rawValue, credits: $0.credits) }
        }
        let known = (made.map(\.credits.count).max() ?? 0) > credits.count
        let rows = known ? made + screen : screen + made
        return (rows + [PersonRow(title: "Appearances", credits: appearances)]).filter { !$0.credits.isEmpty }
    }
}

@MainActor @Observable
public final class PersonFilmographyController {
    public private(set) var value: PersonFilmography?
    public private(set) var loading = false
    public private(set) var error: String?
    @ObservationIgnored private var generation = UUID()

    public init() {}

    public func clear() {
        generation = UUID()
        value = nil
        loading = false
        error = nil
    }

    public func load(using fetch: @MainActor () async throws -> PersonFilmography) async {
        let current = UUID()
        generation = current
        loading = true
        error = nil
        defer { if generation == current { loading = false } }
        do {
            let result = try await fetch()
            guard !Task.isCancelled, generation == current else { return }
            value = result
        } catch is CancellationError {} catch {
            if !Task.isCancelled, generation == current { self.error = error.localizedDescription }
        }
    }
}
