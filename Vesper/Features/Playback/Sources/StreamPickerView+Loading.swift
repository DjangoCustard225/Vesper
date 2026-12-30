import VesperCore

/// Asking for sources, and going straight to the one used last time.
extension StreamPickerView {
    func load() async {
        guard playbackRequest == nil else { return }
        await model.load(key: listKey) { update in
            await store.streamOptions(
                type: media.type, videoID: video.id, embedded: video.embedded, onUpdate: update)
        }
    }

    private var listKey: String { media.type + ":" + video.id + store.addonRevision.uuidString }

    func loadNZBFinder(refresh: Bool = false) async {
        guard nzbfinder.enabled else {
            indexer.clear()
            packs.clear()
            return
        }
        do {
            let context = try NZBSearchContext(media: media, episode: video.episode, details: details)
            let service = nzbfinder
            async let individual: Void = indexer.load { cursor in
                try await service.search(context, cursor: cursor, refresh: refresh)
            }
            if context.isEpisode, service.includeSeasonPacks {
                let pack = try NZBSearchContext(
                    media: media, episode: video.episode, details: details, seasonPack: true)
                await packs.load { cursor in
                    try await service.search(pack, cursor: cursor, refresh: refresh)
                }
            } else {
                packs.clear()
            }
            await individual
        } catch {
            indexer.clear(error: error.localizedDescription)
            packs.clear()
        }
    }

    /// Goes on from where it failed, or searches again.
    func retryNZBFinder() async {
        if indexer.error != nil, indexer.next != nil {
            await indexer.loadNext()
        } else if packs.error != nil, packs.next != nil {
            await packs.loadNext()
        } else {
            await loadNZBFinder(refresh: true)
        }
    }

    /// Fetches the next page once the last release of this one comes into view.
    func loadMore(after option: StreamOption) {
        guard let release = option.nzbRelease else { return }
        if release.id == indexer.releases.last?.id { Task { await indexer.loadNext() } }
        if release.id == packs.releases.last?.id { Task { await packs.loadNext() } }
    }

    // MARK: - Resuming from the last source

    var resumesSource: Bool { resuming != nil || resumed }

    var foundOptions: [StreamOption] {
        model.result.options + indexerReleases.map(\.streamOption)
    }

    /// Whether the list that would have the source is still on its way.
    var stillLooking: Bool {
        let asksIndexer =
            nzbfinder.enabled && indexer.error == nil
            && (!indexer.hasSearched || indexer.loading || packs.loading)
        return switch resuming {
        case .source(let source) where source.release != nil: asksIndexer
        case .release: model.searching || asksIndexer
        case .source, nil: model.searching
        }
    }

    /// Changes as sources arrive, only while one is being looked for.
    var resumeProgress: [String]? {
        resuming == nil ? nil : foundOptions.map(\.id) + [String(stillLooking)]
    }

    func lookForLastSource() {
        guard lookedFor != video.id else { return }
        defer { findingNext = false }
        lookedFor = video.id
        resumeNote = nil
        resumed = false
        wantedGroup = nil
        guard intent == .playback, video.embedded == nil else { return }
        // After an episode, its own sources are still listed until the next one's are asked for.
        model.expect(key: listKey)
        indexer.clear()
        packs.clear()
        if let source = store.rememberedSource(for: media, videoID: video.id) {
            if let release = source.nzbRelease, nzbfinder.enabled {
                // Its ID is all that's needed, so there is no list to wait for.
                resumed = true
                play(release.streamOption)
            } else {
                resuming = .source(source)
            }
        } else if let release = store.rememberedRelease(for: media) {
            wantedGroup = release.group
            let episode = video.episode
            if nzbfinder.enabled,
                let pack = release.indexerPack(season: episode?.season, episode: episode?.episode)
            {
                resumed = true
                play(pack.streamOption)
            } else {
                resuming = .release(release)
            }
        }
    }

    /// `waitingIsOver` takes the best of what has been found, though some add-ons haven't answered yet.
    func resumeIfFound(waitingIsOver: Bool = false) {
        guard let wanted = resuming else { return }
        let stillLooking = stillLooking && !waitingIsOver
        let found: StreamOption?
        let missing: String
        switch wanted {
        case .source(let source):
            found = source.match(in: foundOptions, anyAddon: !stillLooking)
            missing = "The source you used last isn’t available now."
        case .release(let release):
            found = release.match(
                in: foundOptions, season: video.episode?.season, episode: video.episode?.episode,
                onlySameAddon: stillLooking)
            missing =
                release.isPack
                ? "No \(release.title) season pack was found for this episode."
                : "No similar \(release.title) release was found for this episode."
        }
        if let found {
            resuming = nil
            resumed = true
            play(found)
        } else if !stillLooking {
            resuming = nil
            resumeNote = missing
        }
    }

    func stopResuming() {
        resuming = nil
        guard resumed else { return }
        resumed = false
        cancelUsenetPreparation()
    }
}
