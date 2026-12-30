import Foundation

enum TMDBAuthentication: Equatable {
    case apiKey(String), bearer(String)

    init(_ input: String) throws {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.lowercased().hasPrefix("bearer ") {
            value = String(value.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard (20...4096).contains(value.count),
            value.unicodeScalars.allSatisfy({
                CharacterSet(
                    charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._"
                ).contains($0)
            })
        else { throw TMDBError.invalidCredential }
        if value.count == 32 && value.allSatisfy(\.isHexDigit) {
            self = .apiKey(value)
        } else {
            self = .bearer(value)
        }
    }

    var value: String {
        switch self {
        case .apiKey(let value), .bearer(let value): value
        }
    }
}

struct TMDBConfiguration: Codable, Sendable {
    struct Images: Codable, Sendable {
        let secureBaseUrl: String
        let profileSizes: [String]
        let posterSizes: [String]
        let backdropSizes: [String]
        let logoSizes: [String]?
    }
    let images: Images

    /// An episode's still at the size its card shows. TMDB lists only tiny stills and the original, which
    /// can be over a megabyte, but its image server makes the backdrop sizes for any picture.
    func episodeImage(_ path: String?) -> String? {
        image(path, sizes: ["w780"], preferred: "w780")
    }

    func image(_ path: String?, sizes: [String], preferred: String) -> String? {
        guard let path, path.hasPrefix("/"), !path.contains(".."), !path.contains("?"), !path.contains("#"),
            let base = URL(string: images.secureBaseUrl), base.scheme == "https",
            base.host == "image.tmdb.org",
            let size = sizes.contains(preferred) ? preferred : sizes.first,
            size.allSatisfy({ $0.isLetter || $0.isNumber })
        else { return nil }
        return base.appending(path: size).appending(path: String(path.dropFirst()))
            .absoluteString
    }
}

struct TMDBFindResponse: Decodable {
    struct Match: Decodable { let id: Int }
    let movieResults: [Match]?
    let tvResults: [Match]?
}

struct TMDBDetails: Decodable {
    struct Images: Decodable {
        struct Asset: Decodable {
            let filePath: String?
            let iso6391: String?
            let width: Int?
            let voteAverage: Double?
        }
        let posters: [Asset]?
        let backdrops: [Asset]?
        let logos: [Asset]?
    }

    struct ExternalIDs: Decodable {
        let imdbId: String?
    }

    struct Season: Decodable {
        let seasonNumber: Int
        let episodeCount: Int?
    }

    struct UpcomingEpisode: Decodable {
        let airDate: String?
        let seasonNumber: Int?
        let episodeNumber: Int?
    }

    struct Genre: Decodable { let name: String }
    struct Person: Decodable {
        struct Role: Decodable { let character: String? }
        struct Job: Decodable { let job: String? }
        let id: Int
        let name: String
        let character: String?
        let roles: [Role]?
        let profilePath: String?
        let job: String?
        let jobs: [Job]?

        var isDirector: Bool { job == "Director" || jobs?.contains(where: { $0.job == "Director" }) == true }
    }

    struct Credits: Decodable {
        let cast: [Person]?
        let crew: [Person]?
    }
    let id: Int
    let overview: String?
    let tagline: String?
    let posterPath: String?
    let backdropPath: String?
    let releaseDate: String?
    let firstAirDate: String?
    let runtime: Int?
    let episodeRunTime: [Int]?
    let genres: [Genre]?
    let credits: Credits?
    let aggregateCredits: Credits?
    let createdBy: [Person]?
    let voteAverage: Double?
    let voteCount: Int?
    let externalIds: ExternalIDs?
    let seasons: [Season]?
    let images: Images?
    let originalLanguage: String?
    let productionCompanies: [Named]?
    let networks: [Named]?
    let productionCountries: [Country]?
    let originCountry: [String]?
    let status: String?
    let numberOfSeasons: Int?
    let numberOfEpisodes: Int?
    let nextEpisodeToAir: UpcomingEpisode?
    let releaseDates: ReleaseDates?
    let contentRatings: ContentRatings?
    let keywords: Keywords?

    /// Movies list keywords under "keywords", series under "results".
    struct Keywords: Decodable {
        let keywords: [Named]?
        let results: [Named]?
    }

    struct Named: Decodable { let name: String? }
    struct Country: Decodable { let iso31661: String? }
    struct ReleaseDates: Decodable {
        struct Region: Decodable {
            struct Release: Decodable {
                let certification: String?
                let type: Int?
            }
            let iso31661: String?
            let releaseDates: [Release]?
        }
        let results: [Region]?
    }

    struct ContentRatings: Decodable {
        struct Rating: Decodable {
            let iso31661: String?
            let rating: String?
        }
        let results: [Rating]?
    }
}

struct TMDBListing: Decodable {
    struct Entry: Decodable {
        let id: Int
        let mediaType: String?
        let title: String?
        let name: String?
        let overview: String?
        let posterPath: String?
        let backdropPath: String?
        let releaseDate: String?
        let firstAirDate: String?
        let voteAverage: Double?
        let voteCount: Int?
        let adult: Bool?
        let popularity: Double?
        let genreIds: [Int]?
        /// Only for someone's roles.
        let character: String?
        /// Only for someone's work behind the camera.
        let job: String?
        let department: String?

        /// A guest spot, as on a talk show, rather than a part.
        var isAppearance: Bool {
            let talk = [10763, 10767].contains { genreIds?.contains($0) == true }
            // "Self", "Self - Guest" or "Himself (archive footage)", but not a part such as "Selfridge".
            let role = character?.prefix { $0.isLetter }
            return talk || ["Self", "Himself", "Herself"].contains { role == $0 }
        }

        func item(type: String, configuration: TMDBConfiguration) -> MediaItem? {
            guard id > 0, adult != true, type == "movie" || type == "tv",
                let name = type == "movie" ? title : name, !name.isEmpty
            else { return nil }
            return MediaItem(
                id: "tmdb:\(type):\(id)", type: type == "tv" ? "series" : "movie", name: name,
                poster: configuration.image(
                    posterPath, sizes: configuration.images.posterSizes, preferred: "w500"),
                background: configuration.image(
                    backdropPath, sizes: configuration.images.backdropSizes, preferred: "w1280"),
                description: overview,
                releaseInfo: (type == "tv" ? firstAirDate : releaseDate).flatMap {
                    $0.isEmpty ? nil : String($0.prefix(4))
                },
                tmdbRating: (voteCount ?? 0) > 0 ? voteAverage : nil, genres: TMDBGenreName.all(genreIds))
        }
    }
    let page: Int
    let totalPages: Int
    let results: [Entry]
}

struct TMDBPersonCredits: Decodable {
    let id: Int
    let cast: [TMDBListing.Entry]
    let crew: [TMDBListing.Entry]?
}

struct TMDBSeasonResponse: Decodable, Sendable {
    struct Video: Decodable, Sendable {
        let name: String?
        let seasonNumber: Int
        let episodeNumber: Int
        let overview: String?
        let stillPath: String?
        let airDate: String?
        let runtime: Int?
    }
    let seasonNumber: Int
    let episodes: [Video]
}
