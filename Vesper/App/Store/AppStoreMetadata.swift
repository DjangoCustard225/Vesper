import Foundation
import VesperCore

/// Titles, episodes and people from TMDB and TheTVDB, and from add-ons for everything else.
extension AppStore {
    func tmdbPersonID(_ id: Int) async throws -> Int? {
        guard tmdbCredential != nil, tvdbCredentials != nil else { return nil }
        return try await withTVDB { try await $0.tmdbPersonID(id, credentials: $1) }
    }
    /// IntroDB timings for what's about to play: intro, recap and credits for an episode, credits
    /// and any scene after them for a movie.
    func playbackSegments(for media: MediaItem, video: VideoSelection, knownEpisodes: [Episode]) async throws
        -> PlaybackSegments?
    {
        guard showSkipIntro, !isClearingCache, media.type == "series" || media.type == "movie" else {
            return nil
        }
        var position: (season: Int, episode: Int)?
        if media.type == "series" {
            guard
                let current = UpNext.currentEpisode(
                    media: media, videoID: video.id, episode: video.episode,
                    knownEpisodes: knownEpisodes + (media.videos ?? [])),
                let season = current.season, let number = current.episode
            else { return nil }
            position = (season, number)
        }
        let revision = metadataConfigurationRevision
        var identified = media
        if MediaIdentity.validIMDb(media.imdbID) == nil, MediaIdentity.validIMDb(media.id) == nil,
            hasMetadata(for: media), let details = try await enrichedMetadata(for: media)
        {
            identified = details.applying(to: media)
        }
        guard let imdb = MediaIdentity.validIMDb(identified.imdbID) ?? MediaIdentity.validIMDb(identified.id),
            let lookup = position.map({ IntroEpisode(imdbID: imdb, season: $0.season, episode: $0.episode) })
                ?? IntroEpisode(movieIMDbID: imdb)
        else { return nil }
        try Task.checkCancellation()
        guard showSkipIntro, !isClearingCache, revision == metadataConfigurationRevision else {
            throw CancellationError()
        }
        let segments = try await introClient.segments(for: lookup)
        try Task.checkCancellation()
        guard showSkipIntro, !isClearingCache, revision == metadataConfigurationRevision else {
            throw CancellationError()
        }
        return segments
    }

    func identifiedItems(_ items: [MediaItem], resolveUnknown: Bool = true) async -> [MediaItem] {
        guard let credential = tmdbCredential else { return MediaIdentity.unique(items) }
        let revision = tmdbRevision, api = tmdbClient
        var result = items
        await ConcurrentWork.run(
            items, limit: 3,
            operation: { item in
                (try? await api.identified(item, credential: credential, resolveUnknown: resolveUnknown))
                    ?? item
            }
        ) { index, item in
            guard revision == self.tmdbRevision else { return }
            result[index] = item
        }
        guard !Task.isCancelled, revision == tmdbRevision else { return items }
        return MediaIdentity.unique(result)
    }

    func enrichedMetadata(for item: MediaItem) async throws -> MetadataEnrichment? {
        let memoryKey = titlePageKey(item)
        if let details = enrichmentMemory.value(for: memoryKey) { return details }
        let revision = metadataConfigurationRevision
        titlePageSources.note(item.key, madeFrom: detailsCacheIDs(item))
        let loadTMDB: () async throws -> MetadataEnrichment? = {
            guard self.tmdbCredential != nil else { return nil }
            return try await self.withTMDB { try await $0.enrichment(for: item, credential: $1) }
        }
        let result: MetadataEnrichment?
        if item.type == "series", tvdbCredentials != nil {
            result = try await MetadataResolver.enrichment(
                primary: {
                    var identified = item
                    if MediaIdentity.tvdbID(item) == nil,
                        MediaIdentity.validIMDb(item.imdbID) == nil,
                        MediaIdentity.validIMDb(item.id) == nil,
                        let mapping = try await loadTMDB()
                    {
                        identified = mapping.applying(to: item)
                    }
                    return try await self.withTVDB {
                        try await $0.enrichment(for: identified, credentials: $1)
                    }
                }, fallback: loadTMDB)
        } else {
            result = try await loadTMDB()
        }
        try Task.checkCancellation()
        guard revision == metadataConfigurationRevision else { throw CancellationError() }
        if let result { enrichmentMemory.insert(result, for: memoryKey) }
        return result
    }

    func tmdbCatalog(_ catalog: TMDBCatalog, page: Int = 1) async throws -> TMDBPage {
        try await withTMDB { try await $0.catalog(catalog, page: page, credential: $1) }
    }

    func tmdbSearch(_ term: String, page: Int = 1) async throws -> TMDBPage {
        try await withTMDB { try await $0.search(term, page: page, credential: $1) }
    }

    func tmdbTrending() async throws -> TMDBPage {
        try await withTMDB { try await $0.trending(credential: $1) }
    }

    /// The first page of the titles a filter lets through.
    func titles(matching filter: TMDBFilter) async throws -> [MediaItem] {
        try await withTMDB { try await $0.titles(matching: filter, credential: $1) }.items
    }

    func source(matching filter: TMDBFilter) -> ContentSource {
        let revision = tmdbRevision
        return ContentSource { cursor in
            guard self.tmdbRevision == revision else { throw CancellationError() }
            let page = try await self.withTMDB {
                try await $0.titles(matching: filter, page: cursor, credential: $1)
            }
            return ContentPage(items: page.items, nextCursor: page.hasMore ? cursor + 1 : nil)
        }
    }

    func filmography(personID: Int) async throws -> PersonFilmography {
        try await withTMDB { try await $0.filmography(personID: personID, credential: $1) }
    }

    /// TMDB's profile, completed from TheTVDB when a key is set and TMDB leaves gaps.
    func personProfile(personID: Int) async throws -> PersonProfile {
        let profile = try await withTMDB { try await $0.personProfile(personID: personID, credential: $1) }
        let incomplete = profile.biography == nil || profile.birthday == nil || profile.placeOfBirth == nil
        guard incomplete, tvdbCredentials != nil, let tvdbID = profile.tvdbID,
            let details = try? await withTVDB({ try await $0.personDetails(tvdbID, credentials: $1) })
        else { return profile }
        return profile.filling(from: details)
    }

    func episodes(for media: MediaItem, details: MetadataEnrichment, season: Int) async throws -> [Episode] {
        let memoryKey = [
            titlePageKey(media), String(season), details.tvdbID.map(String.init) ?? "",
            details.tmdbID.map(String.init) ?? "",
        ].joined(separator: "|")
        if let episodes = episodeMemory.value(for: memoryKey) { return episodes }
        titlePageSources.note(
            media.key, madeFrom: episodesCacheIDs(media, details: details, season: season))
        let episodes = try await loadEpisodes(for: media, details: details, season: season)
        if !episodes.isEmpty { episodeMemory.insert(episodes, for: memoryKey) }
        return episodes
    }

    private func loadEpisodes(for media: MediaItem, details: MetadataEnrichment, season: Int) async throws
        -> [Episode]
    {
        let revision = metadataConfigurationRevision
        if let id = details.tvdbID, tvdbCredentials != nil {
            do {
                let result = try await withTVDB {
                    try await $0.episodes(for: media, id: id, season: season, credentials: $1)
                }
                if !result.isEmpty {
                    if let tmdbID = details.tmdbID, tmdbCredential != nil,
                        result.contains(where: {
                            $0.thumbnail == nil || $0.overview == nil || $0.title == nil
                        }),
                        let backup = try? await withTMDB({
                            try await $0.episodes(for: media, tmdbID: tmdbID, season: season, credential: $1)
                        })
                    {
                        try Task.checkCancellation()
                        guard revision == metadataConfigurationRevision else { throw CancellationError() }
                        return MetadataResolver.episodes(result, fillingFrom: backup)
                    }
                    try Task.checkCancellation()
                    guard revision == metadataConfigurationRevision else { throw CancellationError() }
                    return result
                }
            } catch is CancellationError { throw CancellationError() } catch {
                if details.tmdbID == nil || tmdbCredential == nil { throw error }
            }
        }
        if let id = details.tmdbID, tmdbCredential != nil {
            let result = try await withTMDB {
                try await $0.episodes(for: media, tmdbID: id, season: season, credential: $1)
            }
            guard revision == metadataConfigurationRevision else { throw CancellationError() }
            return result
        }
        return (media.videos ?? []).filter { $0.season == season }
    }

    func recommendations(for details: MetadataEnrichment, page: Int = 1) async throws -> TMDBPage {
        guard let id = details.tmdbID else { throw TMDBError.invalidResponse }
        return try await withTMDB { api, credential in
            try await api.recommendations(
                tmdbID: id, mediaType: details.mediaType, page: page, credential: credential)
        }
    }

    func metadata(for item: MediaItem) async -> (MediaItem, String?) {
        // Known metadata identities load through the configured providers; custom IDs retain add-on details.
        if item.id.hasPrefix("tmdb:") || item.id.hasPrefix("tvdb:")
            || item.id.range(of: "^tt[0-9]+$", options: .regularExpression) != nil
        {
            return (item, nil)
        }
        var failed = false
        for addon in enabledAddons where addon.manifest.supports("meta", type: item.type, id: item.id) {
            let key = addon.id + "|" + item.type + "|" + item.id
            if let full = addonDetails.value(for: key) { return (full, nil) }
            do {
                if let full = try await client.meta(addon, item: item) {
                    addonDetails.insert(full, for: key)
                    return (full, nil)
                }
            } catch is CancellationError { return (item, nil) } catch { failed = true }
        }
        return (item, failed ? "Some details couldn’t be loaded. Try again." : nil)
    }
}
