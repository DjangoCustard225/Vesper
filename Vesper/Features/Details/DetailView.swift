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
                    Button {
                        guard let choice = model.defaultPlayback() else { return }
                        openSources(
                            VideoSelection(
                                id: choice.id, title: choice.title, embedded: choice.embedded,
                                episode: choice.episode), intent: .download)
                    } label: {
                        DetailDownloadGlyph(media: media).frame(width: 44, height: 44)
                    }
                    .disabled(
                        !store.downloads.networkAvailable || isLive || loading || enriching
                            || episodePending || model.defaultPlayback() == nil
                    )
                    .accessibilityLabel("Download")
                }
                .font(.headline).foregroundStyle(.primary).buttonStyle(.plain)
                .fixedSize(horizontal: true, vertical: true)
            }
        }
        .downloadedPlayback(router, knownEpisodes: episodes)
        .navigationDestination(item: $personTitle) { DetailView(item: $0) }
        .onAppear { PreparedTitleModels.release(model) }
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
                VideoSelection(
                    id: choice.id, title: choice.title, embedded: choice.embedded, episode: choice.episode))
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
                didRouteInitialDownload = true; route(video)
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
            VideoSelection(
                id: choice.id, title: choice.title, embedded: choice.embedded, episode: choice.episode))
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
                    download: { openSources(VideoSelection(episode: $0), intent: .download) },
                    showDescription: { episodeAbout = $0 }
                )
                .padding(.horizontal, -20).id(season)
            }
        }.padding(.horizontal, -4)
    }
}

/// The play button. It reads watch progress and downloads itself, so a playback checkpoint or a
/// download's progress redraws the button, not the whole title page.
private struct DetailPlayButton: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let media: MediaItem
    let choice: DetailPlaybackChoice?
    /// Details or the episode to play are still loading.
    let busy: Bool
    let play: () -> Void

    private var hasLocalMovie: Bool {
        media.type == "movie"
            && !store.downloads.candidates(
                media: media, video: VideoSelection(id: media.playbackID, title: nil, embedded: nil)
            ).isEmpty
    }

    /// "Resume" once the default video has saved progress, and the episode for a series.
    private var title: String {
        guard let choice else { return "Play" }
        let verb =
            store.watchProgress.resumePosition(for: media, videoID: choice.id) > 0 ? "Resume" : "Play"
        if media.type == "series", let episode = choice.episode, episode.season != nil,
            episode.episode != nil
        {
            return verb + " " + episode.label
        }
        return verb
    }

    /// The saved position playback would resume from, for the bar and time left under the label.
    private var resume: WatchRecord? {
        guard let choice else { return nil }
        guard let record = store.watchProgress.resumeRecord(for: media, videoID: choice.id),
            record.duration > 0, record.elapsed < record.duration
        else { return nil }
        return record
    }

    private static func timeLeft(_ record: WatchRecord) -> String {
        let minutes = max(1, Int(((record.duration - record.elapsed) / 60).rounded(.up)))
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m left" : "\(minutes)m left"
    }

    var body: some View {
        let title = title
        let resume = resume
        Button(action: play) {
            VStack(spacing: 5) {
                Label(title, systemImage: "play.fill").font(.headline)
                    .contentTransition(.interpolate)
                if let resume {
                    HStack(spacing: 7) {
                        Capsule().fill(.black.opacity(0.15)).frame(width: 52, height: 3)
                            .overlay(alignment: .leading) {
                                Capsule().fill(.black)
                                    .frame(width: 52 * min(1, max(0.04, resume.elapsed / resume.duration)))
                            }
                        Text(Self.timeLeft(resume)).font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.black.opacity(0.6))
                    }
                    .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: title)
            .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: resume == nil)
            .frame(maxWidth: .infinity).frame(minHeight: 50).padding(.vertical, resume == nil ? 0 : 6)
        }
        // The layout centres it in portrait and keeps it under the title in landscape.
        .frame(maxWidth: 280)
        .buttonStyle(PrimaryPlayButtonStyle())
        .accessibilityValue(resume.map(Self.timeLeft) ?? "")
        .disabled(!hasLocalMovie && (busy || choice == nil))
    }
}

/// The download button's symbol, which turns into a progress ring while this title downloads.
private struct DetailDownloadGlyph: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let media: MediaItem

    var body: some View {
        let record = libraryDownload(for: media, records: store.downloads.records)
        ZStack {
            if let record {
                DownloadRing(record: record).transition(.scale(scale: 0.6).combined(with: .opacity))
            } else {
                Image(systemName: "arrow.down").transition(.scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.35), value: record?.id)
    }
}

/// Facts about the title at the foot of its page: a label on the left, its value on the right.
private struct TitleInformationSection: View {
    let media: MediaItem
    let details: MetadataEnrichment
    var ratings: TitleRatings? = nil

    private struct Fact: Identifiable {
        let label: String
        let value: String
        var id: String { label }
    }

    private static let day = Date.ISO8601FormatStyle().year().month().day()
    private static let longDate = Date.FormatStyle(date: .abbreviated, time: .omitted, timeZone: .gmt)
    private static let score = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(1))

    private var facts: [Fact] {
        let info = details.information
        let series = media.type == "series"
        var facts: [Fact] = []
        func add(_ label: String, _ value: String?) {
            guard let value = value?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
                return
            }
            facts.append(Fact(label: label, value: value))
        }
        add("Tagline", details.tagline)
        add(
            series ? "First Aired" : "Released",
            info?.released.flatMap { try? Self.day.parse($0) }.map { $0.formatted(Self.longDate) })
        if let minutes = details.runtimeMinutes, minutes > 0 {
            let length = Duration.seconds(minutes * 60).formatted(
                .units(allowed: [.hours, .minutes], width: .abbreviated))
            add(series ? "Episode Length" : "Run Time", length)
        }
        add("Rated", info?.certification)
        let score = details.rating.flatMap { $0 > 0 ? $0.formatted(Self.score) + " / 10" : nil }
        let critics = ratings?.rottenTomatoes.map { "\($0)% critics" }
        add("Ratings", [score, critics].compactMap { $0 }.joined(separator: "  ·  "))
        add("Genres", details.genres.joined(separator: ", "))
        if let info, series {
            let seasons = info.seasonCount.map { $0 == 1 ? "1 Season" : "\($0) Seasons" }
            let episodes = info.episodeCount.map { $0 == 1 ? "1 Episode" : "\($0) Episodes" }
            add("Seasons", [seasons, episodes].compactMap { $0 }.joined(separator: ", "))
            add("Status", info.status)
            add(info.networks.count == 1 ? "Network" : "Networks", info.networks.joined(separator: ", "))
            add("Created By", details.creators.prefix(3).joined(separator: ", "))
        }
        if let info {
            add("Tags", info.keywords.joined(separator: ", "))
            if !series {
                add(info.studios.count == 1 ? "Studio" : "Studios", info.studios.joined(separator: ", "))
            }
            let regions = info.countries.compactMap { Locale.current.localizedString(forRegionCode: $0) }
            add(regions.count == 1 ? "Country" : "Countries", regions.joined(separator: ", "))
            add(
                "Language",
                info.originalLanguage.flatMap { Locale.current.localizedString(forLanguageCode: $0) })
        }
        return facts
    }

    /// Wide enough for the facts to sit in columns, as on an iPad.
    @State private var wide = false

    var body: some View {
        let facts = facts
        if facts.count >= 2 {
            VStack(alignment: .leading, spacing: 4) {
                Text("Information").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                    .padding(.bottom, wide ? 12 : 4)
                if wide { grid(facts) } else { list(facts) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Bool.self) {
                $0.size.width >= 640
            } action: {
                wide = $0
            }
        }
    }

    private func list(_ facts: [Fact]) -> some View {
        ForEach(Array(facts.enumerated()), id: \.element.id) { index, fact in
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text(fact.label).font(.body.weight(.semibold)).foregroundStyle(.primary)
                    .fixedSize()
                Text(fact.value).font(.body).foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 11)
            .overlay(alignment: .top) {
                if index > 0 {
                    Rectangle().fill(.white.opacity(0.12)).frame(height: 0.5)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Short facts in columns, then the long ones across the width, each name above its value.
    private func grid(_ facts: [Fact]) -> some View {
        let long: Set<String> = ["Tagline", "Tags"]
        return VStack(alignment: .leading, spacing: 24) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 200), spacing: 32, alignment: .topLeading)],
                alignment: .leading, spacing: 24
            ) {
                ForEach(facts.filter { !long.contains($0.label) }) { tile($0) }
            }
            ForEach(facts.filter { long.contains($0.label) }) {
                tile($0).frame(maxWidth: 900, alignment: .leading)
            }
        }
    }

    private func tile(_ fact: Fact) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(fact.label).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            Text(fact.value).font(.body).foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Holds a title page's model. It is chosen when the page is first drawn, not when its value is
/// built: a link builds its page ahead of time, often before the title has been readied.
@MainActor private final class DetailModelSlot {
    private var model: DetailLoadingController?
    /// The model came readied and already loaded, until the page's own load confirms it.
    var preparedAhead = false

    func model(item: MediaItem, startPlayback: Bool, resumeRecord: WatchRecord?) -> DetailLoadingController {
        if let model { return model }
        let prepared =
            startPlayback || resumeRecord != nil ? nil : PreparedTitleModels.model(for: item.key)
        let chosen =
            prepared
            ?? DetailLoadingController(item: item, startPlayback: startPlayback, resumeRecord: resumeRecord)
        model = chosen
        preparedAhead = prepared != nil
        return chosen
    }
}

/// Title page models readied in the background, handed to the page that opens the title.
@MainActor enum PreparedTitleModels {
    private static var models: [(key: String, model: DetailLoadingController)] = []

    static func keep(_ model: DetailLoadingController, for key: String) {
        models.removeAll { $0.key == key }
        models.append((key, model))
        if models.count > 24 { models.removeFirst(models.count - 24) }
    }

    /// The readied model for a title, if any. A page is built several times before it opens, so it
    /// is only handed over, by `release`, once a page shows it.
    static func model(for key: String) -> DetailLoadingController? {
        models.last { $0.key == key }?.model
    }

    /// The page showing this model owns it now, so another page for the title starts its own.
    static func release(_ model: DetailLoadingController) { models.removeAll { $0.model === model } }

    static func has(_ key: String) -> Bool { models.contains { $0.key == key } }

    static func removeAll() { models.removeAll() }
}
