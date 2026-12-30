import SwiftUI
import UsenetEngine
import VesperCore

enum StreamPickerIntent { case playback, download }

/// Whether a Usenet source is being opened.
@MainActor @Observable final class UsenetLaunchStatus {
    var active = false
    /// Mirrors the picker's launch task so it can be cancelled when the picker is torn down.
    @ObservationIgnored var task: Task<Void, Never>?
}

/// The list of sources for a movie or episode, to play or download one. It also stays under the player,
/// as it is what starts the next episode or another source.
///
/// - `StreamPickerView+List.swift`: the list itself.
/// - `StreamPickerView+Loading.swift`: asking add-ons and NZB Finder, and resuming from the last source.
/// - `StreamPickerView+Playback.swift`: opening a source, and what happens when the player closes.
struct StreamPickerView: View {
    @State var showingPreparation = false
    @State var preparationPresented = false
    @Environment(AppStore.self) var store
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) var openURL
    let media: MediaItem
    let intent: StreamPickerIntent
    @State var video: VideoSelection
    @State var model = StreamLoadingController()

    @State var indexer = NZBFinderSearchController()
    @State var packs = NZBFinderSearchController()
    var nzbfinder: NZBFinderService { .shared }
    var indexerReleases: [NZBRelease] {
        var seen = Set<String>()
        return (indexer.releases + packs.releases).filter { seen.insert($0.id).inserted }
    }
    var loading: Bool { model.loading || indexer.loading || packs.loading }
    var offersUsenet: Bool {
        nzbfinder.enabled || model.result.options.contains { $0.source.nzbUrl != nil }
    }

    var episodeTarget: UsenetEpisodeTarget? { UsenetEpisodeTarget(video.episode) }

    @State var error: String?
    @State var query = ""
    @State var fullName: FullName?
    @State var launchTask: Task<Void, Never>?
    @State var launchRevision = UUID()
    @State var launching = false
    @State var launchStatus = UsenetLaunchStatus()
    var launchingUsenet: Bool {
        get { launchStatus.active }
        nonmutating set { launchStatus.active = newValue }
    }
    @State var playbackRequest: PlaybackRequest?
    @State var playbackOption: StreamOption?
    @State var downloadRouter = DownloadPlaybackRouter()
    @State var usenet = UsenetPlaybackCoordinator()
    /// What to do once the player has closed. Nothing means going back to the page.
    enum PlaybackHandoff {
        case player(VideoPlayer)
        case sources
        case episode(Episode)
        case page(AppPage)
    }
    @State var pendingHandoff: PlaybackHandoff?
    /// The next episode was chosen, and what to play it from hasn't been looked for yet.
    @State var findingNext = false
    /// What to play without showing the list, once it is found.
    enum Wanted: Equatable {
        /// The one an unfinished video was playing from.
        case source(RememberedSource)
        /// The group a show's last episode was from.
        case release(RememberedRelease)
    }
    @State var resuming: Wanted?
    /// The video this was last looked for. The list appears anew as the player closes, which is no reason
    /// to start the same video again.
    @State var lookedFor: String?
    /// The release group being looked for or played, to say so.
    @State var wantedGroup: String?
    /// It was found and is starting or playing.
    @State var resumed = false
    /// The player is closing, and this list with it. Nothing of the list shows meanwhile, so what comes
    /// into view behind the player is the page it was opened from.
    @State var leaving = false
    @State var resumeNote: String?
    let episodes: [Episode]
    let details: MetadataEnrichment?
    /// Opens a page asked for from the player, once it has closed.
    let showPage: (AppPage) -> Void

    init(
        media: MediaItem, video: VideoSelection, episodes: [Episode] = [], details: MetadataEnrichment? = nil,
        intent: StreamPickerIntent = .playback, showPage: @escaping (AppPage) -> Void = { _ in }
    ) {
        self.showPage = showPage
        self.media = media
        self.intent = intent
        _video = State(initialValue: video)
        self.episodes = episodes
        self.details = details
    }

    var body: some View {
        picker.allowsLandscape()
            .opacity(leaving ? 0 : 1)
            .presentationBackground(leaving ? Color.clear : Design.background)
            .onChange(of: playerOpen) { wasOpen, open in
                if open { findingNext = false }
                guard wasOpen, !open, !downloadRouter.goesOn else { return }
                switch pendingHandoff {
                case nil, .page: leaving = true
                case .player, .sources, .episode: break
                }
            }
            .task(id: leaving) {
                // Never leave an invisible list behind, should the player end some other way.
                guard leaving else { return }
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { leaving = false }
            }
    }

    var playerOpen: Bool {
        playbackRequest != nil || usenet.request != nil || downloadRouter.request != nil
    }

    /// Back to the page this list was opened from, without the list sliding away on the way.
    func leave() {
        leaving = true
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { dismiss() }
    }

    /// Nothing is starting by itself, so it's for the person to choose.
    private var needsAnswer: Bool {
        if !usenet.choices.isEmpty { return true }
        if case .episode = pendingHandoff { return false }
        return !findingNext && !downloadRouter.isFinding && !resumesSource && !launching
            && !isPreparingUsenet && !playerOpen
    }

    private var isPreparingUsenet: Bool { launchingUsenet || usenet.preparing }

    /// The list, with the player and the Usenet preparation screen it opens.
    private var picker: some View {
        NavigationStack {
            list.background {
                BuiltInPlayerPresentation(
                    request: $playbackRequest, gesturePreferences: store.playerGestures,
                    players: store.availablePlayers, onDismiss: finishPlayback
                ) { player in
                    pendingHandoff = .player(player)
                    playbackRequest = nil
                }
            }
        }
        .onChange(of: isPreparingUsenet) { _, preparing in
            if preparing { preparationPresented = true }
            showingPreparation = preparing
        }
        .background { preparationScreen }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isPreparingUsenet)
        // The preparation cover also hides the picker, so `onDisappear` can't tell covered from gone.
        .onRemoval { [launchStatus] in
            launchStatus.task?.cancel()
            launchStatus.task = nil
        }
        .downloadedPlayback(
            downloadRouter, knownEpisodes: episodes, onDismiss: leave, showPage: showPage,
            playOnline: { video = VideoSelection(episode: $0) }
        )
        // Between episodes the screen stays black, unless there is something to choose here.
        .onChange(of: needsAnswer) { _, needsAnswer in
            if needsAnswer { Task { await ScreenCurtain.shared.giveWay() } }
        }
        .usenetPlayback(usenet, presentationReady: !preparationPresented, onDismiss: finishPlayback)
        .fullNameSheet($fullName)
    }

    private var preparationScreen: some View {
        let stage = usenet.preparing ? usenet.stage : .preparing
        return UsenetPreparationScreen(
            isPresented: showingPreparation,
            isActive: {
                let preparing = usenet.preparing
                return launchingUsenet || preparing
            },
            currentStage: { usenet.preparing ? usenet.stage : .preparing },
            opensPlayer: { usenet.request != nil },
            content: UsenetPreparationView(
                title: media.name, subtitle: video.title, poster: media.poster, backdrop: media.background,
                stage: stage, cancel: cancelUsenetPreparation),
            onDismiss: { if preparationPresented { preparationPresented = false } })
    }

    private var list: some View {
        sources.accessibilityHidden(isPreparingUsenet || resumesSource)
            .overlay {
                if resumesSource {
                    ResumingSourceView(
                        media: media, subtitle: video.title, group: wantedGroup, chooseAnother: stopResuming
                    )
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: resumesSource)
            .navigationTitle(resumesSource ? "" : intent == .download ? "Download" : "Choose a Source")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar(isPreparingUsenet ? .hidden : .visible, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button(role: .close) { dismiss() } } }
            .onChange(of: video.id, initial: true) { _, _ in lookForLastSource() }
            .onChange(of: resumeProgress) { _, _ in resumeIfFound() }
            .onChange(of: error ?? usenet.error) { _, failure in
                if let failure { report(failure) }
            }
            .task(id: resuming) {
                // An add-on that never answers shouldn't keep the rest of the list from view.
                guard resuming != nil else { return }
                try? await Task.sleep(for: .seconds(15))
                if !Task.isCancelled { resumeIfFound(waitingIsOver: true) }
            }
            .task(id: video.id + store.addonRevision.uuidString) { await load() }
            .task(id: video.id + nzbfinder.revision.uuidString) { await loadNZBFinder() }
            .onChange(of: store.addonRevision) { _, _ in launchTask?.cancel() }
            .onChange(of: offersUsenet, initial: true) { _, offered in
                if offered, intent == .playback { UsenetService.shared.warmUp() }
            }
            .onChange(of: video.id) { _, _ in query = "" }
            .onDisappear {
                model.cancel()
                indexer.cancel()
                packs.cancel()
                if !preparationPresented { launchTask?.cancel() }
            }
    }

    private func report(_ failure: String) {
        resumed = false
        error = nil
        usenet.error = nil
        // An open player says so itself.
        guard !playerOpen else { return }
        NoticePill.error(failure, title: intent == .download ? "Unable to Download" : "Unable to Play")
    }
}
