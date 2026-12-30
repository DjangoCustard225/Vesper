import Foundation

public enum MetadataProvider: String, Codable, Hashable, Sendable { case tmdb, tvdb }

public struct DetailArtwork: Codable, Hashable, Sendable {
    public let textlessPosterURL: String?
    public let backdropURL: String?
    /// The regular poster, title printed on it, for a title with no textless one. A page showing
    /// it leaves out its own title so the name isn't shown twice.
    public let titledPosterURL: String?

    public init(textlessPosterURL: String? = nil, backdropURL: String? = nil, titledPosterURL: String? = nil)
    {
        self.textlessPosterURL = textlessPosterURL
        self.backdropURL = backdropURL
        self.titledPosterURL = textlessPosterURL == nil ? titledPosterURL : nil
    }

    /// The portrait poster a page shows, textless if there is one.
    public var posterURL: String? { textlessPosterURL ?? titledPosterURL }
    /// Whether the poster shown carries the title, so the page's own title is left out.
    public var posterShowsTitle: Bool { textlessPosterURL == nil && titledPosterURL != nil }

    public var urls: [String] { [textlessPosterURL, titledPosterURL, backdropURL].compactMap { $0 } }

    public func mappingURLs(_ transform: (String) -> String?) -> Self {
        Self(
            textlessPosterURL: textlessPosterURL.flatMap(transform),
            backdropURL: backdropURL.flatMap(transform),
            titledPosterURL: titledPosterURL.flatMap(transform))
    }
}

/// Facts for a title page's Information section. Codes are left for the app to name in the
/// reader's language.
public struct TitleInformation: Codable, Hashable, Sendable {
    /// First release or first air date, "yyyy-MM-dd".
    public var released: String?
    /// The US age rating, such as "PG-13" or "TV-MA".
    public var certification: String?
    public var studios: [String]
    public var networks: [String]
    /// ISO 639-1 code of the original language.
    public var originalLanguage: String?
    /// ISO 3166-1 codes of the countries of origin.
    public var countries: [String]
    /// TMDB's production status, such as "Returning Series" or "Ended".
    public var status: String?
    public var seasonCount: Int?
    public var episodeCount: Int?
    /// TMDB's keywords for the title, such as "spy" or "based on novel or book".
    public var keywords: [String]
    /// The day an announced season after the first starts, "yyyy-MM-dd".
    public var nextSeasonPremiere: String?

    public init(
        released: String? = nil, certification: String? = nil, studios: [String] = [],
        networks: [String] = [],
        originalLanguage: String? = nil, countries: [String] = [], status: String? = nil,
        seasonCount: Int? = nil, episodeCount: Int? = nil, keywords: [String] = [],
        nextSeasonPremiere: String? = nil
    ) {
        self.released = released
        self.certification = certification
        self.studios = studios
        self.networks = networks
        self.originalLanguage = originalLanguage
        self.countries = countries
        self.status = status
        self.seasonCount = seasonCount
        self.episodeCount = episodeCount
        self.keywords = keywords
        self.nextSeasonPremiere = nextSeasonPremiere
    }

    private enum CodingKeys: String, CodingKey {
        case released, certification, studios, networks, originalLanguage, countries, status, seasonCount
        case episodeCount, keywords, nextSeasonPremiere
    }

    // Entries saved before keywords existed still decode.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        released = try values.decodeIfPresent(String.self, forKey: .released)
        certification = try values.decodeIfPresent(String.self, forKey: .certification)
        studios = try values.decodeIfPresent([String].self, forKey: .studios) ?? []
        networks = try values.decodeIfPresent([String].self, forKey: .networks) ?? []
        originalLanguage = try values.decodeIfPresent(String.self, forKey: .originalLanguage)
        countries = try values.decodeIfPresent([String].self, forKey: .countries) ?? []
        status = try values.decodeIfPresent(String.self, forKey: .status)
        seasonCount = try values.decodeIfPresent(Int.self, forKey: .seasonCount)
        episodeCount = try values.decodeIfPresent(Int.self, forKey: .episodeCount)
        keywords = try values.decodeIfPresent([String].self, forKey: .keywords) ?? []
        nextSeasonPremiere = try values.decodeIfPresent(String.self, forKey: .nextSeasonPremiere)
    }
}

public struct MetadataReference: Codable, Hashable, Sendable {
    public let provider: MetadataProvider
    public let id: Int
    public var key: String { provider.rawValue + ":" + String(id) }
}

/// Someone in a title's cast or crew, whichever service listed them.
public protocol MetadataPerson: Identifiable where ID == Int {
    var provider: MetadataProvider? { get }
    var linkedTMDBID: Int? { get }
}

extension MetadataPerson {
    public var reference: MetadataReference { MetadataReference(provider: provider ?? .tmdb, id: id) }
    public var tmdbID: Int? { provider == .tvdb ? linkedTMDBID : id }
    public var website: URL {
        URL(
            string: provider == .tvdb
                ? "https://thetvdb.com/people/\(id)"
                : "https://www.themoviedb.org/person/\(id)")!
    }
}

public struct CastMember: Codable, Hashable, MetadataPerson, Sendable {
    public let id: Int
    public let name: String
    public let character: String?
    public let portraitURL: String?

    public var provider: MetadataProvider? = nil
    public var linkedTMDBID: Int? = nil
}

public struct CrewMember: Codable, Hashable, MetadataPerson, Sendable {
    public let id: Int
    public let name: String
    public let jobs: [String]
    public let portraitURL: String?

    public var provider: MetadataProvider? = nil
    public var linkedTMDBID: Int? = nil
}

public struct MetadataEnrichment: Codable, Hashable, Sendable {
    public let id: Int
    public let mediaType: String
    public let overview: String?
    public let tagline: String?
    public let posterURL: String?
    public let textlessPosterURL: String?
    public let backdropURL: String?
    public let titleLogoURL: String?
    public let releaseYear: String?
    public let runtimeMinutes: Int?
    public let genres: [String]
    public let cast: [CastMember]
    public let directors: [String]
    public let directorPeople: [CastMember]
    public let crew: [CrewMember]?
    public let creators: [String]
    public let rating: Double?
    public let voteCount: Int?
    public let imdbID: String?
    public let seasons: [Int]

    public var provider: MetadataProvider? = nil
    public var linkedTMDBID: Int? = nil
    /// A backdrop with no title printed on it, for artwork a title logo is laid over.
    /// Optional so entries cached before it existed still decode.
    public var textlessBackdropURL: String? = nil
    /// The next best posters said to have no title, for when the first turns out to carry one after all.
    /// Optional for the same reason.
    public var otherTextlessPosterURLs: [String]? = nil
    /// Release, rating, studio and origin facts. Optional for the same reason.
    public var information: TitleInformation? = nil
    /// Posters to read for text before settling for one with the title printed on it, best first.
    public var textlessPosterCandidates: [String] {
        var seen = Set<String>()
        return Array(
            ([textlessPosterURL].compactMap { $0 } + (otherTextlessPosterURLs ?? []))
                .filter { seen.insert($0).inserted }.prefix(Self.textlessPosterLimit))
    }
    static let textlessPosterLimit = 3
    public var reference: MetadataReference { MetadataReference(provider: provider ?? .tmdb, id: id) }
    public var tmdbID: Int? { provider == .tvdb ? linkedTMDBID : id }
    public var tvdbID: Int? { provider == .tvdb ? id : nil }

    public func applying(to item: MediaItem) -> MediaItem {
        var enriched = item
        if let imdbID { enriched.imdbID = imdbID }
        if let tmdbID { enriched.tmdbID = tmdbID }
        if let tvdbID { enriched.tvdbID = tvdbID }
        if provider != .tvdb { enriched.tmdbRating = rating }
        if let overview, !overview.isEmpty { enriched.description = overview }
        if let posterURL { enriched.poster = posterURL }
        if let backdropURL { enriched.background = backdropURL }
        if let releaseYear, item.type == "movie" || item.releaseInfo?.isEmpty != false {
            enriched.releaseInfo = releaseYear
        }
        if !genres.isEmpty { enriched.genres = genres }
        // Preserve the add-on's ID, type, episode list, default video ID and IMDb rating.
        return enriched
    }
}

extension MetadataEnrichment {
    public func fillingMissing(from fallback: MetadataEnrichment?) -> MetadataEnrichment {
        guard let fallback else { return self }
        return MetadataEnrichment(
            id: id, mediaType: mediaType, overview: overview ?? fallback.overview,
            tagline: tagline ?? fallback.tagline, posterURL: posterURL ?? fallback.posterURL,
            textlessPosterURL: textlessPosterURL ?? fallback.textlessPosterURL,
            backdropURL: backdropURL ?? fallback.backdropURL,
            // TheTVDB pads its logos with blank space, which draws them small.
            titleLogoURL: provider == .tvdb
                ? fallback.titleLogoURL ?? titleLogoURL : titleLogoURL ?? fallback.titleLogoURL,
            releaseYear: releaseYear ?? fallback.releaseYear,
            runtimeMinutes: runtimeMinutes ?? fallback.runtimeMinutes,
            genres: genres.isEmpty ? fallback.genres : genres, cast: cast.isEmpty ? fallback.cast : cast,
            directors: directors.isEmpty ? fallback.directors : directors,
            directorPeople: directorPeople.isEmpty ? fallback.directorPeople : directorPeople,
            crew: crew?.isEmpty == false ? crew : fallback.crew,
            creators: creators.isEmpty ? fallback.creators : creators, rating: rating, voteCount: voteCount,
            imdbID: imdbID ?? fallback.imdbID, seasons: seasons.isEmpty ? fallback.seasons : seasons,
            provider: provider, linkedTMDBID: tmdbID ?? fallback.tmdbID,
            textlessBackdropURL: textlessBackdropURL ?? fallback.textlessBackdropURL,
            otherTextlessPosterURLs: textlessPosterCandidates + fallback.textlessPosterCandidates,
            information: information ?? fallback.information)
    }
}

public enum MetadataResolver {
    private struct EpisodePosition: Hashable {
        let season: Int
        let number: Int
    }

    public static func episodes(_ primary: [Episode], fillingFrom fallback: [Episode]) -> [Episode] {
        var backups: [EpisodePosition: Episode] = [:]
        for item in fallback {
            guard let season = item.season, let number = item.episode else { continue }
            let key = EpisodePosition(season: season, number: number)
            if backups[key] == nil { backups[key] = item }
        }
        return primary.map { item in
            guard let season = item.season, let number = item.episode,
                let backup = backups[EpisodePosition(season: season, number: number)]
            else { return item }
            return Episode(
                id: item.id, title: item.title ?? backup.title, name: item.name ?? backup.name,
                season: season, episode: number, overview: item.overview ?? backup.overview,
                thumbnail: item.thumbnail ?? backup.thumbnail, released: item.released ?? backup.released,
                streams: item.streams, runtimeMinutes: item.runtimeMinutes ?? backup.runtimeMinutes)
        }
    }

    public static func enrichment(
        isolation: isolated (any Actor)? = #isolation,
        primary: () async throws -> MetadataEnrichment?,
        fallback: () async throws -> MetadataEnrichment?
    ) async throws -> MetadataEnrichment? {
        let result: MetadataEnrichment?
        do { result = try await primary() } catch is CancellationError { throw CancellationError() } catch {
            if let value = try await fallback() { return value }
            throw error
        }
        try Task.checkCancellation()
        // A supplementary provider failure must not discard working TVDB details.
        do {
            let backup = try await fallback()
            return result?.fillingMissing(from: backup) ?? backup
        } catch is CancellationError { throw CancellationError() } catch {
            if let result { return result }
            throw error
        }
    }
}
