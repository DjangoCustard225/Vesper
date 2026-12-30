import SwiftUI
import UIKit
import VesperCore

/// The player's screen. This file holds what it keeps track of and what it reacts to; the rest is in:
///
/// - `BuiltInPlayerView+Layers.swift`: the video and what lies over it, back to front.
/// - `BuiltInPlayerView+Controls.swift`: the buttons, timeline and sections.
/// - `BuiltInPlayerView+Actions.swift`: gestures, showing and hiding the controls, and closing.
///
/// Playback itself is `AetherPlaybackController`'s.
struct BuiltInPlayerView: View {
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) var voiceOver
    let request: PlaybackRequest
    let gesturePreferences: PlayerGesturePreferences
    var players: [VideoPlayer]
    /// With the episode to go on to, if one was chosen.
    let closePlayer: (NextEpisodeNote?) -> Void
    let choosePlayer: (VideoPlayer) -> Void
    @State var showingSubDL = false
    @State var controller: AetherPlaybackController
    @State var controlsVisible = true
    @State var applicationActive = UIApplication.shared.applicationState == .active
    @State var scrubbing = false
    @State var scrubFraction: Double = 0
    @State var hideTask: Task<Void, Never>?
    @State var showingOptions = false
    @State var interactionID = 0
    @State var controlFrames: [CGRect] = []
    @State var adjustments = PlayerSystemAdjustments()
    @State var nextEpisode: Episode?
    /// What is playing, for the sections, and the one that is open over the video.
    @State var title: PlaybackTitle?
    @State var extras = PlaybackExtras()
    @State var showingDescription = false
    @State var section: PlayerSection?
    /// When a section was last being pulled down, as letting go over an episode mustn't play it.
    @State var lastPull = Date.distantPast
    @State var intro = IntroSkipController()
    private var introLookupID: String { request.id.uuidString + ":" + String(request.introSkippingEnabled()) }

    // These are derived from the playback clock in PlaybackMilestoneWatcher, so the player body
    // redraws only when they change, not on every clock tick.
    @State var skipTarget: SegmentSkip?
    @State var offersNextEpisode = false
    /// The video has been loading for long enough to say so.
    @State var isWaiting = false
    @State var postCreditsAhead = false

    private var introSkipAllowed: Bool {
        request.introSkippingEnabled() && !request.isLive && applicationActive
            && controller.pictureInPictureState == .inactive
            && !scrubbing && !showingOptions && section == nil && controller.error == nil
            && !controller.hasEnded
    }

    var hasSections: Bool { request.loadTitle != nil && !request.isLive }

    /// Each only once it has something to show, and Episodes more than the one playing.
    var sections: [PlayerSection] {
        guard hasSections else { return [] }
        var sections = [PlayerSection.info]
        if (title?.episodes.count ?? 0) > 1 { sections.append(.episodes) }
        if !extras.people.isEmpty { sections.append(.cast) }
        if !extras.related.isEmpty { sections.append(.related) }
        return sections
    }

    func margins(_ size: CGSize) -> PlayerMargins { PlayerMargins(size, hasSections: hasSections) }

    init(
        request: PlaybackRequest, gesturePreferences: PlayerGesturePreferences, players: [VideoPlayer],
        closePlayer: @escaping (NextEpisodeNote?) -> Void, choosePlayer: @escaping (VideoPlayer) -> Void,
        restorePresentation: @escaping PlaybackRestoration
    ) {
        self.request = request
        self.gesturePreferences = gesturePreferences
        self.players = players
        self.closePlayer = closePlayer
        self.choosePlayer = choosePlayer
        _controller = State(
            initialValue: AetherPlaybackController(
                url: request.url, resumeSeconds: request.resumeSeconds, isLive: request.isLive,
                mediaInfo: PlaybackMediaInfo(
                    title: request.title, subtitle: request.subtitle, artworkURL: request.artworkURL),
                media: request.subtitleMedia,
                reopen: request.reopen,
                onProgress: request.onProgress, onScrobble: request.onScrobble,
                restorePresentation: restorePresentation))
    }

    var body: some View {
        reactions(to: screen)
            .task(id: request.id) { await loadNextEpisode() }
            .task(id: request.id) { await loadTitle() }
            .task(id: introLookupID) { await loadIntro() }
            .task(id: controller.isBuffering && !controller.hasEnded) { await noteWaiting() }
            .modifier(AppActivity(changed: appActivityChanged))
            .sheet(isPresented: $showingSubDL) {
                if let media = request.subtitleMedia {
                    SubDLSearchView(media: media, videoID: request.subtitleVideoID) { url, result in
                        controller.addSubtitle(url: url, name: result.name, language: result.language)
                    }
                }
            }
            .sheet(isPresented: $showingDescription) {
                AboutDescriptionView(
                    title: title?.episode?.displayTitle ?? title?.media.name ?? request.title,
                    facts: title?.facts, description: title?.description ?? "")
            }
            .onAppear {
                applicationActive = UIApplication.shared.applicationState == .active
                if applicationActive { revealControls() }
                ExternalDisplay.shared.show(controller)
                ArtworkPipeline.shared.keepRecent()
            }
            .onDisappear {
                intro.cancel()
                hideTask?.cancel()
                ExternalDisplay.shared.hide(controller)
                controller.stop()
                adjustments.restoreBrightness()
            }
    }

    private var screen: some View {
        GeometryReader { geometry in
            let insets = geometry.safeAreaInsets
            // The video fills the whole screen, while the controls keep to the safe area.
            let videoSize = CGSize(
                width: geometry.size.width + insets.leading + insets.trailing,
                height: geometry.size.height + insets.top + insets.bottom)
            let screenCenter = CGPoint(x: videoSize.width / 2, y: videoSize.height / 2)
            let videoCenter = CGPoint(x: screenCenter.x - insets.leading, y: screenCenter.y - insets.top)
            gestureSurface(
                layers(size: geometry.size, videoCenter: videoCenter, bottomInset: insets.bottom),
                center: screenCenter
            )
            .background { milestones }
            .accessibilityAction(named: "Show or hide playback controls") { toggleControls() }
            .background { keyboardShortcuts }
            .onPreferenceChange(PlaybackControlFrames.self) { controlFrames = $0 }
            .onChange(of: videoSize) { _, _ in controller.endBoost() }
        }
        .foregroundStyle(.white).tint(.white).preferredColorScheme(.dark)
        .statusBarHidden().persistentSystemOverlays(.hidden)
    }

    /// What the controls do as playback changes.
    private func reactions(to screen: some View) -> some View {
        screen
            .onChange(of: controller.isPlaying) { _, _ in scheduleHide() }
            .onChange(of: controller.isBuffering) { _, _ in scheduleHide() }
            .onChange(of: controller.isBoosting) { _, _ in scheduleHide() }
            .onChange(of: voiceOver) { _, _ in scheduleHide() }
            .onChange(of: controller.pictureInPictureState) { _, state in
                if state != .inactive { hideControls() } else if applicationActive { revealControls() }
            }
            .onChange(of: controller.hasEnded) { _, ended in if ended { revealControls() } }
            .onChange(of: offersNextEpisode) { _, offered in if offered { revealControls() } }
            .onChange(of: controller.error) { old, error in
                guard error != nil else { return }
                adjustments.restoreBrightness()
                if old == nil { Haptics.play(.error) }
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: controller.isBoosting) {
                wasBoosting, isBoosting in
                !wasBoosting && isBoosting
            }
    }

    /// Follows the playback clock and says when an intro, the credits or the next episode comes up.
    private var milestones: some View {
        PlaybackMilestoneWatcher(
            controller: controller,
            chapters: request.introSkippingEnabled() && !request.isLive ? controller.chapters : [],
            isMovie: request.subtitleMedia?.type == "movie",
            timings: request.isLive ? nil : intro.segments, skipAllowed: introSkipAllowed,
            upNextAvailable: nextEpisode != nil && request.onNextEpisode != nil && !request.isLive,
            skipTarget: $skipTarget, offersNextEpisode: $offersNextEpisode,
            postCreditsAhead: $postCreditsAhead)
    }

    // MARK: - Loading

    private func loadNextEpisode() async {
        guard !request.isLive, let load = request.loadUpNext else { return }
        // Optional, so a failure is no reason to interrupt the video.
        guard let next = try? await load(), !Task.isCancelled else { return }
        nextEpisode = next
    }

    private func loadTitle() async {
        guard hasSections, let found = await request.loadTitle?(), !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { title = found }
        guard let more = await request.loadExtras?(), !Task.isCancelled else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { extras = more }
    }

    /// A short wait, as after a jump, isn't worth a sign that comes and goes.
    private func noteWaiting() async {
        let isLoading = controller.isBuffering && !controller.hasEnded
        if isLoading { try? await Task.sleep(for: .milliseconds(500)) }
        guard !Task.isCancelled, isWaiting != isLoading else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { isWaiting = isLoading }
    }

    private func loadIntro() async {
        guard request.introSkippingEnabled(), !request.isLive else {
            intro.cancel()
            return
        }
        await intro.load(request.loadSegments)
    }

    // MARK: - Leaving and coming back to the app

    private func appActivityChanged(_ activity: AppActivity.Change) {
        switch activity {
        case .resignedActive:
            applicationActive = false
            prepareForBackground()
        case .enteredBackground:
            applicationActive = false
            prepareForBackground()
            controller.enteredBackground()
        case .becameActive:
            applicationActive = true
            controller.enteredForeground()
            adjustments.returnToScreen()
            revealControls()
        }
    }

    private func prepareForBackground() {
        controller.endBoost()
        adjustments.leaveScreen()
        if scrubbing {
            controller.seek(fraction: scrubFraction)
            scrubbing = false
        }
        hideControls()
    }
}

/// Reports the app leaving the screen and coming back.
private struct AppActivity: ViewModifier {
    enum Change { case resignedActive, enteredBackground, becameActive }
    let changed: (Change) -> Void

    func body(content: Content) -> some View {
        content
            .onReceive(Self.posted(UIApplication.willResignActiveNotification)) { _ in
                changed(.resignedActive)
            }
            .onReceive(Self.posted(UIApplication.didEnterBackgroundNotification)) { _ in
                changed(.enteredBackground)
            }
            .onReceive(Self.posted(UIApplication.didBecomeActiveNotification)) { _ in
                changed(.becameActive)
            }
    }

    private static func posted(_ name: Notification.Name) -> NotificationCenter.Publisher {
        NotificationCenter.default.publisher(for: name)
    }
}
