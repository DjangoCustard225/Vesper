import SwiftUI
import VesperCore

/// Artwork and content for title pages, readied ahead so they open whole.
extension AppStore {
    /// The header artwork for a title page, already downloaded, so the page shows it at once and
    /// never swaps one picture for another.
    func detailArtwork(
        for item: MediaItem, priority: ArtworkPriority = .visible
    ) async throws -> DetailArtwork {
        guard downloads.networkAvailable else { return downloads.offlineDetailArtwork(for: item) }
        guard hasMetadata(for: item), !isClearingCache else { return DetailArtwork() }
        let memoryKey = titlePageKey(item)
        if let artwork = artworkMemory.value(for: memoryKey) { return artwork }
        let revision = metadataConfigurationRevision
        let details = try await enrichedMetadata(for: item)
        try Task.checkCancellation()
        guard revision == metadataConfigurationRevision, !isClearingCache else { throw CancellationError() }
        // TMDB's untagged posters often carry a title, so the poster is read for text first, from a
        // smaller copy.
        var portrait: String?
        if let candidate = details?.textlessPosterURL {
            do {
                let copy = Self.tmdbCopy(of: candidate, width: 780)
                if try await detailPosters.isTextless(copy) { portrait = candidate }
            } catch is CancellationError { throw CancellationError() } catch {}
        }
        try Task.checkCancellation()
        guard revision == metadataConfigurationRevision, !isClearingCache else { throw CancellationError() }
        // With no textless poster, the regular one is shown, title and all, and the page leaves out
        // its own title. A wide backdrop cropped to a tall header shows too little of the scene.
        let artwork = DetailArtwork(
            // Wider than any phone's screen, at under half the download of the original.
            textlessPosterURL: portrait.map { Self.tmdbCopy(of: $0, width: 1280) },
            backdropURL: details?.backdropURL,
            titledPosterURL: details?.posterURL.map { Self.tmdbCopy(of: $0, width: 780) })
        downloads.rememberDetailArtwork(artwork, for: item)
        artworkMemory.insert(artwork, for: memoryKey)
        if let header = DownloadFiles.artworkURL(artwork.posterURL ?? artwork.backdropURL) {
            _ = try? await ArtworkDataClient.shared.data(for: header, priority: priority)
            try Task.checkCancellation()
        }
        return artwork
    }

    /// Readies the title pages someone is likely to open next, as a media server does when it
    /// scans a library, so opening one shows its artwork straight away. Titles already readied
    /// this session are skipped, and only a few are done at a time.
    func prepareTitlePages(_ items: [MediaItem]) async {
        var readied: [DetailLoadingController] = []
        for item in items.prefix(6) {
            guard !Task.isCancelled else { return }
            guard let id = detailsCacheID(item) else { continue }
            let key = id + metadataConfigurationRevision
            // A page that opened takes its readied model, so the title is readied again next time.
            guard !preparedTitlePages.contains(key) || !PreparedTitleModels.has(item.key) else { continue }
            guard let artwork = try? await detailArtwork(for: item, priority: .prefetch) else { continue }
            await HeaderArtworkDecode.prepare(artwork)
            guard let model = await prepareTitleContent(item) else { continue }
            preparedTitlePages.insert(key)
            readied.append(model)
        }
        // Every page on screen can open whole before any of their rows' pictures are fetched.
        for model in readied {
            guard !Task.isCancelled else { return }
            await prepareTitleRows(model)
        }
    }

    /// Runs the title page's own loading once, so when it opens its details, episodes and logo are
    /// already in the caches it reads and it can show at once.
    private func prepareTitleContent(_ item: MediaItem) async -> DetailLoadingController? {
        let model = DetailLoadingController(item: item)
        let context = titlePageLoadingContext
        if hasMetadata(for: item) {
            await model.load(
                context: context, metadata: { await self.metadata(for: $0) },
                enrich: { try await self.enrichedMetadata(for: $0) })
        } else {
            await model.load(context: context, metadata: { await self.metadata(for: $0) })
        }
        guard !Task.isCancelled, model.error == nil else { return nil }
        if model.media.type == "series" {
            // Trakt answers per title and remembers it for five minutes, so the page skips the wait.
            if activeTrackingService == .trakt {
                await trakt.refreshWatchedEpisodes(for: model.media, history: history)
            }
            guard !Task.isCancelled else { return nil }
            await model.selectInitialEpisode(history: watchProgress) { media, details, season in
                if let details {
                    return try await self.episodes(for: media, details: details, season: season)
                }
                return (media.videos ?? []).filter { $0.season == season }
            }
        }
        if let logo = DownloadFiles.artworkURL(model.enrichment?.titleLogoURL) {
            _ = try? await ArtworkPipeline.shared.image(for: logo, priority: .prefetch)
        }
        guard !Task.isCancelled else { return nil }
        PreparedTitleModels.keep(model, for: item.key)
        return model
    }

    /// Decodes the pictures a title page's first screen of rows shows: the cards from the episode the
    /// page opens on, and the first Related posters.
    private func prepareTitleRows(_ model: DetailLoadingController) async {
        let episodes = model.episodes
        let start =
            model.initialEpisode.flatMap { episode in episodes.firstIndex { $0.id == episode.id } } ?? 0
        let media = model.media
        let episodeURLs = episodes.dropFirst(start).prefix(3).compactMap {
            DownloadFiles.artworkURL($0.thumbnail ?? media.background ?? media.poster)
        }
        var posterURLs: [URL] = []
        if let details = model.enrichment, details.tmdbID != nil {
            let key = relatedKey(details)
            var related = relatedMemory.value(for: key)
            if related == nil, let page = try? await recommendations(for: details) {
                related = MediaIdentity.unique(page.items)
                if let related, !related.isEmpty { relatedMemory.insert(related, for: key) }
            }
            posterURLs = (related ?? []).prefix(6).compactMap { DownloadFiles.artworkURL($0.poster) }
        }
        let posterSize = ShelfPosterDecode.last
        await withTaskGroup(of: Void.self) { group in
            for url in Set(episodeURLs) {
                group.addTask { _ = try? await ArtworkPipeline.shared.image(for: url, priority: .prefetch) }
            }
            for url in posterURLs {
                group.addTask {
                    _ = try? await ArtworkPipeline.shared.image(
                        for: url, size: posterSize, priority: .prefetch)
                }
            }
        }
    }

    private func relatedKey(_ details: MetadataEnrichment) -> String {
        "\(details.mediaType):\(details.tmdbID ?? 0):\(tmdbRevision)"
    }

    /// Fetches a title page's Related titles as soon as its details arrive. Its row is built only as
    /// it scrolls into view, which on a tall page started the request only once someone got there.
    func prepareRelated(_ details: MetadataEnrichment) async {
        guard details.tmdbID != nil, tmdbCredential != nil else { return }
        let key = relatedKey(details)
        guard relatedMemory.value(for: key) == nil, let page = try? await recommendations(for: details),
            !Task.isCancelled
        else { return }
        let related = MediaIdentity.unique(page.items)
        if !related.isEmpty { relatedMemory.insert(related, for: key) }
    }

    /// Related titles readied for a title page, if still in memory.
    func rememberedRelated(_ details: MetadataEnrichment) -> [MediaItem]? {
        relatedMemory.value(for: relatedKey(details))
    }

    /// What a title page's details were loaded under. A readied model loaded under another is not used.
    var titlePageLoadingContext: String { metadataConfigurationRevision + addonRevision.uuidString }

    /// The header artwork already worked out for a title, if it's still in memory.
    func rememberedDetailArtwork(for item: MediaItem) -> DetailArtwork? {
        guard downloads.networkAvailable, hasMetadata(for: item), !isClearingCache else { return nil }
        return artworkMemory.value(for: titlePageKey(item))
    }

    /// A TMDB image at the given width. The text check reads posters at 640×960 and the header is
    /// about as wide, so a 780-wide copy does as well as the original at a tenth of the download.
    static func tmdbCopy(of raw: String, width: Int) -> String {
        guard var components = URLComponents(string: raw), components.host == "image.tmdb.org",
            let size = components.path.split(separator: "/").dropFirst(2).first,
            size.hasPrefix("w") || size == "original"
        else { return raw }
        components.path = components.path.replacingOccurrences(of: "/t/p/\(size)/", with: "/t/p/w\(width)/")
        return components.string ?? raw
    }

    /// Identifies a title's page under the current metadata settings.
    func titlePageKey(_ item: MediaItem) -> String {
        item.key + "|" + metadataConfigurationRevision
    }

    /// A poster of a title with nothing written on it, if TMDB has one. Its labels can't be relied on, so
    /// the poster is read for text.
    func textlessPoster(for item: MediaItem) async -> String? {
        guard let poster = try? await enrichedMetadata(for: item)?.textlessPosterURL else { return nil }
        let copy = Self.tmdbCopy(of: poster, width: 780)
        return (try? await detailPosters.isTextless(copy)) == true ? copy : nil
    }
}
