import Foundation
import VesperCore

/// What the whole app shares: add-ons, catalogs, keys, the library and watch history. The work on each is
/// in this folder's AppStore files, and only those change what is kept here; screens call their functions.
@MainActor
@Observable
final class AppStore {
    let downloads = DownloadManager.shared
    let client: AddonClient
    /// Add-on title details, briefly, so a title page readied in the background opens without
    /// asking the add-on again.
    @ObservationIgnored var addonDetails = ExpiringCache<MediaItem>(lifetime: 600, capacity: 60)
    @ObservationIgnored let addonCache = ResponseCache(
        directory: AppStore.cacheDirectory.appending(path: "Addons"))
    @ObservationIgnored let tmdbCache = ResponseCache(
        directory: AppStore.cacheDirectory.appending(path: "TMDB"))
    @ObservationIgnored let tvdbCache = ResponseCache(
        directory: AppStore.cacheDirectory.appending(path: "TVDB"))
    @ObservationIgnored let detailPosters = DetailPosterValidator(
        cache: ResponseCache(directory: AppStore.cacheDirectory.appending(path: "DetailPosters")))
    private(set) var addonRevision = UUID()

    var addons: [InstalledAddon] {
        didSet {
            guard addons != oldValue else { return }
            addonRevision = UUID()
            home.cancel()
        }
    }
    let home = HomeFeedController()

    var feeds: [CatalogFeed] { home.feeds }

    var tmdbFeeds: [TMDBFeed] { tmdbCredential == nil ? [] : home.tmdbFeeds }
    var catalogPreferences = CatalogPreferences()
    var homeCatalogRevision = UUID()
    /// When Home's rows were last asked for, and a token that changes when they are asked for again
    /// because they had grown old.
    @ObservationIgnored var homeLoaded: Date?
    var homeFreshness = UUID()
    @ObservationIgnored var catalogsWritable = true
    var heroCatalogID: String
    private(set) var availablePlayers: [VideoPlayer]

    var showAllExternalPlayers: Bool {
        didSet {
            AppPreferenceStorage.saveShowAllExternalPlayers(showAllExternalPlayers)
            refreshPlayers()
        }
    }

    var preferredPlayer: VideoPlayer {
        didSet { AppPreferenceStorage.save(preferredPlayer) }
    }
    @ObservationIgnored let ratingsClient = MDBListClient(
        cache: ResponseCache(
            directory: AppStore.cacheDirectory.appending(path: "MDBList"), byteLimit: 4 * 1024 * 1024))
    @ObservationIgnored let introClient = IntroDBClient(
        cache: ResponseCache(
            directory: AppStore.cacheDirectory.appending(path: "IntroDB")))
    var showSkipIntro: Bool {
        didSet { AppPreferenceStorage.saveShowSkipIntro(showSkipIntro) }
    }

    /// Whether resuming a video goes straight to the source it was last played from.
    var remembersSource: Bool {
        didSet { AppPreferenceStorage.saveRemembersSource(remembersSource) }
    }
    @ObservationIgnored lazy var rememberedSources = AppPreferenceStorage.rememberedSources()

    var playerGestures: PlayerGesturePreferences {
        didSet { AppPreferenceStorage.save(playerGestures) }
    }

    var isLoading: Bool { home.isLoading }
    var catalogLayoutRevision = UUID()
    @ObservationIgnored private var cachedCatalogPresentation:
        (
            key: CatalogPresentationKey, value: HomeCatalogPresentation
        )?

    private struct CatalogPresentationKey: Equatable {
        let layout: UUID
        let context: ContentContext
        let feeds: UUID
        let hero: String
    }

    var catalogPresentation: HomeCatalogPresentation {
        let key = CatalogPresentationKey(
            layout: catalogLayoutRevision, context: contentContext,
            feeds: home.presentationRevision, hero: heroCatalogID)
        if let cachedCatalogPresentation, cachedCatalogPresentation.key == key {
            return cachedCatalogPresentation.value
        }
        let value = HomeCatalogPresentation(
            addons: addons, tmdbConfigured: tmdbCredential != nil, preferences: catalogPreferences,
            feeds: home.feeds, tmdbFeeds: home.tmdbFeeds, settledCatalogIDs: home.settledCatalogIDs,
            isLoading: home.isLoading, heroID: heroCatalogID)
        cachedCatalogPresentation = (key, value)
        return value
    }
    var isClearingCache = false
    var library = LibraryState() {
        didSet {
            savedTitles = TitleIndex(library.items)
            libraryRevision &+= 1
        }
    }
    /// Changes whenever the library does, so a screen can tell without comparing every title.
    private(set) var libraryRevision = 0
    /// Answers "is this saved?" for bookmark buttons without scanning the library.
    var savedTitles = TitleIndex<MediaItem>([])
    let history = WatchProgressController(
        repository: WatchProgressStorage.repository, loadInBackground: true)
    let trakt: TraktStore
    let simkl: SimklStore

    /// Set once the setup flow is finished. Until then, and whenever TMDB is disconnected,
    /// the app shows setup in place of everything else.
    var setupFinished = AppPreferenceStorage.setupFinished()
    var needsSetup: Bool { !setupFinished || tmdbCredential == nil }

    func finishSetup() {
        guard tmdbCredential != nil else { return }
        AppPreferenceStorage.saveSetupFinished()
        setupFinished = true
    }

    var activeTrackingService: TrackingService {
        didSet {
            UserDefaults.standard.set(activeTrackingService.rawValue, forKey: TrackingService.preferenceKey)
            trakt.pauseTracking()
            simkl.pause()
            Task { await resumeTrakt() }
        }
    }

    var watchProgress: WatchProgress { history.state }
    /// Worked out once per change; reading it doesn't redraw a screen for unrelated progress.
    var continueWatching: [WatchRecord] { history.continueWatching }
    /// The shows Up Next is drawn from, newest activity first.
    var upNextSeeds: [UpNext.Seed] { history.upNextSeeds }

    var showContinueWatching: Bool {
        didSet { AppPreferenceStorage.saveContinueWatching(showContinueWatching) }
    }
    var cacheChanges = MetadataChanges()
    var cacheVersions: [String: UUID] = [:]
    var localStorageError: String?

    var storageError: String? {
        get { localStorageError ?? history.error }
        set {
            localStorageError = newValue
            history.error = nil
        }
    }
    var incomingAddon: String?
    var showInstall = false
    var tmdbCredential: String?
    var mdblistKey: String?
    @ObservationIgnored var preparedTitlePages: Set<String> = []
    @ObservationIgnored var readiedStreams: ReadiedStreams?
    /// What title pages load, kept in memory for a while. A page readied in the background, or opened
    /// again, then has it at once instead of after a round of cache reads.
    @ObservationIgnored var artworkMemory = ExpiringCache<DetailArtwork>(
        lifetime: 1800, capacity: 120)
    @ObservationIgnored var enrichmentMemory = ExpiringCache<MetadataEnrichment>(
        lifetime: 1800, capacity: 120)
    @ObservationIgnored var episodeMemory = ExpiringCache<[Episode]>(lifetime: 1800, capacity: 60)
    /// Related titles fetched while readying a title page, so its Related row is there as it opens.
    @ObservationIgnored var relatedMemory = ExpiringCache<[MediaItem]>(lifetime: 1800, capacity: 60)
    /// Whether a SubDL key is saved, for the Settings status. The key itself is read when needed.
    var subdlConfigured = false
    var tvdbCredentials: TVDBCredentials?
    var tvdbRevision = UUID()
    @ObservationIgnored var tvdbClient: TVDBClient
    @ObservationIgnored var tvdbCredentialRequest = UUID()
    var metadataConfigurationRevision: String { tmdbRevision.uuidString + tvdbRevision.uuidString }
    var tmdbRevision = UUID()
    @ObservationIgnored var tmdbClient: TMDBClient
    @ObservationIgnored var cacheUpdateTask: Task<Void, Never>?
    @ObservationIgnored var pendingCacheUpdates: Set<String> = []
    var libraryWritable = true
    @ObservationIgnored let libraryWriter = LibraryWriter(repository: LibraryStorage.repository)
    /// The latest library change; each change waits for the one before it.
    @ObservationIgnored var librarySave: Task<Void, Never>?
    @ObservationIgnored var libraryLoad: Task<Void, Never>?
    var addonsWritable = true
    /// Keychain couldn't be read as Vesper started, as when iOS starts it before the device is first
    /// unlocked after a restart.
    @ObservationIgnored var openedWhileLocked = false

    private static var cacheDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appending(
            path: "VesperMetadata")
    }

    /// fanart.tv was removed; forget its saved keys and posters.
    private static func removeFanartLeftovers(_ keychain: SecureStorage.Snapshot) throws {
        for key in SecureStorage.Key<String>.retiredFanart where keychain.contains(key) {
            try SecureStorage.delete(key)
        }
        for name in ["Fanart", "FanartPosters"] {
            let directory = cacheDirectory.appending(path: name)
            guard FileManager.default.fileExists(atPath: directory.path) else { continue }
            try FileManager.default.removeItem(at: directory)
        }
    }

    // MARK: - Initialization

    init() {
        // Before anything reads the logins, including which service is in use.
        FreshInstall.signOutOfTrackingIfNeeded()
        activeTrackingService = TrackingService.current
        let keychain = SecureStorage.snapshot()
        openedWhileLocked = !keychain.isReadable
        trakt = TraktStore(keychain: keychain)
        simkl = SimklStore(keychain: keychain)
        let showAllExternalPlayers = AppPreferenceStorage.showAllExternalPlayers()
        self.showAllExternalPlayers = showAllExternalPlayers
        showSkipIntro = AppPreferenceStorage.showSkipIntro()
        showContinueWatching = AppPreferenceStorage.showContinueWatching()
        playerGestures = AppPreferenceStorage.gestures()
        remembersSource = AppPreferenceStorage.remembersSource()
        AppPreferenceStorage.removeRetiredPreferences()
        client = AddonClient(cache: addonCache)
        tmdbClient = TMDBClient(cache: tmdbCache)
        tvdbClient = TVDBClient(cache: tvdbCache)
        let saved: [InstalledAddon]
        do { saved = try keychain.load(.addons) ?? [] } catch {
            saved = []
            addonsWritable = false
            localStorageError = error.localizedDescription
        }
        addons = saved.filter { !AddonPolicy.isCinemeta($0) }
        let players = AppIdentity.detectedPlayers(showAllExternalPlayers: showAllExternalPlayers)
        availablePlayers = players
        let savedPlayer = AppPreferenceStorage.preferredPlayer()
        let player = savedPlayer.availablePreference(in: players)
        preferredPlayer = player
        if player != savedPlayer { AppPreferenceStorage.save(player) }
        var keychainError: String?
        func stored<Value>(_ key: SecureStorage.Key<Value>) -> Value? {
            do { return try keychain.load(key) } catch {
                keychainError = error.localizedDescription
                return nil
            }
        }
        tmdbCredential = stored(.tmdbCredential) ?? BuiltInKeys.tmdb
        subdlConfigured = ((try? keychain.load(.subdlAPIKey)) ?? nil) != nil
        mdblistKey = stored(.mdblistKey)
        tvdbCredentials = stored(.tvdbCredentials)
        heroCatalogID = stored(.heroCatalog) ?? HeroCatalogSelection.automaticID
        if let keychainError { localStorageError = keychainError }
        do { try Self.removeFanartLeftovers(keychain) } catch {
            localStorageError = "Saved fanart.tv data couldn’t be removed."
        }
        do { catalogPreferences = try keychain.load(.catalogPreferences) ?? CatalogPreferences() } catch {
            catalogsWritable = false
            localStorageError = error.localizedDescription
        }
        if saved.count != addons.count {
            do { try SecureStorage.save(addons, for: .addons) } catch {
                localStorageError =
                    "The removed metadata provider couldn’t be cleared from Keychain. It is disabled for this session."
            }
        }
        loadLibrary()
        downloads.resolveSource = { [weak self] record in
            guard let self else { throw DownloadFailure.response }
            let candidates: [StreamSource]
            if let id = record.providerID {
                guard let provider = self.enabledAddons.first(where: { $0.id == id }) else {
                    throw DownloadFailure.response
                }
                candidates = try await self.client.streams(
                    provider, type: record.media.type, videoID: record.videoID)
            } else {
                candidates = await self.streamOptions(
                    type: record.media.type, videoID: record.videoID, embedded: nil
                ).options.map(\.source)
                if candidates.isEmpty { return record.source }
            }
            guard let fresh = StreamPolicy.refreshedMatch(for: record.source, in: candidates) else {
                throw DownloadFailure.response
            }
            return fresh
        }
        downloads.start()
    }

    func refreshPlayers() {
        availablePlayers = AppIdentity.detectedPlayers(showAllExternalPlayers: showAllExternalPlayers)
        let available = preferredPlayer.availablePreference(in: availablePlayers)
        if available != preferredPlayer { preferredPlayer = available }
    }

    var contentContext: ContentContext { ContentContext(addons: addonRevision, tmdb: tmdbRevision) }
}
