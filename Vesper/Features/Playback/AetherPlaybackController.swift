import AVFoundation
import AetherEngine
import Combine
import Observation
import VesperCore

@MainActor @Observable
final class AetherPlaybackController {
    private(set) var timeline = PlaybackTimeline(elapsed: 0, duration: 0, isSeekable: false) {
        didSet { if isSeekable != timeline.isSeekable { isSeekable = timeline.isSeekable } }
    }
    /// Mirrors `timeline.isSeekable` so controls that only need it don't redraw on every tick.
    private(set) var isSeekable = false
    private(set) var isPlaying = false
    private(set) var isBuffering = true
    private(set) var hasEnded = false
    private(set) var error: String?
    private(set) var audioTracks: [PlaybackTrack] = []
    private(set) var subtitleTracks: [PlaybackTrack] = []
    private(set) var selectedAudio: Int32 = -1
    private(set) var selectedSubtitle: Int32 = -1
    private(set) var speed: Float = 1
    private(set) var isBoosting = false
    private(set) var fillsScreen = false
    /// Cues on screen now. Published only when the set changes, not on every clock tick.
    private(set) var activeSubtitleCues: [SubtitleCue] = []
    /// Replaced when a failed stream is opened again, as a failure shuts the previous one down.
    private(set) var pictureInPicture = NativePictureInPicture()
    var pictureInPictureState: AutomaticPictureInPicture.State { pictureInPicture.state }
    private(set) var videoAspect: CGFloat = 16 / 9
    /// The TV or display showing the video instead of this screen (AirPlay, or a cable), or nil.
    private(set) var externalScreen: String?
    /// The picture is in a window on a display connected by cable (see ExternalDisplay).
    private(set) var showsOnExternalDisplay = false

    /// Chapters marked in the file, for finding its intro and credits.
    private(set) var chapters: [VideoChapter] = []

    @ObservationIgnored private(set) var engine: AetherEngine?
    @ObservationIgnored private var url: URL
    @ObservationIgnored private let reopen: (@MainActor () async throws -> URL)?
    /// Where the stream opens: the saved resume point, then where it was when it failed.
    @ObservationIgnored private var startPosition: Double
    /// The picture's view, kept so a failed stream can be opened again in it.
    @ObservationIgnored private weak var surface: AetherPlayerView?
    @ObservationIgnored private let isLive: Bool
    @ObservationIgnored private let mediaInfo: PlaybackMediaInfo?
    @ObservationIgnored private var nowPlaying: SystemNowPlaying?
    @ObservationIgnored private var scrobbleReporter = TraktPlaybackReporter()
    @ObservationIgnored private let onScrobble: (@MainActor (TraktScrobbleEvent) -> Void)?
    @ObservationIgnored private let onProgress: (@MainActor (PlaybackProgressUpdate) -> Void)?
    private var clock: TimeInterval { ProcessInfo.processInfo.systemUptime }
    @ObservationIgnored private var subscriptions = Set<AnyCancellable>()
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var externalPlaybackObservation: NSKeyValueObservation?
    @ObservationIgnored private var externalSurface: AetherPlayerView?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var seekTask: Task<Void, Never>?
    @ObservationIgnored private var nativeAudioTask: Task<Void, Never>?
    @ObservationIgnored private var nativeAudioItem: AVPlayerItem?
    @ObservationIgnored private var nativeAudioGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var nativeAudioOptions: [Int32: AVMediaSelectionOption] = [:]
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var loaded = false
    @ObservationIgnored private var audioSessionLease: UUID?
    private var ownsAudioSession: Bool { audioSessionLease != nil }
    @ObservationIgnored private let restorePresentation: PlaybackRestoration?
    @ObservationIgnored private let idleTimerID = UUID()
    @ObservationIgnored private var wantsPlayback = true
    @ObservationIgnored private var resumesAfterInterruption = false
    @ObservationIgnored private var progressReporter = PlaybackProgressReporter()
    /// Reconnects a stream that stopped mid-playback before showing that it couldn't play.
    @ObservationIgnored private var recovery = PlaybackRecovery()
    @ObservationIgnored private var recoveryTask: Task<Void, Never>?
    /// Playing when the app paused it for leaving the screen, so it carries on when the app returns.
    /// A pause of the person's own, from the player, the lock screen or Picture in Picture, clears it.
    @ObservationIgnored private var resumesOnReturn = false
    /// A seek made while the stream was opening, applied once it has.
    @ObservationIgnored private var pendingSeek: Double?
    @ObservationIgnored private var openedAt: TimeInterval?
    @ObservationIgnored private var startSteps = PlaybackStartDiagnostics()
    /// How much of a video may be read to find its tracks. The engine's own 50 MB is spent in full on
    /// films with picture-based subtitles, which say nothing about themselves until one appears.
    private static let probeBytes: Int64 = 16 * 1024 * 1024
    /// What went wrong last, so opening the stream again can work around it.
    @ObservationIgnored private var failure = PlaybackFailure(nil)
    @ObservationIgnored private var decoder = DecodePath.automatic

    init(
        url: URL, resumeSeconds: Double = 0, isLive: Bool = false,
        mediaInfo: PlaybackMediaInfo? = nil,
        reopen: (@MainActor () async throws -> URL)? = nil,
        onProgress: (@MainActor (PlaybackProgressUpdate) -> Void)? = nil,
        onScrobble: (@MainActor (TraktScrobbleEvent) -> Void)? = nil,
        restorePresentation: PlaybackRestoration? = nil
    ) {
        self.url = url
        startPosition = resumeSeconds.isFinite && resumeSeconds > 0 ? resumeSeconds : 0
        self.isLive = isLive
        self.mediaInfo = mediaInfo
        self.reopen = reopen
        self.onProgress = onProgress
        self.onScrobble = onScrobble
        self.restorePresentation = restorePresentation
    }

    isolated deinit {
        nowPlaying?.invalidate()
        loadTask?.cancel()
        seekTask?.cancel()
        nativeAudioTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func attach(to surface: AetherPlayerView) {
        guard !stopped else { return }
        self.surface = surface
        if let engine {
            engine.bind(view: surface)
            // The last view bound shows the picture, so an external screen keeps it.
            if let externalSurface { engine.bind(view: externalSurface) }
            return
        }
        do {
            let engine = try AetherEngine()
            self.engine = engine
            engine.backgroundPlaybackEnabled = true
            // A paused video keeps its pipeline in the background instead of the engine releasing it
            // after 15 seconds, so coming back is instant rather than a reopen of the stream. If the
            // system breaks it meanwhile, the stream reconnects where it was (see `recover`).
            engine.retainsVideoPipelineWhenBackgrounded = true
            engine.ownsVideoNowPlayingSession = true
            // Subtitles have no offset control here, so the engine keeps only its minimum reach of
            // decoded bitmap cues (PGS, DVB, DVD) instead of a minute either side of the playhead.
            engine.maximumSubtitleOffsetSeconds = 0
            engine.bind(view: surface)
            engine.videoGravity = fillsScreen ? .resizeAspectFill : .resizeAspect
            try activateAudio()
            if let mediaInfo { nowPlaying = SystemNowPlaying(owner: self, media: mediaInfo, isLive: isLive) }
            engine.objectWillChange.debounce(for: .milliseconds(16), scheduler: RunLoop.main)
                .sink { [weak self] in self?.synchronize() }.store(in: &subscriptions)
            engine.clock.$currentTime.throttle(for: .milliseconds(250), scheduler: RunLoop.main, latest: true)
                .sink { [weak self] _ in self?.synchronize() }.store(in: &subscriptions)
            // The engine makes a new player for each load. Each is watched for AirPlay to a TV.
            engine.$currentAVPlayer.receive(on: RunLoop.main)
                .sink { [weak self] player in self?.adoptPlayer(player) }.store(in: &subscriptions)
            engine.$startupProgress.sink { [weak self] in self?.noteStart($0?.checkpoint) }
                .store(in: &subscriptions)
            observeAudioSession()
            load(at: startPosition)
        } catch { fail("The Aether player could not start. Try again or choose an external player.") }
    }

    /// Opens a failed stream again in this player from a fresh link, where it was, or at its resume
    /// point if it never played. If the file was turned down, the other decoder is used. Returns false
    /// if the player can't, so the caller can start over.
    func retry() -> Bool {
        guard error != nil, !stopped, surface != nil else { return false }
        if !isLive, timeline.elapsed > 1 { startPosition = timeline.elapsed }
        error = nil
        recovery = PlaybackRecovery()
        scrobbleReporter = TraktPlaybackReporter()
        pictureInPicture = NativePictureInPicture()
        wantsPlayback = true
        loaded = false
        isBuffering = true
        decoder = failure.nextDecoder(after: decoder)
        let delay = failure.retryDelay
        failure = PlaybackFailure(nil)
        loadTask = Task { [weak self] in
            do {
                try await Task.sleep(for: delay)
                let fresh = try await self?.reopen?()
                try Task.checkCancellation()
                guard let self, let surface = self.surface else { return }
                if let fresh { self.url = fresh }
                self.attach(to: surface)
                ExternalDisplay.shared.show(self)
            } catch is CancellationError {} catch {
                guard !Task.isCancelled else { return }
                self?.fail(error.localizedDescription)
            }
        }
        return true
    }

    private func activateAudio() throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.playback, mode: .moviePlayback)
        try audio.setActive(true)
        audioSessionLease = PlaybackAudioOwnership.acquire()
    }

    /// Times each step of opening the video for the diagnostics, once per open.
    private func noteStart(_ checkpoint: StartupCheckpoint?) {
        guard let checkpoint, let openedAt else { return }
        let now = Int((clock - openedAt) * 1000)
        if checkpoint >= .sourceOpened, startSteps.connected == nil { startSteps.connected = now }
        if checkpoint >= .streamsProbed, startSteps.probed == nil { startSteps.probed = now }
        if checkpoint >= .sessionConstructed, startSteps.prepared == nil { startSteps.prepared = now }
        guard checkpoint >= .presenting else { return }
        startSteps.firstFrame = now
        self.openedAt = nil
        let steps = startSteps
        Task { await DiagnosticRecorder.shared.recordStart(steps) }
    }

    /// Opens the stream at `position`. Restoring reopens the session the engine already had, keeping
    /// the audio language and subtitles picked, including downloaded ones; a fresh load picks them anew.
    private func load(at position: Double, restoring: Bool = false) {
        guard let engine, !stopped else { return }
        loadTask?.cancel()
        seekTask?.cancel()
        loaded = false
        hasEnded = false
        isBuffering = true
        progressReporter = PlaybackProgressReporter()
        openedAt = restoring ? nil : clock
        startSteps = PlaybackStartDiagnostics()
        let url = url, isLive = isLive, decoder = decoder
        loadTask = Task { [weak self] in
            do {
                if restoring, engine.sessionReloadRefusal == nil {
                    try await engine.reloadAtCurrentPosition()
                } else {
                    var options = LoadOptions(isLive: isLive, autoplay: false)
                    options.preferredDecodePath = decoder
                    // Neither is shown here, and both are read from the server as playback starts.
                    options.generatesBackgroundScrubPreviews = false
                    options.skipsContainerAttachments = true
                    if !isLive { options.probesize = Self.probeBytes }
                    options.preferredAudioLanguages = [PlaybackLanguagePreferences.audio].compactMap { $0 }
                    options.preferredSubtitleLanguages = [PlaybackLanguagePreferences.subtitles]
                        .compactMap { $0 }
                    try await engine.load(
                        url: url, startPosition: position > 0 ? position : nil, options: options)
                }
                try Task.checkCancellation()
                guard let self, !self.stopped else { return }
                // A restore reopens where the engine was; a seek made meanwhile, or a position the
                // engine lost track of, moves it to where it should be.
                let target = self.pendingSeek ?? (restoring ? position : nil)
                self.pendingSeek = nil
                if let target, !isLive, engine.canSeek, abs(engine.currentTime - target) > 1 {
                    await engine.seek(to: target)
                    try Task.checkCancellation()
                    guard !self.stopped else { return }
                }
                self.loaded = true
                self.recovery.opened(at: target ?? position)
                if self.wantsPlayback {
                    self.applyPlaybackRate()
                    engine.play()
                } else {
                    // A restore can come back playing; it stays paused if it was.
                    engine.pause()
                }
                self.synchronize()
            } catch is CancellationError {} catch {
                guard !Task.isCancelled, let self else { return }
                // A reconnect or restore that couldn't reopen a stream that has played tries again,
                // until its tries run out. A stream that never opened shows its failure at once.
                if restoring || self.recovery.isRecovering {
                    self.recover()
                } else {
                    self.failPlayback()
                }
            }
        }
    }

    var canAcceptRemoteCommands: Bool { loaded && !stopped && error == nil }

    func togglePlayback() {
        guard let engine, !stopped, error == nil else { return }
        if isPlaying {
            pause()
            return
        }
        do { if !ownsAudioSession { try activateAudio() } } catch {
            fail("Audio playback could not resume. Try another player.")
            return
        }
        wantsPlayback = true
        if hasEnded {
            load(at: 0)
            return
        }
        guard loaded else { return }
        if !engine.isSessionReady || engine.needsForegroundVideoRestore {
            load(at: timeline.elapsed, restoring: true)
            return
        }
        applyPlaybackRate()
        engine.play()
        synchronize()
    }

    func pause() {
        guard !stopped else { return }
        resumesOnReturn = false
        reportProgress(force: true)
        wantsPlayback = false
        isBoosting = false
        engine?.pause()
        applyPlaybackRate()
        isPlaying = false
        reportScrobble()
        nowPlaying?.update()
        ScreenAwake.set(idleTimerID, active: false)
    }

    func seek(fraction: Double) {
        guard let engine, let seconds = timeline.seekTarget(fraction: fraction), !stopped, error == nil else {
            return
        }
        seekTask?.cancel()
        timeline = PlaybackTimeline(elapsed: seconds, duration: timeline.duration, isSeekable: true)
        nowPlaying?.update()
        // While the stream is reconnecting or opening, it goes to the new spot once it has.
        guard loaded, recoveryTask == nil, !engine.needsForegroundVideoRestore else {
            pendingSeek = seconds
            return
        }
        seekTask = Task { [weak self] in
            await engine.seek(to: seconds)
            guard !Task.isCancelled else { return }
            self?.synchronize()
        }
    }

    func skip(seconds: Double) {
        guard let target = timeline.skipTarget(seconds: seconds) else { return }
        seek(fraction: target / timeline.duration)
    }

    func selectAudio(_ id: Int32) {
        guard audioTracks.contains(where: { $0.id == id }), !stopped else { return }
        if engine?.videoRoute == .remoteBypass, let item = nativeAudioItem,
            let group = nativeAudioGroup, let option = nativeAudioOptions[id]
        {
            item.select(option, in: group)
            selectedAudio = id
        } else {
            engine?.selectAudioTrack(index: Int(id))
        }
    }

    @ObservationIgnored private var downloadedSubtitles: [URL] = []
    func addSubtitle(url: URL, name: String, language: String) {
        guard let engine, !stopped else {
            try? FileManager.default.removeItem(at: url)
            return
        }
        let track = engine.addExternalSubtitleTrack(
            ExternalSubtitleTrack(url: url, name: name, language: language))
        downloadedSubtitles.append(url)
        engine.selectSubtitleTrack(index: track.id)
        synchronize()
    }

    func selectSubtitle(_ id: Int32) {
        guard id == -1 || subtitleTracks.contains(where: { $0.id == id }), !stopped else { return }
        if id == -1 { engine?.clearSubtitle() } else { engine?.selectSubtitleTrack(index: Int(id)) }
        synchronize()
    }

    func setSpeed(_ value: Float) {
        guard PlaybackSpeed.values.contains(value), !stopped else { return }
        speed = value
        applyPlaybackRate()
    }

    func beginBoost() {
        guard loaded, !stopped, error == nil, wantsPlayback, isPlaying,
            !isBuffering, !hasEnded, !isBoosting
        else { return }
        isBoosting = true
        applyPlaybackRate()
    }

    func endBoost() {
        guard isBoosting else { return }
        isBoosting = false
        if !stopped, error == nil { applyPlaybackRate() }
    }

    private func applyPlaybackRate() {
        guard loaded, !stopped, !hasEnded, error == nil else { return }
        engine?.setRate(isBoosting ? PlaybackSpeed.boost : speed)
        nowPlaying?.update()
    }

    func setFill(_ fill: Bool) {
        guard !stopped else { return }
        fillsScreen = fill
        engine?.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }

    /// The video is on another screen, by AirPlay or by cable, so picture in picture has nothing to show.
    var externalPlaybackActive: Bool { showsOnExternalDisplay || airPlayActive }

    private var airPlayActive: Bool { engine?.currentAVPlayer?.isExternalPlaybackActive == true }

    /// Moves the picture to a view on an external screen. Unbinding it returns the picture here.
    func attachExternal(_ surface: AetherPlayerView) {
        guard !stopped, let engine else { return }
        externalSurface = surface
        engine.bind(view: surface)
        showsOnExternalDisplay = true
        updateExternalScreen()
    }

    func detachExternal(_ surface: AetherPlayerView) {
        guard externalSurface === surface else { return }
        externalSurface = nil
        engine?.unbind(view: surface)
        showsOnExternalDisplay = false
        updateExternalScreen()
    }

    private func adoptPlayer(_ player: AVPlayer?) {
        externalPlaybackObservation?.invalidate()
        externalPlaybackObservation = nil
        guard let player else {
            updateExternalScreen()
            return
        }
        player.allowsExternalPlayback = true
        externalPlaybackObservation = player.observe(\.isExternalPlaybackActive) { [weak self] _, _ in
            Task { @MainActor in self?.updateExternalScreen() }
        }
        updateExternalScreen()
    }

    /// Names the screen now showing the video, from the audio route that goes with it.
    private func updateExternalScreen() {
        guard !stopped, externalPlaybackActive else {
            if externalScreen != nil { externalScreen = nil }
            return
        }
        let output = AVAudioSession.sharedInstance().currentRoute.outputs.first {
            $0.portType == .airPlay || $0.portType == .HDMI
        }
        let name =
            output.map { $0.portType == .HDMI ? "External Display" : $0.portName } ?? "External Display"
        if externalScreen != name { externalScreen = name }
    }

    func setPictureInPicture(_ active: Bool) { engine?.pictureInPictureActive = active }

    /// Pauses because the app left the screen with no Picture in Picture to carry on in.
    func pauseForBackground() {
        guard !stopped else { return }
        let playing = wantsPlayback && !hasEnded && error == nil
        pause()
        resumesOnReturn = playing
    }

    func enteredBackground() {
        guard !stopped else { return }
        synchronize()
        reportProgress(force: true)
        pictureInPicture.enteredBackground()
    }

    func enteredForeground() {
        guard !stopped else { return }
        pictureInPicture.enteredForeground()
        // A video left paused in the background has its picture released by the engine after a short
        // while, to spare the system's decoders. It's rebuilt now, still paused, so the picture,
        // scrubbing and the play button are all ready when the player is seen again.
        // One still opening has no position of its own yet; the engine settles it once it opens.
        if let engine, loaded, error == nil, recoveryTask == nil, engine.needsForegroundVideoRestore {
            load(at: timeline.elapsed, restoring: true)
        }
        // Carry on where it was, as it was paused only because the app went away.
        if resumesOnReturn {
            resumesOnReturn = false
            if error == nil, !isPlaying { togglePlayback() }
        }
        synchronize()
    }

    func restorePictureInPicturePresentation(completion: @escaping @MainActor (Bool) -> Void) {
        guard !stopped, let restorePresentation else {
            completion(false)
            return
        }
        restorePresentation(completion)
    }

    func skipFromPictureInPicture(seconds: Double) async {
        guard !stopped, error == nil else { return }
        skip(seconds: seconds)
        await seekTask?.value
    }

    func stop() {
        guard !stopped else { return }
        reportProgress(force: true)
        reportScrobble(finishing: true)
        stopped = true
        isBoosting = false
        wantsPlayback = false
        isPlaying = false
        cancelWork()
        releaseEngine()
        ScreenAwake.set(idleTimerID, active: false)
    }

    private func cancelWork() {
        loadTask?.cancel()
        loadTask = nil
        recoveryTask?.cancel()
        recoveryTask = nil
        seekTask?.cancel()
        seekTask = nil
        nativeAudioTask?.cancel()
        nativeAudioTask = nil
        nativeAudioItem = nil
        nativeAudioGroup = nil
        nativeAudioOptions = [:]
        subscriptions.removeAll()
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
    }

    private func releaseEngine() {
        externalPlaybackObservation?.invalidate()
        externalPlaybackObservation = nil
        externalSurface = nil
        showsOnExternalDisplay = false
        externalScreen = nil
        nowPlaying?.invalidate()
        nowPlaying = nil
        let engine = engine
        let lease = audioSessionLease
        let subtitles = downloadedSubtitles
        downloadedSubtitles.removeAll()
        self.engine = nil
        audioSessionLease = nil
        pictureInPicture.invalidate {
            engine?.stop()
            for url in subtitles { try? FileManager.default.removeItem(at: url) }
            if let lease, PlaybackAudioOwnership.release(lease) {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }
    }

    private func synchronize() {
        guard let engine, !stopped, error == nil else { return }
        if case .error = engine.state {
            recover()
            return
        }
        // Observation notifies on every assignment, equal or not; this runs several times a second,
        // so only changed values are written and unchanged ones don't redraw the player.
        let ended = engine.state == .ended
        if hasEnded != ended { hasEnded = ended }
        let seekable = engine.canSeek || (hasEnded && timeline.isSeekable)
        let newTimeline = PlaybackTimeline(
            elapsed: engine.isSeeking ? engine.seekTarget ?? engine.currentTime : engine.currentTime,
            duration: engine.duration, isSeekable: seekable)
        if timeline != newTimeline { timeline = newTimeline }
        if !engine.isSeeking { recovery.played(to: newTimeline.elapsed) }
        let buffering = engine.isBuffering || (!engine.isSessionReady && !hasEnded)
        if isBuffering != buffering { isBuffering = buffering }
        let playing = engine.state == .playing || (engine.state == .seeking && wantsPlayback)
        if isPlaying != playing { isPlaying = playing }
        // Playback the system resumed itself (the Picture in Picture window, the lock screen, the end of
        // an interruption) never passes through togglePlayback, and hold for 2× is refused until it's set.
        if engine.state == .playing { wantsPlayback = true }
        if engine.videoRoute == .remoteBypass {
            synchronizeNativeAudio(engine.currentAVPlayer?.currentItem)
        } else {
            let audio = engine.audioTracks.compactMap(Self.track)
            if audioTracks != audio { audioTracks = audio }
            let selected = engine.activeAudioTrackIndex.flatMap(Int32.init(exactly:)) ?? -1
            if selectedAudio != selected { selectedAudio = selected }
        }
        let marked = engine.mediaChapters.map {
            VideoChapter(
                name: $0.name, startSeconds: $0.startSeconds, endSeconds: $0.startSeconds + $0.durationSeconds
            )
        }
        if chapters != marked { chapters = marked }
        let subtitles = engine.subtitleTracks.compactMap(Self.track)
        if subtitleTracks != subtitles { subtitleTracks = subtitles }
        let subtitle = engine.activeSubtitleTrackIndex.flatMap(Int32.init(exactly:)) ?? -1
        if selectedSubtitle != subtitle { selectedSubtitle = subtitle }
        let time = engine.sourceTime
        let active =
            engine.videoRoute == .remoteBypass
            ? [] : engine.subtitleCues.filter { $0.startTime <= time && time < $0.endTime }
        if active.map(\.id) != activeSubtitleCues.map(\.id) { activeSubtitleCues = active }
        if engine.sourceVideoHeight > 0 {
            let aspect =
                CGFloat(engine.sourceVideoWidth) * CGFloat(engine.sourceVideoPixelAspectRatio)
                / CGFloat(engine.sourceVideoHeight)
            if videoAspect != aspect { videoAspect = aspect }
        }
        if hasEnded {
            wantsPlayback = false
            isBoosting = false
            applyPlaybackRate()
        }
        ScreenAwake.set(idleTimerID, active: isPlaying)
        pictureInPicture.configure(owner: self)
        reportProgress(force: hasEnded)
        reportScrobble()
        nowPlaying?.update()
    }

    private static func track(_ value: TrackInfo) -> PlaybackTrack? {
        guard let id = Int32(exactly: value.id) else { return nil }
        return PlaybackTrack(id: id, name: value.name)
    }

    private func synchronizeNativeAudio(_ item: AVPlayerItem?) {
        guard let item else { return }
        if item === nativeAudioItem {
            if let group = nativeAudioGroup,
                let selected = item.currentMediaSelection.selectedMediaOption(in: group)
            {
                selectedAudio = nativeAudioOptions.first { $0.value == selected }?.key ?? -1
            }
            return
        }
        nativeAudioTask?.cancel()
        nativeAudioItem = item
        nativeAudioGroup = nil
        nativeAudioOptions = [:]
        audioTracks = []
        selectedAudio = -1
        nativeAudioTask = Task { [weak self] in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .audible), !Task.isCancelled,
                let self, !self.stopped, self.nativeAudioItem === item,
                self.engine?.videoRoute == .remoteBypass, self.engine?.currentAVPlayer?.currentItem === item
            else { return }
            self.nativeAudioGroup = group
            self.audioTracks = group.options.enumerated().compactMap { index, option in
                guard let id = Int32(exactly: index) else { return nil }
                self.nativeAudioOptions[id] = option
                return PlaybackTrack(id: id, name: option.displayName)
            }
            // The system plays this stream itself, so the engine can't pick its language.
            if let language = PlaybackLanguagePreferences.audio,
                let preferred = AVMediaSelectionGroup.mediaSelectionOptions(
                    from: group.options, filteredAndSortedAccordingToPreferredLanguages: [language]
                ).first
            {
                item.select(preferred, in: group)
            }
            self.synchronize()
        }
    }

    private func reportProgress(force: Bool) {
        guard let onProgress, let engine, loaded, !stopped, !engine.isSeeking, !engine.isLive,
            timeline.isSeekable, timeline.duration > 0, timeline.elapsed >= 5 || hasEnded
        else { return }
        if let update = progressReporter.checkpoint(
            timeline: timeline, ended: hasEnded, force: force, now: clock)
        {
            onProgress(update)
        }
    }

    private func reportScrobble(finishing: Bool = false) {
        guard let onScrobble, !stopped, !isLive else { return }
        if loaded, engine?.isSeeking != true, timeline.duration > 0 {
            let sample = TraktPlaybackSample(
                elapsed: timeline.elapsed, duration: timeline.duration,
                playing: isPlaying, buffering: isBuffering, ended: hasEnded)
            if let event = scrobbleReporter.update(sample) { onScrobble(event) }
        }
        // Closing during a seek still ends the previous valid watching session.
        if finishing, let event = scrobbleReporter.finish() { onScrobble(event) }
    }

    /// Reopens a stream that stopped mid-playback where it was, after a short wait, showing it as
    /// buffering meanwhile. Shows the failure if the stream never played, can't pick up where it
    /// was, or has used up its tries.
    private func recover() {
        guard recoveryTask == nil, !stopped, error == nil else { return }
        // A video carries on where it was; a live stream picks up wherever it is now.
        guard isLive || timeline.isSeekable, let delay = recovery.nextDelay() else {
            failPlayback()
            return
        }
        loadTask?.cancel()
        seekTask?.cancel()
        loaded = false
        isBoosting = false
        isPlaying = false
        isBuffering = true
        recoveryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self, !self.stopped else { return }
            self.recoveryTask = nil
            self.load(at: self.isLive ? 0 : self.timeline.elapsed, restoring: true)
        }
    }

    /// Fails with the engine's own reason, read before the engine is let go.
    private func failPlayback() {
        failure = PlaybackFailure(engine?.errorInfo)
        fail(failure.message)
    }

    private func fail(_ message: String) {
        guard !stopped, error == nil else { return }
        reportProgress(force: true)
        reportScrobble(finishing: true)
        error = message
        isPlaying = false
        isBuffering = false
        isBoosting = false
        wantsPlayback = false
        cancelWork()
        releaseEngine()
        ScreenAwake.set(idleTimerID, active: false)
    }

    private func observeAudioSession() {
        let center = NotificationCenter.default
        observers.append(
            center.addObserver(
                forName: AVAudioSession.didBecomeInactiveNotification, object: nil, queue: .main
            ) { [weak self] notification in
                // Another app (a call, Siri, an alarm) took the session; remember to offer resuming.
                let context =
                    notification.userInfo?[AVAudioSession.deactivationContextKey]
                    as? AVAudioSession.DeactivationContext
                let interrupted = context?.interruptionContext != nil
                Task { @MainActor in
                    guard let self, !self.stopped else { return }
                    self.resumesAfterInterruption = interrupted && (self.isPlaying || self.wantsPlayback)
                    if let lease = self.audioSessionLease { _ = PlaybackAudioOwnership.release(lease) }
                    self.audioSessionLease = nil
                    self.pause()
                }
            })
        // When the interruption ends, resume only if the system recommends it and the video was
        // playing when it began.
        observers.append(
            center.addObserver(
                forName: AVAudioSession.resumptionRecommendationNotification, object: nil, queue: .main
            ) { [weak self] notification in
                let context =
                    notification.userInfo?[AVAudioSession.resumptionContextKey]
                    as? AVAudioSession.ResumptionContext
                let recommended = context?.recommendation == .shouldResume
                Task { @MainActor in
                    guard let self, !self.stopped else { return }
                    let resume = self.resumesAfterInterruption && recommended
                    self.resumesAfterInterruption = false
                    if resume, !self.isPlaying { self.togglePlayback() }
                }
            })
        observers.append(
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) {
                [weak self] notification in
                if notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                    == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
                {
                    Task { @MainActor in self?.pause() }
                }
                // The screen's name comes with the route, which can settle after the video moves.
                Task { @MainActor in self?.updateExternalScreen() }
            })
    }
}
