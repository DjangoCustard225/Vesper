import SwiftUI
import VesperCore

/// A title page as a link's destination. A link makes its destination along with itself, for every card
/// that scrolls by; this puts off the page's models until it is opened.
struct TitlePage: View {
    let item: MediaItem
    var startPlayback = false
    var resumeRecord: WatchRecord? = nil

    var body: some View {
        DetailView(item: item, startPlayback: startPlayback, resumeRecord: resumeRecord)
    }
}

/// A movie's or series' page. `DetailLoadingController` loads it, `ContentDetailLayout` lays it out, and
/// this puts the two together with playing and downloading.
struct DetailView: View {
    @Environment(AppStore.self) private var store
    let item: MediaItem
    @State private var slot = DetailModelSlot()
    @State private var router = DownloadPlaybackRouter()
    @State private var didRouteInitialDownload = false
    private let startPlayback: Bool
    private let resumeRecord: WatchRecord?
    private struct SourceSelection: Identifiable {
        let id = UUID()
        let video: VideoSelection
        let intent: StreamPickerIntent
    }
    @State private var selection: SourceSelection?
    @State private var preparingEpisode = true
    @State private var seenMetadataRevision: String?
    @State private var episodeAbout: Episode?
    @State private var showingDownloads = false
    /// Someone's page or a related title's, asked for from the player.
    @State private var openedPage: AppPage?
    @State private var ratings: TitleRatings?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.verticalSizeClass) private var heightClass
    /// An iPad's layout, with the library button in the top bar and only Play under the title.
    private var isWide: Bool { widthClass == .regular && heightClass == .regular }

    init(item: MediaItem, startPlayback: Bool = false, resumeRecord: WatchRecord? = nil) {
        self.item = item
        self.startPlayback = startPlayback
        self.resumeRecord = resumeRecord
    }

    private var model: DetailLoadingController {
        slot.model(item: item, startPlayback: startPlayback, resumeRecord: resumeRecord)
    }

    /// Episode selection still running. A readied model already did it.
    private var episodePending: Bool { preparingEpisode && !slot.preparedAhead }

    private var media: MediaItem { model.media }

    private var seasons: [Int] { model.seasons }

    private var episodes: [Episode] { model.episodes }

    private var season: Int? { model.season }

    private var enrichment: MetadataEnrichment? { model.enrichment }

    private var loading: Bool { model.loading }

    private var error: String? { model.error }

    private var enriching: Bool { model.enriching }

    private var metadataError: String? { model.metadataError }

    private var seasonLoading: Bool { model.seasonLoading }

    private var seasonError: String? { model.seasonError }

    private var isLive: Bool { model.isLive }

    private var toolbarDivider: some View {
        Rectangle().fill(.primary.opacity(0.25)).frame(width: 1, height: 22)
    }

    /// Above the title: what is new about a series.
    private var releaseBadge: String? {
        guard media.type == "series", !isLive else { return nil }
        return badge.text(
            for: (media.videos ?? []) + model.seasonEpisodes,
            nextSeason: enrichment?.information?.nextSeasonPremiere)
    }
    @State private var badge = ReleaseBadge()
    @State private var people = TitlePeopleMemory()
    @State private var lastSeason = LastSeason()

    private var showsEpisodeSection: Bool {
        !isLive && (media.type == "series" || !(media.videos ?? []).isEmpty)
    }

    /// Hold the shelf's height while episodes are on the way, so rows below it do not jump.
    private var awaitingEpisodes: Bool {
        episodes.isEmpty && seasonError == nil && (loading || enriching || seasonLoading)
    }
    private var loadingContext: String { store.titlePageLoadingContext }

    var body: some View {
        page
            .toolbar { ToolbarItem(placement: .topBarTrailing) { toolbarButtons } }
            .downloadedPlayback(router, knownEpisodes: episodes, showPage: show) {
                openSources(VideoSelection(episode: $0), intent: .playback)
            }
            .navigationDestination(item: $openedPage) { $0.view }
            .onAppear { PreparedTitleModels.release(model) }
            .task(id: item.key + loadingContext) { await load() }
            .task(id: model.defaultPlayback()?.id) { await prepareStreams() }
            .task(id: "\(enrichment?.tmdbID ?? -1):\(store.tmdbRevision)") {
                if let enrichment { await store.prepareLowerRows(enrichment) }
            }
            // Scores wait for metadata so a title without an IMDb ID can still be found by TMDB ID.
            .task(id: "\(media.id):\(enrichment?.tmdbID ?? -1):\(store.mdblistKey ?? "")") {
                await loadRatings()
            }
            .task(id: metadataRevision) { await enrichAgainIfChanged() }
            .onChange(of: model.isFinished, initial: true) { _, finished in
                if let finished { store.history.note(media, isFinished: finished) }
            }
            .modifier(EpisodesWatched(media: media, episodes: episodes, changed: followWatching))
            .task(id: seasonContext) {
                await loadSeason(preserveExisting: !model.seasonEpisodes.isEmpty)
            }
            .sheet(item: $selection) { selection in
                StreamPickerView(
                    media: media, video: selection.video, episodes: episodes, details: enrichment,
                    intent: selection.intent, showPage: show
                )
                .presentationDragIndicator(.visible)
            }
            .sheet(isPresented: $showingDownloads) { DownloadTitleSheet(media: media, showPage: show) }
            .sheet(item: $episodeAbout) { episode in
                AboutDescriptionView(title: episode.displayTitle, description: episode.overview ?? "")
            }
    }

    private var page: some View {
        ContentDetailLayout(
            media: displayMedia, logoURL: enrichment?.titleLogoURL, badge: releaseBadge,
            loadingSummary: loading || enriching,
            contentReady: !(showsEpisodeSection && (awaitingEpisodes || episodePending))
        ) {
            HStack(spacing: HeaderButtons.spacing) {
                playButton
                if !isWide {
                    DetailLibraryButton(media: media).buttonStyle(HeaderCircleButtonStyle(wide: false))
                }
            }
        } content: {
            if let error { ErrorNotice(message: error) { Task { await load(force: true) } } }
            if let metadataError {
                ErrorNotice(message: metadataError) { Task { await enrich() } }
            }
            if showsEpisodeSection { episodeSection }
            if enrichment != nil || loading || enriching {
                LoadingSwap(isLoading: enrichment == nil) {
                    VStack(alignment: .leading, spacing: 32) { lowerRows }
                } placeholder: {
                    // The shapes of the rows still on their way, so the page doesn't jump when they land.
                    VStack(alignment: .leading, spacing: 32) {
                        if store.tmdbCredential != nil {
                            SkeletonShelf(horizontalPadding: Design.pageMargin)
                                .padding(.horizontal, -Design.pageMargin)
                        }
                        SkeletonPeopleRow()
                    }
                }
            }
        }
    }

    @ViewBuilder private var lowerRows: some View {
        if let enrichment {
            if enrichment.tmdbID != nil, store.tmdbCredential != nil {
                RelatedTitlesView(details: enrichment)
            }
            CastAndCrewView(people: people.people(of: enrichment))
            TitleInformationSection(media: media, details: enrichment, ratings: ratings)
        }
    }

    private var toolbarButtons: some View {
        HStack(spacing: 0) {
            if isWide {
                DetailLibraryButton(media: media).frame(width: 44, height: 44)
                toolbarDivider
            }
            DetailDownloadButton(
                media: media, choice: model.playButtonChoice(),
                ready: !isLive && !loading && !enriching && !episodePending,
                show: { showingDownloads = true },
                download: { openSources(VideoSelection(choice: $0), intent: .download) }
            )
            // On an iPhone it is alone, and as round as the back button.
            .frame(width: isWide ? 44 : 36)
        }
        .font(.headline).foregroundStyle(.primary).buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: true)
    }

    // MARK: - What makes the page load again

    /// Changes when the title's details do, on TMDB or in the settings.
    private var metadataRevision: String {
        store.metadataRevision(for: [store.detailsCacheID(media)])
    }

    /// Changes with the season chosen, and when its episodes do.
    private var seasonContext: String {
        let episodes = store.episodesCacheID(media, details: enrichment, season: season)
        return "\(enrichment?.reference.key ?? ""):\(season ?? -1):\(store.metadataConfigurationRevision):"
            + store.metadataRevision(for: [episodes])
    }

    /// Looks for sources ahead of time, for someone who stays on the page and not while flicking
    /// through titles.
    private func prepareStreams() async {
        // Under the player it is the episode playing already.
        guard let choice = model.defaultPlayback(), choice.embedded == nil, !isLive, !isPlaying else {
            return
        }
        try? await Task.sleep(for: .seconds(0.7))
        guard !Task.isCancelled else { return }
        store.prepareStreams(type: media.type, videoID: choice.id)
    }

    private func loadRatings() async {
        let found = await store.ratings(for: media, details: enrichment)
        guard !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { ratings = found }
    }

    /// Only for a change after the page opened: its first details come from `load`.
    private func enrichAgainIfChanged() async {
        let revision = metadataRevision
        defer { seenMetadataRevision = revision }
        guard let seen = seenMetadataRevision, seen != revision, enrichment != nil else { return }
        await enrich()
    }

    // MARK: - Playing and downloading

    /// This title's own page is this one, already here as the player closes.
    private func show(_ page: AppPage) {
        if case .title(let item) = page, item.isSameTitle(as: media) { return }
        openedPage = page
    }

    private var hasLocalMovie: Bool {
        media.type == "movie"
            && !store.downloads.candidates(
                media: media, video: VideoSelection(id: media.playbackID, title: nil, embedded: nil)
            ).isEmpty
    }

    private var displayMedia: MediaItem {
        // The completed-title check only changes when a download finishes, so the page isn't redrawn
        // each time any download records its progress.
        guard !store.downloads.networkAvailable, store.downloads.hasCompletedTitle(media),
            let saved = store.downloads.completed.first(where: { $0.media.isSameTitle(as: media) })
        else { return media }
        return store.downloads.offlineMedia(saved)
    }

    private func route(_ video: VideoSelection) {
        router.route(media: media, video: video, store: store, knownEpisodes: episodes) {
            openSources(video, intent: .playback)
        }
    }

    /// An episode already downloading or downloaded shows how it is getting on instead.
    private func download(_ episode: Episode) {
        let video = VideoSelection(episode: episode)
        if store.downloads.record(for: media, video: video) != nil {
            showingDownloads = true
        } else {
            openSources(video, intent: .download)
        }
    }

    private func openSources(_ video: VideoSelection, intent: StreamPickerIntent) {
        selection = SourceSelection(video: video, intent: intent)
    }

    private var playButton: some View {
        DetailPlayButton(
            media: media, choice: model.playButtonChoice(), busy: loading || enriching || episodePending,
            play: playDefault)
    }

    private func playDefault() {
        if hasLocalMovie {
            route(VideoSelection(id: media.playbackID, title: nil, embedded: nil))
        } else if let choice = model.playButtonChoice() {
            route(VideoSelection(choice: choice))
        }
    }

    // MARK: - Loading

    private func load(force: Bool = false) async {
        let context = force ? nil : loadingContext
        // A readied model already holds the details and the episode to open on.
        let ahead = slot.preparedAhead && context.map(model.isLoaded(for:)) == true
        if !ahead { slot.preparedAhead = false }
        let canRefreshEarly =
            item.type == "series"
            && (MediaIdentity.validIMDb(item.id) != nil
                || (item.id.hasPrefix("tmdb:") && MediaIdentity.tmdbID(item) != nil)
                || (item.id.hasPrefix("trakt:") && Int(item.id.dropFirst(6)).map { $0 > 0 } == true))
        async let downloadsReady: Void = store.downloads.ready()
        async let watchedRefresh: Void = {
            if canRefreshEarly { await store.refreshTraktWatchedEpisodes(for: item) }
        }()
        if startPlayback, !didRouteInitialDownload {
            await downloadsReady
            guard !Task.isCancelled else { return }
            let video = VideoSelection(
                id: resumeRecord?.playbackID(for: item) ?? item.playbackID,
                title: resumeRecord?.subtitle, embedded: nil)
            if !store.downloads.candidates(media: item, video: video).isEmpty {
                didRouteInitialDownload = true
                route(video)
            }
        }
        if !ahead { preparingEpisode = true }
        if store.hasMetadata(for: item) {
            await model.load(
                context: context,
                metadata: { await store.metadata(for: $0) },
                enrich: { try await store.enrichedMetadata(for: $0) })
        } else {
            await model.load(context: context, metadata: { await store.metadata(for: $0) })
        }
        if !ahead, !Task.isCancelled, media.type == "series" {
            if canRefreshEarly {
                await watchedRefresh
            } else {
                await store.refreshTraktWatchedEpisodes(for: media)
            }
            guard !Task.isCancelled else { return }
            await prepareInitialEpisode()
        }
        // Something may have been watched since the page was readied.
        if ahead { await updateEpisode(movesShelf: true) }
        await downloadsReady
        guard !Task.isCancelled else { return }
        preparingEpisode = false
        slot.preparedAhead = false
        startRequestedPlayback()
    }

    private func prepareInitialEpisode() async {
        preparingEpisode = true
        await model.selectInitialEpisode(history: store.watchProgress) { try await fetchSeason($0, $1, $2) }
        guard !Task.isCancelled else { return }
        preparingEpisode = false
        startRequestedPlayback()
    }

    private func fetchSeason(
        _ media: MediaItem, _ details: MetadataEnrichment?, _ season: Int
    ) async throws -> [Episode] {
        if let details { return try await store.episodes(for: media, details: details, season: season) }
        return (media.videos ?? []).filter { $0.season == season }
    }

    /// The player, or the sources to choose from, is over this page.
    private var isPlaying: Bool { selection != nil || router.request != nil }

    private func updateEpisode(movesShelf: Bool) async {
        await model.updateInitialEpisode(history: store.watchProgress, movesShelf: movesShelf) {
            try await fetchSeason($0, $1, $2)
        }
    }

    /// Play goes on to the episode that is next now.
    private func followWatching() {
        guard !loading, !enriching, !episodePending else { return }
        let movesShelf = isPlaying
        Task {
            await updateEpisode(movesShelf: movesShelf)
        }
    }

    private func enrich() async {
        guard store.hasMetadata(for: item) else { return }
        await model.refreshEnrichment { try await store.enrichedMetadata(for: $0) }
        startRequestedPlayback()
    }

    private func loadSeason(preserveExisting: Bool = false) async {
        await model.loadSeason(preserveExisting: preserveExisting) { media, details, season in
            try await store.episodes(for: media, details: details, season: season)
        }
        startRequestedPlayback()
    }

    private func startRequestedPlayback() {
        guard !episodePending, !didRouteInitialDownload, let choice = model.requestedPlayback() else {
            return
        }
        route(VideoSelection(choice: choice))
    }

    // MARK: - Episodes

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !seasons.isEmpty {
                EpisodeSeasonPicker(
                    seasons: seasons, season: Binding(get: { model.season }, set: { model.selectSeason($0) }))
            } else {
                Text("Episodes").sectionHeading()
            }
            if let failure = model.initialEpisodeError {
                ErrorNotice(message: failure) { Task { await prepareInitialEpisode() } }
            }
            if let seasonError { ErrorNotice(message: seasonError) { Task { await loadSeason() } } }
            if episodes.isEmpty && !loading && !enriching && !seasonLoading && seasonError == nil {
                Text(
                    store.hasMetadata(for: media)
                        ? "No episodes are listed for this show yet."
                        : "No episodes available. Connect TMDB or TVDB in Settings to load show details."
                )
                .foregroundStyle(.secondary).font(.subheadline)
            }
            episodeShelf
        }
    }

    /// The season chosen before stays, dimmed, while the next one's episodes are on their way.
    @ViewBuilder private var episodeShelf: some View {
        let shown = lastSeason.showing(episodes, of: season, isLoading: awaitingEpisodes)
        if !shown.episodes.isEmpty || awaitingEpisodes {
            LoadingSwap(isLoading: shown.episodes.isEmpty) {
                ZStack {
                    EpisodeShelf(
                        media: media, episodes: shown.episodes, initialEpisodeID: model.shelfEpisode?.id,
                        play: { route(VideoSelection(episode: $0)) },
                        chooseOnline: { openSources(VideoSelection(episode: $0), intent: .playback) },
                        download: { download($0) },
                        showDescription: { episodeAbout = $0 }
                    )
                    .id(shown.season).transition(.opacity)
                }
                .opacity(awaitingEpisodes ? 0.4 : 1).allowsHitTesting(!awaitingEpisodes)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: shown.season)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: awaitingEpisodes)
            } placeholder: {
                EpisodeShelfPlaceholder()
            }
            .padding(.horizontal, -Design.pageMargin)
        }
    }
}

/// The last season whose episodes were shown. A reference, so noting it doesn't draw the page again.
@MainActor private final class LastSeason {
    private var season: Int?
    private var episodes: [Episode] = []

    func showing(
        _ current: [Episode], of season: Int?, isLoading: Bool
    ) -> (season: Int?, episodes: [Episode]) {
        guard current.isEmpty, isLoading else {
            self.season = season
            episodes = current
            return (season, current)
        }
        return (self.season, episodes)
    }
}

/// Notices when another of a show's episodes is started, or one is watched or marked. A modifier of its own,
/// as it reads what changes with every few seconds of playing, for which the page isn't drawn again.
private struct EpisodesWatched: ViewModifier {
    @Environment(AppStore.self) private var store
    let media: MediaItem
    let episodes: [Episode]
    let changed: () -> Void

    private struct Watching: Equatable {
        /// The episode stopped partway, if any.
        let unfinished: String?
        let episodes: [String]
        let watched: [Bool]
    }

    private var watching: Watching? {
        guard media.type == "series" else { return nil }
        return Watching(
            unfinished: store.continueWatching.first { $0.media.isSameTitle(as: media) }?.videoID,
            episodes: episodes.map(\.id), watched: episodes.map { store.isWatched(media, episode: $0) })
    }

    func body(content: Content) -> some View {
        content.onChange(of: watching) { old, new in
            // Other episodes being listed changes nothing by itself.
            guard old?.unfinished != new?.unfinished || old?.episodes == new?.episodes else { return }
            changed()
        }
    }
}
