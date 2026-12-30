import SwiftUI
import UIKit
import VesperCore

/// A title's score on IMDb, Letterboxd or Rotten Tomatoes, and its page there.
struct TitleRatingLink {
    let site: String
    let score: String
    let url: URL

    /// The sites with a score for this title. `ratings` holds MDBList's, when an API key is set.
    static func all(for media: MediaItem, details: MetadataEnrichment?, ratings: TitleRatings?) -> [Self] {
        guard media.type == "movie" || media.type == "series" else { return [] }
        var links: [Self] = []
        // Prefer MDBList's score; without it, IMDb's can still come from the add-on's metadata.
        let imdbScore =
            ratings?.imdb
            ?? media.imdbRating.flatMap { Double($0) }.flatMap { (0.1...10).contains($0) ? $0 : nil }
        if let imdbScore, let url = imdbURL(media, details: details) {
            links.append(Self(site: "IMDb", score: String(format: "%.1f / 10", imdbScore), url: url))
        }
        // Letterboxd lists films only, and resolves TMDB and IMDb IDs to the film's page.
        if media.type == "movie", let score = ratings?.letterboxd {
            let path =
                (details?.tmdbID ?? media.tmdbID).map { "tmdb/\($0)" }
                ?? imdbID(media, details: details).map { "imdb/\($0)" }
            if let path, let url = URL(string: "https://letterboxd.com/\(path)/") {
                links.append(Self(site: "Letterboxd", score: String(format: "%.1f / 5", score), url: url))
            }
        }
        // Rotten Tomatoes has no ID lookup, so search for the title instead.
        if let score = ratings?.rottenTomatoes, !media.name.isEmpty {
            var search = URLComponents(string: "https://www.rottentomatoes.com/search")
            search?.queryItems = [URLQueryItem(name: "search", value: media.name)]
            if let url = search?.url {
                links.append(Self(site: "Rotten Tomatoes", score: "\(score)%", url: url))
            }
        }
        return links
    }

    private static func imdbID(_ media: MediaItem, details: MetadataEnrichment?) -> String? {
        MediaIdentity.validIMDb(media.imdbID) ?? MediaIdentity.validIMDb(details?.imdbID)
            ?? MediaIdentity.validIMDb(media.id)
    }

    private static func imdbURL(_ media: MediaItem, details: MetadataEnrichment?) -> URL? {
        imdbID(media, details: details).flatMap { URL(string: "https://www.imdb.com/title/\($0)/") }
    }
}

/// Opens the site's app when it is installed and claims the link, otherwise the website.
@MainActor func openPreferringApp(_ url: URL) {
    UIApplication.shared.open(url, options: [.universalLinksOnly: true]) { opened in
        if !opened { UIApplication.shared.open(url) }
    }
}
