import SwiftUI
import UsenetEngine
import VesperCore

/// Opening the source that was chosen, or downloading it, and what follows once the player closes.
extension StreamPickerView {
    // MARK: - Downloading

    func download(_ option: StreamOption) {
        guard !launching else { return }
        launching = true
        Task {
            defer { launching = false }
            do {
                try await store.downloads.enqueue(media: media, video: video, option: option)
                store.addToLibrary(media)
                confirmDownload()
                dismiss()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    /// Says that the download is on its way, or why it has to wait.
    private func confirmDownload() {
        let name = [media.name, video.title].compactMap { $0 }.reduce(into: [String]()) {
            if !$0.contains($1) { $0.append($1) }
        }.joined(separator: " · ")
        if store.downloads.record(for: media, video: video)?.phase == .completed {
            NoticePill.success(name, title: "Already Downloaded")
        } else if !store.downloads.canTransfer {
            NoticePill.success(name, title: "Will Download on Wi-Fi")
        } else {
            NoticePill.success(name, title: "Downloading")
        }
    }

    // MARK: - Playing

    func cancelUsenetPreparation() {
        launchRevision = UUID()
        launchTask?.cancel()
        launchTask = nil
        launching = false
        launchingUsenet = false
        resumed = false
        usenet.cancel()
    }

    func play(_ option: StreamOption, player: VideoPlayer? = nil) {
        guard !launching else { return }
        Haptics.play(.light)
        launching = true
        let revision = UUID()
        launchRevision = revision
        launchingUsenet = option.nzbRelease != nil || option.source.nzbUrl != nil
        launchTask = Task {
            defer {
                if launchRevision == revision {
                    launching = false
                    launchingUsenet = false
                }
            }
            do {
                if let release = option.nzbRelease {
                    playbackOption = option
                    await usenet.prepareNZB(
                        name: release.title, episodeTarget: episodeTarget,
                        fetch: { try await nzbfinder.nzb(release) }
                    ) { url, file in
                        makeUsenetPlaybackRequest(url, file: file, option: option)
                    }
                    return
                }
                let source = try await store.freshSource(option, type: media.type, videoID: video.id)
                try Task.checkCancellation()
                if case .usenet = try StreamResolver.resolve(source) {
                    playbackOption = option
                    await usenet.prepare(source: source, episodeTarget: episodeTarget) { url, file in
                        makeUsenetPlaybackRequest(url, file: file, option: option)
                    }
                } else {
                    open(source, option: option, player: player)
                }
            } catch is CancellationError {
                if launchRevision == revision { resumed = false }
            } catch {
                guard !Task.isCancelled, launchRevision == revision else { return }
                self.error = error.localizedDescription
                if error is PlaybackError { await load() }
            }
        }
        launchStatus.task = launchTask
    }

    private func open(_ source: StreamSource, option: StreamOption, player: VideoPlayer?) {
        do {
            switch try StreamResolver.resolve(source) {
            case .native(let url):
                openVideo(url, option: option, player: player)
            case .usenet:
                error = "Use the built-in player for Usenet sources."
            case .external(let url):
                resumed = false
                openURL(url) { accepted in
                    if !accepted { error = "Couldn’t open the external link." }
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    private func openVideo(_ url: URL, option: StreamOption, player: VideoPlayer?) {
        store.refreshPlayers()
        let player = player ?? store.preferredPlayer
        guard store.availablePlayers.contains(player) else {
            error = "Install Infuse, Outplayer, or VLC to play videos."
            return
        }
        guard !player.isInternal else {
            playbackOption = option
            var request = makePlaybackRequest(url, option: option)
            request.reopen = { [store, media, video] in
                guard
                    let fresh = await store.refetchedSource(option, type: media.type, videoID: video.id),
                    case .native(let link) = try? StreamResolver.resolve(fresh)
                else { return url }
                return link
            }
            playbackRequest = request
            return
        }
        resumed = false
        guard let link = playerLink(player, for: url) else { return }
        openURL(link) { accepted in
            if accepted {
                // The page is what's here to come back to from the other app.
                leave()
            } else {
                store.refreshPlayers()
                error = "Couldn’t open \(player.title). Install it or select another player."
            }
        }
    }

    private func playerLink(_ player: VideoPlayer, for url: URL) -> URL? {
        do {
            return try player.launchURL(for: url)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
    }

    // MARK: - What the player needs

    private func makeUsenetPlaybackRequest(_ url: URL, file: UsenetVideo, option: StreamOption)
        -> PlaybackRequest
    {
        guard media.type == "series" else { return makePlaybackRequest(url, option: option) }
        if let selected = video.matchingUsenetFile(file, episodes: episodes) {
            return makePlaybackRequest(url, option: option, selection: selected)
        }
        // Unknown filenames remain playable without guessing resume, subtitle or tracking IDs.
        return PlaybackRequest(url: url, title: media.name, subtitle: file.name)
    }

    private func makePlaybackRequest(_ url: URL, option: StreamOption, selection: VideoSelection? = nil)
        -> PlaybackRequest
    {
        let video = selection ?? self.video
        return PlaybackRequest(
            url: url, title: media.name, subtitle: video.title,
            artworkURL: (media.poster ?? video.episode?.thumbnail ?? media.background).flatMap {
                try? AddonURL.http($0)
            },
            isLive: media.behaviorHints?.isLive == true || media.type == "tv",
            subtitleMedia: media, subtitleVideoID: video.id,
            resumeSeconds: store.watchProgress.resumePosition(for: media, videoID: video.id),
            onProgress: { [store, media, video] update in
                store.recordPlayback(media: media, video: video, update: update)
                store.noteSource(option, for: media, videoID: video.id, finished: update.isComplete)
            },
            onScrobble: { [store, media, video] event in
                store.scrobble(event, media: media, videoID: video.id)
            },
            loadUpNext: { [store, media, video, episodes, details] in
                try await store.nextEpisode(
                    for: media, video: video, knownEpisodes: episodes, details: details)
            },
            onChooseSource: { pendingHandoff = .sources },
            onNextEpisode: { episode in pendingHandoff = .episode(episode) },
            loadTitle: { [store, media, video, episodes, details] in
                await store.playbackTitle(
                    for: media, video: video, knownEpisodes: episodes, details: details)
            },
            loadExtras: { [store, media, details] in await store.playbackExtras(for: media, details: details)
            },
            onShowPage: { pendingHandoff = .page($0) },
            loadSegments: { [store, media, video, episodes] in
                try await store.playbackSegments(for: media, video: video, knownEpisodes: episodes)
            }, introSkippingEnabled: { [store] in store.showSkipIntro },
            canSearchSubtitles: store.subdlConfigured)
    }

    // MARK: - After the player

    func finishPlayback() {
        let option = playbackOption
        let handoff = pendingHandoff
        playbackOption = nil
        pendingHandoff = nil
        switch handoff {
        case .episode(let episode):
            resumed = false
            findingNext = true
            ScreenCurtain.shared.chooseAnother = stopResuming
            downloadRouter.route(
                media: media, video: VideoSelection(episode: episode), store: store, knownEpisodes: episodes
            ) {
                video = VideoSelection(episode: episode)
                // The same one again has been looked for already.
                if lookedFor == video.id { findingNext = false }
            }
        case .player(let player):
            // Refresh expiring provider URLs before retries or external handoffs.
            resumed = false
            if let option { play(option, player: player) }
        case .sources: resumed = false
        case .page(let page):
            leave()
            showPage(page)
        // Closing the player always goes back to the page, however the video was started.
        case nil: leave()
        }
    }
}
