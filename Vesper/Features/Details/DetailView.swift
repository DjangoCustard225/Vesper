import SwiftUI
import VesperCore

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
    /// A title opened from a cast or crew member's filmography.
    @State private var personTitle: MediaItem?
    @State private var ratings: TitleRatings?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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

    /// "New Season", "New Series" or "New Episode" when the latest release aired recently.
    private var releaseBadge: String? {
        guard media.type == "series", !isLive else { return nil }
        let now = Date()
        let aired = ((media.videos ?? []) + model.seasonEpisodes).compactMap { episode -> (Episode, Date)? in
            guard let date = Self.releaseDate(episode.released), date <= now else { return nil }
            return (episode, date)
        }
        guard let latest = aired.max(by: { $0.1 < $1.1 }) else { return nil }
        let age = now.timeIntervalSince(latest.1)
        guard age < 60 * 86_400 else { return nil }
        let season = latest.0.season ?? 0
        let premiere = aired.first { $0.0.season == season && $0.0.episode == 1 }
        if let premiere, now.timeIntervalSince(premiere.1) < 60 * 86_400, season > 0 {
            return season == 1 ? "New Series" : "New Season"
        }
        return age < 14 * 86_400 ? "New Episode" : nil
    }

    // Parsed for every episode on each render, so reuse the (value-type, Sendable) styles.
    private static let fractionalDate = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let wholeDate = Date.ISO8601FormatStyle()
    private static let dayDate = Date.ISO8601FormatStyle().year().month().day()

    private static func releaseDate(_ value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }
        if let date = try? fractionalDate.parse(value) { return date }
        if let date = try? wholeDate.parse(value) { return date }
        return try? dayDate.parse(String(value.prefix(10)))
    }

    private var showsEpisodeSection: Bool {
        !isLive && (media.type == "series" || !(media.videos ?? []).isEmpty)
    }

    /// Hold the shelf's height while episodes are on the way, so rows below it do not jump.
    private var awaitingEpisodes: Bool {
        episodes.isEmpty && seasonError == nil && (loading || enriching || seasonLoading)
    }
    private var loadingContext: String { store.titlePageLoadingContext }

    var body: some View {
        ContentDetailLayout(
            media: displayMedia, logoURL: enrichment?.titleLogoURL, badge: releaseBadge,
            loadingSummary: loading || enriching,
            links: store.mdblistKey == nil
                ? nil : TitleLinksSection(media: media, details: enrichment, ratings: ratings),
            contentReady: !(showsEpisodeSection && (awaitingEpisodes || episodePending))
        ) {
            playButton
        } content: {
            // The shapes of the rows still on their way, so the page doesn't jump when they land.
            if enrichment == nil && (loading || enriching) {
                if store.tmdbCredential != nil {
                    SkeletonShelf(horizontalPadding: 24).padding(.horizontal, -24)
                }
                SkeletonPeopleRow()
            }
            if let error { ErrorNotice(message: error) { Task { await load(force: true) } } }
            if let metadataError {
                ErrorNotice(message: metadataError) { Task { await enrich() } }
            }
            if showsEpisodeSection { episodeSection }
            if let enrichment, enrichment.tmdbID != nil, store.tmdbCredential != nil {
                RelatedTitlesView(details: enrichment)
            }
            if let cast = enrichment?.cast, !cast.isEmpty {
                PeoplePortraitsView(people: cast, title: "Cast") { personTitle = $0 }
            }
            crewSection
            if let enrichment { TitleInformationSection(media: media, details: enrichment, ratings: ratings) }
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HStack(spacing: 0) {
                    Button {
                        Haptics.play(store.contains(media) ? .light : .success)
                        store.toggleLibrary(media)
                    } label: {
                        LibraryToggleSymbol(saved: store.contains(media))
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel(store.contains(media) ? "Remove from library" : "Add to library")
                    toolbarDivider
                    DetailDownloadButton(
                        media: media, choice: model.defaultPlayback(),
                        ready: !isLive && !loading && !enriching && !episodePending,
                        show: { showingDownloads = true },
                        download: { openSources(VideoSelection(choice: $0), intent: .download) })
                }
                .font(.headline).foregroundStyle(.primary).buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: true)
            }
        }
        .downloadedPlayback(router, knownEpisodes: episodes)
        .navigationDestination(item: $personTitle) { DetailView(item: $0) }
        .onAppear { PreparedTitleModels.release(model) }
        .task(id: model.defaultPlayback()?.id) {
            // Only for someone who stays on the page, not while flicking through titles.
            guard let choice = model.defaultPlayback(), choice.embedded == nil, !isLive else { return }
            try? await Task.sleep(for: .seconds(0.7))
            guard !Task.isCancelled else { return }
            store.prepareStreams(type: media.type, videoID: choice.id)
        }
        .task(id: item.key + loadingContext) { await load() }
        .task(id: "\(enrichment?.tmdbID ?? -1):\(store.tmdbRevision)") {
            if let enrichment, store.tmdbCredential != nil { await store.prepareRelated(enrichment) }
        }
        // Scores wait for metadata so a title without an IMDb ID can still be found by TMDB ID.
        .task(id: "\(media.id):\(enrichment?.tmdbID ?? -1):\(store.mdblistKey ?? "")") {
            let found = await store.ratings(for: media, details: enrichment)
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { ratings = found }
        }
        .task(id: store.metadataRevision(for: [store.detailsCacheID(media)])) {
            // Only a change after the page opened: its first details come from load().
            let revision = store.metadataRevision(for: [store.detailsCacheID(media)])
            defer { seenMetadataRevision = revision }
            guard let seen = seenMetadataRevision, seen != revision, enrichment != nil else { return }
            await enrich()
        }
        .task(
            id: "\(enrichment?.reference.key ?? ""):\(season ?? -1):\(store.metadataConfigurationRevision):"
                + store.metadataRevision(for: [
                    store.episodesCacheID(media, details: enrichment, season: season)
                ])
        ) {
            await loadSeason(preserveExisting: !model.seasonEpisodes.isEmpty)
        }
        .sheet(item: $selection) { selection in
            StreamPickerView(
                media: media, video: selection.video, episodes: episodes, details: enrichment,
                intent: selection.intent
            )
            .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showingDownloads) { DownloadTitleSheet(media: media) }
        .sheet(item: $episodeAbout) { episode in
            AboutDescriptionView(title: episode.displayTitle, description: episode.overview ?? "")
                .presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
        }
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

    @ViewBuilder private var crewSection: some View {
        if let crew = enrichment?.crew, !crew.isEmpty {
            PeoplePortraitsView(crew: crew) { personTitle = $0 }
        }
    }

    private var playButton: some View {
        DetailPlayButton(
            media: media, choice: model.defaultPlayback(), busy: loading || enriching || episodePending,
            play: playDefault)
    }

    private func playDefault() {
        if hasLocalMovie {
            route(VideoSelection(id: media.playbackID, title: nil, embedded: nil))
        } else if let choice = model.defaultPlayback() {
            route(
                VideoSelection(choice: choice))
        }
    }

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
        await downloadsReady
        guard !Task.isCancelled else { return }
        preparingEpisode = false
        slot.preparedAhead = false
        startRequestedPlayback()
    }

    private func prepareInitialEpisode() async {
        preparingEpisode = true
        await model.selectInitialEpisode(history: store.watchProgress) { media, details, season in
            if let details { return try await store.episodes(for: media, details: details, season: season) }
            return (media.videos ?? []).filter { $0.season == season }
        }
        guard !Task.isCancelled else { return }
        preparingEpisode = false
        startRequestedPlayback()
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
        route(
            VideoSelection(choice: choice))
    }

    private var episodeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !seasons.isEmpty {
                EpisodeSeasonPicker(
                    seasons: seasons, season: Binding(get: { model.season }, set: { model.selectSeason($0) }))
            } else {
                Text("Episodes").font(.title2.bold())
            }
            if let failure = model.initialEpisodeError {
                ErrorNotice(message: failure) { Task { await prepareInitialEpisode() } }
            }
            if let seasonError { ErrorNotice(message: seasonError) { Task { await loadSeason() } } }
            if awaitingEpisodes {
                EpisodeShelfPlaceholder().padding(.horizontal, -20)
            }
            if episodes.isEmpty && !loading && !enriching && !seasonLoading && seasonError == nil {
                Text("No episodes available. Connect TMDB or TVDB in Settings to load show details.")
                    .foregroundStyle(.secondary).font(.subheadline)
            }
            if !episodes.isEmpty {
                EpisodeShelf(
                    media: media, episodes: episodes, initialEpisodeID: model.initialEpisode?.id,
                    play: { route(VideoSelection(episode: $0)) },
                    chooseOnline: { openSources(VideoSelection(episode: $0), intent: .playback) },
                    download: { download($0) },
                    showDescription: { episodeAbout = $0 }
                )
                .padding(.horizontal, -20).id(season)
            }
        }.padding(.horizontal, -4)
    }
}
