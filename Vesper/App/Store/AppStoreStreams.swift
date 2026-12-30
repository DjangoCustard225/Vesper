import Foundation
import VesperCore

/// Finding the sources a video can be played from.
extension AppStore {
    /// The source an unfinished video was last played from.
    func rememberedSource(for media: MediaItem, videoID: String) -> RememberedSource? {
        guard remembersSource, watchProgress.resumePosition(for: media, videoID: videoID) > 0 else {
            return nil
        }
        return rememberedSources.source(for: media, videoID: videoID)
    }

    /// The release a show was last watched from, for its next episode.
    func rememberedRelease(for media: MediaItem) -> RememberedRelease? {
        guard remembersReleaseGroup, media.type == "series" else { return nil }
        return rememberedReleases.release(for: media)
    }

    /// Notes what a video is playing from, or forgets it once the video is finished; a show's release is
    /// kept for the next episode. Kept up to date while the settings are off too, so turning one on works
    /// for what was started before.
    func noteSource(_ option: StreamOption, for media: MediaItem, videoID: String, finished: Bool) {
        let changed =
            finished
            ? rememberedSources.forget(media, videoID: videoID)
            : rememberedSources.remember(RememberedSource(option), for: media, videoID: videoID)
        if changed { AppPreferenceStorage.save(rememberedSources) }
        if media.type == "series", rememberedReleases.remember(RememberedRelease(option), for: media) {
            AppPreferenceStorage.save(rememberedReleases)
        }
    }

    func streamOptions(
        type: String, videoID: String, embedded: [StreamSource]?,
        onUpdate: (@MainActor @Sendable (StreamResults) -> Void)? = nil
    ) async -> StreamResults {
        if embedded == nil, let readied = readiedStreams,
            readied.key == streamsKey(type: type, videoID: videoID)
        {
            // Used once: loading the list again asks the add-ons again.
            readiedStreams = nil
            if let results = await readied.results(onUpdate: onUpdate) { return results }
        }
        return await StreamDiscovery(client: client).load(
            addons: enabledAddons, type: type, videoID: videoID,
            embedded: embedded, onUpdate: onUpdate)
    }

    /// Asks the add-ons for a video's sources while its title page is open, so the list is there, or
    /// well on its way, when Play is pressed.
    func prepareStreams(type: String, videoID: String) {
        let key = streamsKey(type: type, videoID: videoID)
        guard downloads.networkAvailable, readiedStreams?.isUsable(for: key) != true else { return }
        readiedStreams = ReadiedStreams(key: key) { [client, enabledAddons] update in
            await StreamDiscovery(client: client).load(
                addons: enabledAddons, type: type, videoID: videoID, onUpdate: update)
        }
    }

    private func streamsKey(type: String, videoID: String) -> String {
        type + ":" + videoID + ":" + addonRevision.uuidString
    }

    func freshSource(_ option: StreamOption, type: String, videoID: String) async throws -> StreamSource {
        try await StreamPolicy.freshSource(option.source, fetchedAt: option.fetchedAt) {
            if let provider = option.provider {
                guard enabledAddons.contains(where: { $0.id == provider.id }) else {
                    throw PlaybackError.sourceChanged
                }
                return try await client.streams(provider, type: type, videoID: videoID)
            }
            return await streamOptions(type: type, videoID: videoID, embedded: nil).options.map(\.source)
        }
    }

    /// The same source as its add-on lists it now, with a new link if the old one was replaced. Nil
    /// if the add-on can't be reached or no longer has it.
    func refetchedSource(_ option: StreamOption, type: String, videoID: String) async -> StreamSource? {
        guard let provider = option.provider, enabledAddons.contains(where: { $0.id == provider.id }),
            let sources = try? await client.streams(provider, type: type, videoID: videoID)
        else { return nil }
        return StreamPolicy.sameFile(as: option.source, in: sources)
    }

    /// A download's source with a link that works now, from where the download first came from.
    func freshSource(for record: DownloadRecord) async throws -> StreamSource {
        let candidates: [StreamSource]
        if let id = record.providerID {
            guard let provider = enabledAddons.first(where: { $0.id == id }) else {
                throw DownloadFailure.response
            }
            candidates = try await client.streams(
                provider, type: record.media.type, videoID: record.videoID)
        } else {
            candidates = await streamOptions(
                type: record.media.type, videoID: record.videoID, embedded: nil
            ).options.map(\.source)
            if candidates.isEmpty { return record.source }
        }
        guard let fresh = StreamPolicy.refreshedMatch(for: record.source, in: candidates) else {
            throw DownloadFailure.response
        }
        return fresh
    }
}
