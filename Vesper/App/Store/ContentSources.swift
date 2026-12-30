import Foundation
import VesperCore

extension AppStore {
    func filmographyCacheID(_ id: Int) -> String? {
        tmdbCredential.map { MetadataCacheKey.id(MetadataCacheKey.personFilmography(id, credential: $0)) }
    }

    func addonSource(_ feed: CatalogFeed, extras selections: [String: String]? = nil) -> ContentSource {
        let client = client
        let extras = feed.catalog.effectiveExtras(selections ?? catalogDefaults(feed))
        let initialCacheID = (try? MetadataCacheKey.addonCatalog(feed.addon, feed.catalog, extras: extras))
            .map(MetadataCacheKey.id)
        return ContentSource(initialCursor: 0, initialCacheID: initialCacheID) { cursor in
            var values = extras
            if cursor > 0 { values["skip"] = String(cursor) }
            let key = try MetadataCacheKey.addonCatalog(feed.addon, feed.catalog, extras: values)
            let next = try await client.catalog(feed.addon, feed.catalog, extras: values)
            let items = await self.identifiedItems(next, resolveUnknown: false)
            return ContentPage(
                items: items,
                nextCursor: feed.catalog.supports("skip") && !next.isEmpty ? cursor + next.count : nil,
                cacheID: MetadataCacheKey.id(key))
        }
    }

    func tmdbSource(_ catalog: TMDBCatalog) -> ContentSource {
        let credential = tmdbCredential, revision = tmdbRevision
        let initialCacheID = credential.flatMap {
            try? MetadataCacheKey.catalog(catalog, page: 1, credential: $0)
        }
        .map(MetadataCacheKey.id)
        return ContentSource(initialCacheID: initialCacheID) { cursor in
            guard let credential, self.tmdbRevision == revision else { throw CancellationError() }
            let result = try await self.tmdbCatalog(catalog, page: cursor)
            let key = try MetadataCacheKey.catalog(catalog, page: cursor, credential: credential)
            return ContentPage(
                items: result.items, nextCursor: result.hasMore ? cursor + 1 : nil,
                cacheID: MetadataCacheKey.id(key))
        }
    }

    func relatedSource(_ details: MetadataEnrichment) -> ContentSource {
        let credential = tmdbCredential, revision = tmdbRevision
        let initialCacheID = credential.flatMap {
            try? MetadataCacheKey.recommendations(
                id: details.tmdbID ?? 0, type: details.mediaType, page: 1, credential: $0)
        }.map(MetadataCacheKey.id)
        return ContentSource(initialCacheID: initialCacheID) { cursor in
            guard let credential, self.tmdbRevision == revision else { throw CancellationError() }
            let result = try await self.recommendations(for: details, page: cursor)
            let key = try MetadataCacheKey.recommendations(
                id: details.tmdbID ?? 0, type: details.mediaType, page: cursor, credential: credential)
            return ContentPage(
                items: result.items, nextCursor: result.hasMore ? cursor + 1 : nil,
                cacheID: MetadataCacheKey.id(key))
        }
    }

    func detailsCacheID(_ item: MediaItem) -> String? {
        if item.type == "series", let credentials = tvdbCredentials {
            return MetadataCacheKey.id(TVDBClient.detailsKey(item, credentials: credentials))
        }
        return tmdbCredential.map { MetadataCacheKey.id(MetadataCacheKey.details(item, credential: $0)) }
    }

    /// Every answer a title's details can be made from: TheTVDB's come first for a series, and TMDB fills
    /// in what they lack.
    func detailsCacheIDs(_ item: MediaItem) -> [String?] {
        [
            detailsCacheID(item),
            tmdbCredential.map { MetadataCacheKey.id(MetadataCacheKey.details(item, credential: $0)) },
        ]
    }

    func episodesCacheID(_ item: MediaItem, details: MetadataEnrichment?, season: Int?) -> String? {
        guard let details, let season else { return nil }
        return episodesCacheIDs(item, details: details, season: season).lazy.compactMap { $0 }.first
    }

    /// The same for a season's episodes, TheTVDB's first.
    func episodesCacheIDs(_ item: MediaItem, details: MetadataEnrichment, season: Int) -> [String?] {
        var tvdb: String?
        var tmdb: String?
        if let id = details.tvdbID, let credentials = tvdbCredentials {
            tvdb = MetadataCacheKey.id(
                TVDBClient.episodesKey(id: id, season: season, credentials: credentials))
        }
        if let id = details.tmdbID, let credential = tmdbCredential {
            tmdb = MetadataCacheKey.id(
                MetadataCacheKey.episodes(item, id: id, season: season, credential: credential))
        }
        return [tvdb, tmdb]
    }
}
