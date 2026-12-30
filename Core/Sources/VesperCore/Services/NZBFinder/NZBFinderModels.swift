import Foundation

public enum NZBFinderError: Error, LocalizedError, Equatable, Sendable {
    case missingKey, unauthorized, privileges, rateLimited, unavailable, invalidResponse, missingEpisode,
        unsupported, missingRelease
    public var errorDescription: String? {
        switch self {
        case .missingKey: "Add your NZBFinder API key in Settings → Usenet → NZBFinder."
        case .unauthorized: "NZBFinder rejected the API key. Check your account and key."
        case .privileges: "Your NZBFinder account does not allow this API operation."
        case .rateLimited: "Your NZBFinder request or NZB limit has been reached. Try again later."
        case .unavailable: "NZBFinder is unavailable or blocked the request. Try again later."
        case .invalidResponse: "NZBFinder returned an invalid or incomplete response."
        case .missingEpisode: "Episode season and number are needed to search NZBFinder."
        case .unsupported: "NZBFinder does not support this search."
        case .missingRelease: "This NZBFinder release is no longer available. Choose another source."
        }
    }
}

public struct NZBSearchContext: Hashable, Sendable {
    public let title: String
    public let year: String?
    public let imdbID: String?
    public let tmdbID: Int?
    public let tvdbID: Int?
    public let season: Int?
    public let episode: Int?
    public let airDate: String?
    public var isEpisode: Bool { season != nil }
    public let seasonPack: Bool
    public init(
        media: MediaItem, episode: Episode? = nil, details: MetadataEnrichment? = nil,
        seasonPack: Bool = false
    ) throws {
        self.seasonPack = seasonPack && media.type == "series"
        let item = details?.applying(to: media) ?? media
        guard media.type == "movie" || media.type == "series" else { throw NZBFinderError.unsupported }
        if media.type == "series" {
            guard let s = episode?.season, let e = episode?.episode, s >= 0, e > 0 else {
                throw NZBFinderError.missingEpisode
            }
            season = s
            self.episode = e
        } else {
            season = nil
            self.episode = nil
        }
        guard !item.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, item.name.utf8.count <= 2048
        else { throw NZBFinderError.unsupported }
        title = item.name
        let value = String((item.releaseInfo ?? "").prefix(4))
        year = Int(value).map { (1800...2200).contains($0) } == true ? value : nil
        imdbID = MediaIdentity.validIMDb(item.imdbID) ?? MediaIdentity.validIMDb(item.id)
        tmdbID = item.tmdbID.flatMap { $0 > 0 ? $0 : nil }
        tvdbID = item.tvdbID.flatMap { $0 > 0 ? $0 : nil }
        airDate = episode?.released.map { String($0.prefix(10)) }
    }

    var key: String {
        [
            title, year ?? "", imdbID ?? "", String(tmdbID ?? 0), String(tvdbID ?? 0), String(season ?? -1),
            String(episode ?? -1), airDate ?? "", seasonPack ? "pack" : "episode",
        ].joined(separator: "|")
    }
    var seasonToken: String { String(format: "S%02d", season ?? 0) }
    var episodeToken: String { String(format: "S%02dE%02d", season ?? 0, episode ?? 0) }
}

public struct NZBRelease: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let size: Int64?
    public let posted: Date?
    public let isSeasonPack: Bool
    public let requiresPassword: Bool
    public init(
        id: String, title: String, size: Int64? = nil, posted: Date? = nil, isSeasonPack: Bool = false,
        requiresPassword: Bool = false
    ) {
        self.id = id
        self.title = title
        self.size = size
        self.posted = posted
        self.isSeasonPack = isSeasonPack
        self.requiresPassword = requiresPassword
    }

    public var streamOption: StreamOption {
        // This reference deliberately contains no API key. Only the indexer client authenticates retrieval.
        var url = URLComponents(string: "https://nzbfinder.ws/api")!
        url.queryItems = [URLQueryItem(name: "t", value: "get"), URLQueryItem(name: "id", value: id)]
        let source = StreamSource(
            name: "NZBFinder", title: title,
            description: [isSeasonPack ? "Season pack" : nil, requiresPassword ? "Encrypted" : nil].compactMap
            { $0 }.joined(separator: " · "), url: nil, externalUrl: nil, ytId: nil,
            infoHash: nil, fileIdx: nil, sources: nil, behaviorHints: nil, nzbUrl: url.url!.absoluteString,
            servers: nil, fileMustInclude: nil)
        return StreamOption(addonName: "NZBFinder", source: source, nzbRelease: self)
    }
}

public struct NZBSearchCursor: Hashable, Sendable {
    public let offset: Int
    public let titleSearch: Bool
    public init(offset: Int, titleSearch: Bool) {
        self.offset = offset
        self.titleSearch = titleSearch
    }
}

public struct NZBSearchPage: Sendable {
    public let releases: [NZBRelease]
    public let next: NZBSearchCursor?
    public init(releases: [NZBRelease], next: NZBSearchCursor? = nil) {
        self.releases = releases
        self.next = next
    }
}

/// Retrieval-only information. Archive keys are never attached to source URLs or saved search results.
public struct NZBDownload: Sendable {
    public let data: Data
    public let password: String?
    public init(data: Data, password: String? = nil) {
        self.data = data
        self.password = password
    }
}
