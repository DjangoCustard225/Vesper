import SwiftUI
import VesperCore

/// Every playback entry uses this local-first route. Online source choice stays explicit.
@MainActor @Observable final class DownloadPlaybackRouter {
    var request: PlaybackRequest?
    var versions: [DownloadRecord] = []
    var failure: String?
    var online: (() -> Void)?
    private var playing: UUID?
    private var pendingNext: Episode?
    /// An episode that isn't downloaded, to choose a source for.
    struct OnlineEpisode: Identifiable {
        let media: MediaItem
        let episode: Episode
        var id: String { episode.id }
    }
    var onlineNext: OnlineEpisode?
    /// The next episode was chosen, so closing the player isn't the end of watching.
    var goesOn: Bool { pendingNext != nil }
    /// Looking for a download to play, now or once the player has closed.
    var isFinding: Bool { goesOn || choosing }
    /// There is more than one download, or one that doesn't play.
    fileprivate var needsAnswer: Bool { !versions.isEmpty || failure != nil }
    /// The page asked for from the player, to open once it has closed.
    fileprivate var pageToShow: AppPage?
    private var operation: Task<Void, Never>?
    private var choosing = false

    func route(
        media: MediaItem, video: VideoSelection, store: AppStore, knownEpisodes: [Episode] = [],
        online: (() -> Void)? = nil
    ) {
        guard request == nil, !choosing else { return }
        choosing = true
        self.online = online
        operation = Task {
            await store.downloads.ready()
            guard !Task.isCancelled else {
                choosing = false
                return
            }
            let candidates = store.downloads.candidates(media: media, video: video)
            choosing = false
            if candidates.isEmpty {
                if let online { online() } else { failure = DownloadFailure.missing.localizedDescription }
            } else if candidates.count > 1 {
                versions = candidates
            } else if let record = candidates.first {
                play(record, store: store, knownEpisodes: knownEpisodes)
            }
        }
    }

    func play(_ record: DownloadRecord, store: AppStore, knownEpisodes: [Episode] = []) {
        guard !choosing, request == nil else { return }
        guard store.downloads.acquire(record.id) else {
            failure = DownloadFailure.missing.localizedDescription
            return
        }
        choosing = true
        operation = Task { [self] in
            guard let url = await store.downloads.validatedURL(record), !Task.isCancelled else {
                store.downloads.unprotect([record.id])
                choosing = false
                if !Task.isCancelled { failure = DownloadFailure.missing.localizedDescription }
                return
            }
            choosing = false
            playing = record.id
            let media = record.media
            nextMedia = media
            let historyID = record.episode?.watchHistoryID(for: media) ?? record.videoID
            let video = VideoSelection(
                id: historyID, title: record.subtitle, embedded: nil, episode: record.episode)
            request = PlaybackRequest(
                url: url, title: media.name, subtitle: record.subtitle,
                artworkURL: store.downloads.localArtwork(media.poster, record: record),
                subtitleMedia: media, subtitleVideoID: historyID,
                resumeSeconds: max(
                    store.watchProgress.resumePosition(for: media, videoID: historyID),
                    store.watchProgress.resumePosition(for: media, videoID: record.videoID)),
                onProgress: { store.recordPlayback(media: media, video: video, update: $0) },
                onScrobble: { store.scrobble($0, media: media, videoID: historyID) },
                loadUpNext: {
                    guard let current = record.episode else { return nil }
                    // With a connection and somewhere to play from, the next needn't be downloaded.
                    if store.downloads.networkAvailable, store.hasSources, store.hasMetadata(for: media),
                        let next = try? await store.episodeToPlay(
                            after: current, of: media, knownEpisodes: knownEpisodes, details: nil)
                    {
                        return next
                    }
                    let saved = store.downloads.completed.filter { $0.media.isSameTitle(as: media) }
                    let known = knownEpisodes.isEmpty ? saved.compactMap(\.episode) : knownEpisodes
                    func next(skipping isWatched: (Episode) -> Bool) -> Episode? {
                        DownloadPlayback.next(
                            after: current, known: known, downloaded: saved, media: media,
                            isWatched: isWatched)
                    }
                    let unwatched =
                        store.isWatched(media, episode: current)
                        ? nil : next { store.isWatched(media, episode: $0) }
                    return unwatched ?? next { _ in false }
                }, onNextEpisode: { [weak self] in self?.pendingNext = $0 },
                loadTitle: { store.playbackTitle(for: record) },
                loadExtras: { await store.playbackExtras(for: media) },
                onShowPage: { [weak self] in self?.pageToShow = $0 },
                loadSegments: {
                    try await store.playbackSegments(for: media, video: video, knownEpisodes: knownEpisodes)
                }, introSkippingEnabled: { store.showSkipIntro },
                canSearchSubtitles: store.subdlConfigured)
        }
    }

    /// `playOnline` starts the next episode if it isn't downloaded.
    func dismissed(store: AppStore, playOnline: ((Episode) -> Void)? = nil) {
        online = nil
        if let playing { store.downloads.unprotect([playing]) }
        playing = nil
        if let next = pendingNext {
            pendingNext = nil
            if let media = nextMedia {
                route(media: media, video: VideoSelection(episode: next), store: store) { [weak self] in
                    if let playOnline {
                        playOnline(next)
                    } else {
                        Task {
                            await ScreenCurtain.shared.giveWay()
                            self?.onlineNext = OnlineEpisode(media: media, episode: next)
                        }
                    }
                }
            }
        }
    }
    private var nextMedia: MediaItem?
    func cancel() {
        operation?.cancel()
        operation = nil
        online = nil
        if request == nil { versions = [] }
    }
}

struct DownloadPlaybackPresentation: ViewModifier {
    @Environment(AppStore.self) private var store
    @Bindable var router: DownloadPlaybackRouter
    var knownEpisodes: [Episode] = []
    var onDismiss: () -> Void = {}
    var showPage: (AppPage) -> Void = { _ in }
    var playOnline: ((Episode) -> Void)?
    func body(content: Content) -> some View {
        content.background {
            BuiltInPlayerPresentation(
                request: $router.request, gesturePreferences: store.playerGestures,
                players: [.aether],
                onDismiss: {
                    let ended = !router.goesOn
                    let page = router.pageToShow
                    router.pageToShow = nil
                    router.dismissed(store: store, playOnline: playOnline)
                    if ended { onDismiss() }
                    if let page { showPage(page) }
                }
            ) { _ in }
        }
        .onChange(of: router.needsAnswer) { _, needsAnswer in
            if needsAnswer { Task { await ScreenCurtain.shared.giveWay() } }
        }
        .confirmationDialog(
            "Choose a Download",
            isPresented: Binding(get: { !router.versions.isEmpty }, set: { if !$0 { router.versions = [] } }),
            titleVisibility: .visible
        ) {
            ForEach(router.versions) { record in
                Button(
                    (record.source.behaviorHints?.filename ?? record.source.name ?? "Downloaded file") + " · "
                        + record.receivedBytes.formatted(.byteCount(style: .file))
                ) {
                    router.versions = []
                    router.play(record, store: store, knownEpisodes: knownEpisodes)
                }
            }
        }
        .alert(
            "Download Unavailable",
            isPresented: Binding(
                get: { router.failure != nil && router.online != nil },
                set: { if !$0 { router.failure = nil } })
        ) {
            if let online = router.online { Button("Choose Online Source", action: online) }
            Button("Cancel", role: .cancel) { router.failure = nil }
        } message: {
            Text(router.failure ?? "")
        }
        // With no other source to offer there is nothing to ask.
        .noticePill(
            "Download Unavailable",
            error: Binding(
                get: { router.online == nil ? router.failure : nil }, set: { router.failure = $0 })
        )
        .sheet(item: $router.onlineNext) { next in
            StreamPickerView(
                media: next.media, video: VideoSelection(episode: next.episode), episodes: knownEpisodes,
                showPage: showPage
            )
            .presentationDragIndicator(.visible)
        }
        .onDisappear { router.cancel() }
    }
}

extension View {
    /// `onDismiss` runs when the player closes for good, not on the way to the next episode. `showPage`
    /// opens a page asked for from the player. `playOnline` starts a next episode that isn't downloaded;
    /// without it, a list of sources opens over this view.
    func downloadedPlayback(
        _ router: DownloadPlaybackRouter, knownEpisodes: [Episode] = [], onDismiss: @escaping () -> Void = {},
        showPage: @escaping (AppPage) -> Void = { _ in }, playOnline: ((Episode) -> Void)? = nil
    ) -> some View {
        modifier(
            DownloadPlaybackPresentation(
                router: router, knownEpisodes: knownEpisodes, onDismiss: onDismiss, showPage: showPage,
                playOnline: playOnline))
    }
}
