import SwiftUI
import UIKit
import VesperCore

struct BuiltInPlayerView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    let request: PlaybackRequest
    let gesturePreferences: PlayerGesturePreferences
    var players: [VideoPlayer]
    let closePlayer: () -> Void
    let choosePlayer: (VideoPlayer) -> Void
    @State private var showingSubDL = false
    @State private var controller: AetherPlaybackController
    @State private var controlsVisible = true
    @State private var applicationActive = UIApplication.shared.applicationState == .active
    @State private var scrubbing = false
    @State private var scrubFraction: Double = 0
    @State private var hideTask: Task<Void, Never>?
    @State private var showingOptions = false
    @State private var interactionID = 0
    @State private var controlFrames: [CGRect] = []
    @State private var adjustments = PlayerSystemAdjustments()
    @State private var nextEpisode: Episode?
    @State private var intro = IntroSkipController()
    private var introLookupID: String { request.id.uuidString + ":" + String(request.introSkippingEnabled()) }

    // These are derived from the playback clock in PlaybackMilestoneWatcher, so the player body
    // redraws only when they change, not on every clock tick.
    @State private var skipTarget: SegmentSkip?
    @State private var offersNextEpisode = false
    @State private var postCreditsAhead = false

    private var introSkipAllowed: Bool {
        request.introSkippingEnabled() && !request.isLive && applicationActive
            && controller.pictureInPictureState == .inactive
            && !scrubbing && !showingOptions && controller.error == nil && !controller.hasEnded
    }

    init(
        request: PlaybackRequest, gesturePreferences: PlayerGesturePreferences, players: [VideoPlayer],
        closePlayer: @escaping () -> Void, choosePlayer: @escaping (VideoPlayer) -> Void,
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
                reopen: request.reopen,
                onProgress: request.onProgress, onScrobble: request.onScrobble,
                restorePresentation: restorePresentation))
    }

    var body: some View {
        GeometryReader { geometry in
            let videoSize = CGSize(
                width: geometry.size.width + geometry.safeAreaInsets.leading
                    + geometry.safeAreaInsets.trailing,
                height: geometry.size.height + geometry.safeAreaInsets.top + geometry.safeAreaInsets.bottom)
            let videoCenter = CGPoint(
                x: videoSize.width / 2 - geometry.safeAreaInsets.leading,
                y: videoSize.height / 2 - geometry.safeAreaInsets.top)
            gestureSurface(
                playerCanvas(
                    size: geometry.size, videoCenter: videoCenter,
                    bottomInset: geometry.safeAreaInsets.bottom
                ),
                center: CGPoint(x: videoSize.width / 2, y: videoSize.height / 2)
            )
            .background {
                PlaybackMilestoneWatcher(
                    controller: controller,
                    chapters: request.introSkippingEnabled() && !request.isLive ? controller.chapters : [],
                    isMovie: request.subtitleMedia?.type == "movie",
                    timings: request.isLive ? nil : intro.segments, skipAllowed: introSkipAllowed,
                    upNextAvailable: nextEpisode != nil && request.onNextEpisode != nil
                        && !request.isLive,
                    skipTarget: $skipTarget, offersNextEpisode: $offersNextEpisode,
                    postCreditsAhead: $postCreditsAhead)
            }
            .accessibilityAction(named: "Show or hide playback controls") { toggleControls() }
            .background { keyboardShortcuts }
            .onPreferenceChange(PlaybackControlFrames.self) { controlFrames = $0 }
            .onChange(of: videoSize) { _, _ in controller.endBoost() }
        }
        .foregroundStyle(.white).tint(.white).preferredColorScheme(.dark)
        .statusBarHidden().persistentSystemOverlays(.hidden)
        .onChange(of: controller.isPlaying) { _, _ in scheduleHide() }
        .onChange(of: controller.isBuffering) { _, _ in scheduleHide() }
        .onChange(of: controller.isBoosting) { _, _ in scheduleHide() }
        .onChange(of: controller.pictureInPictureState) { _, state in
            if state != .inactive { hideControls() } else if applicationActive { revealControls() }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: controller.isBoosting) {
            wasBoosting, isBoosting in
            !wasBoosting && isBoosting
        }
        .onChange(of: controller.error != nil) { _, failed in if failed { Haptics.play(.error) } }
        .onChange(of: controller.hasEnded) { _, ended in if ended { revealControls() } }
        .onChange(of: offersNextEpisode) { _, offered in if offered { revealControls() } }
        .task(id: request.id) {
            guard !request.isLive, let load = request.loadUpNext else { return }
            do {
                let next = try await load()
                guard !Task.isCancelled else { return }
                nextEpisode = next
            } catch {
                // Episode discovery is optional and must never interrupt current playback.
            }
        }
        .task(id: introLookupID) {
            guard request.introSkippingEnabled(), !request.isLive else {
                intro.cancel()
                return
            }
            await intro.load(request.loadSegments)
        }
        .onChange(of: controller.error) { _, error in if error != nil { adjustments.restoreBrightness() } }
        .onAppear {
            applicationActive = UIApplication.shared.applicationState == .active
            if applicationActive { revealControls() }
            ExternalDisplay.shared.show(controller)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) {
            _ in
            applicationActive = false
            prepareForBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) {
            _ in
            applicationActive = false
            prepareForBackground()
            controller.enteredBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) {
            _ in
            applicationActive = true
            controller.enteredForeground()
            revealControls()
        }
        .onChange(of: voiceOver) { _, _ in scheduleHide() }
        .sheet(isPresented: $showingSubDL) {
            if let media = request.subtitleMedia {
                SubDLSearchView(media: media, videoID: request.subtitleVideoID) { url, result in
                    controller.addSubtitle(url: url, name: result.name, language: result.language)
                }
            }
        }
        .onDisappear {
            intro.cancel()
            hideTask?.cancel()
            ExternalDisplay.shared.hide(controller)
            controller.stop()
            adjustments.restoreBrightness()
        }
    }

    private func prepareForBackground() {
        controller.endBoost()
        adjustments.restoreBrightness()
        if scrubbing {
            controller.seek(fraction: scrubFraction)
            scrubbing = false
        }
        hideControls()
    }

    private func hideControls() {
        hideTask?.cancel()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) { controlsVisible = false }
    }

    private func playerCanvas(
        size: CGSize, videoCenter: CGPoint, bottomInset: CGFloat
    ) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // Keep the system volume slider mounted at a usable size behind the video.
            SystemVolumeAttachment(adjustments: adjustments)
                .frame(width: 160, height: 20)
                .allowsHitTesting(false).accessibilityHidden(true)
            adjustmentCapture.frame(width: 1, height: 1)
                .allowsHitTesting(false).accessibilityHidden(true)
            holdCapture.frame(width: 1, height: 1)
                .allowsHitTesting(false).accessibilityHidden(true)
            // Subtitles never move for the controls. A tall window always keeps them just clear of the
            // timeline and title. A phone on its side has no room for that, so there they sit at the
            // bottom and fade while the controls cover them.
            let covered = bottomInset + 134
            AetherVideoSurface(
                controller: controller,
                controlsHeight: controlsVisible && controller.error == nil ? covered : 0,
                subtitleBottom: size.height > 500 ? covered : 28
            ).ignoresSafeArea()
                .allowsHitTesting(false).accessibilityHidden(true)
            if let screen = controller.externalScreen, controller.error == nil {
                // The video is on a TV or display, so this screen says where, under the controls.
                VStack(spacing: 10) {
                    Image(systemName: "tv").font(.system(size: 44, weight: .light))
                    Text("Playing on \(screen)").font(.headline)
                }
                .foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center).padding(24)
                .allowsHitTesting(false).transition(.opacity)
            }
            if controlsVisible, controller.error == nil {
                Color.black.opacity(0.2).ignoresSafeArea().allowsHitTesting(false)
                    .transition(.opacity)
            }
            if let error = controller.error {
                failure(error).padding(24).playbackControl()
            } else if controlsVisible {
                controls(size: size, videoCenter: videoCenter).transition(.opacity)
            }
            if let skipTarget {
                VStack {
                    Spacer()
                    HStack {
                        Button {
                            Haptics.play(.medium)
                            controller.endBoost()
                            controller.seek(fraction: skipTarget.fraction)
                            revealControls()
                        } label: {
                            Label(
                                skipTarget.kind == .recap ? "Skip Recap" : "Skip Intro",
                                systemImage: "forward.end.fill"
                            )
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 12)
                        }.buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule)
                            .playbackControl()
                        Spacer()
                    }
                }.padding(.horizontal, 24).padding(.bottom, controlsVisible ? 134 : 76)
            } else if postCreditsAhead, controller.error == nil, !controller.hasEnded {
                // A movie with a scene after the credits: a quiet note, so nobody leaves too early.
                VStack {
                    Spacer()
                    HStack {
                        Label("Scene after the credits", systemImage: "popcorn")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 16).padding(.vertical, 12)
                            .glassEffect(.regular, in: .capsule)
                        Spacer()
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, controlsVisible ? 134 : 76)
                .allowsHitTesting(false).transition(.opacity)
            }
            if controller.error == nil {
                PlayerVolumePanel(
                    adjustments: adjustments, controlsVisible: controlsVisible, width: volumeWidth(size)
                ) { held in
                    if held { hideTask?.cancel() } else { scheduleHide() }
                }
                .playbackControl()
                .padding(.top, 12).padding(.trailing, horizontalInset(size))
                .frame(width: size.width, height: size.height, alignment: .topTrailing)
                PlayerBrightnessIndicator(adjustments: adjustments)
                    .padding(.top, controlsVisible && isNarrow(size) ? 68 : 16)
                    .frame(width: size.width, height: size.height, alignment: .top)
            }
            if controller.isBoosting {
                VStack {
                    Text("2×").font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)
                    Spacer()
                }.padding(.top, 72).allowsHitTesting(false)
            }
        }
    }

    private func gestureSurface<Content: View>(_ content: Content, center: CGPoint) -> some View {
        content.contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .global) { location in
                // A tap on a control that UIKit draws, such as settings, also reaches this surface.
                guard !controlFrames.contains(where: { $0.contains(location) }) else { return }
                // With only the volume or brightness level showing, a tap puts it away and no more.
                if !controlsVisible, adjustments.showing != nil {
                    adjustments.dismiss()
                    return
                }
                // The middle of the screen plays and pauses, whether or not the button there is showing.
                if hypot(location.x - center.x, location.y - center.y) <= 80,
                    controller.canAcceptRemoteCommands, controller.pictureInPictureState == .inactive
                {
                    Haptics.play(.light)
                    controller.togglePlayback()
                    revealControls()
                } else {
                    toggleControls()
                }
            }
    }

    private var gesturesEnabled: Bool {
        controller.error == nil && !scrubbing && !showingOptions && !showingSubDL
            && applicationActive && controller.pictureInPictureState == .inactive
    }

    private var holdCapture: PlayerHoldCapture {
        PlayerHoldCapture(
            enabled: gesturePreferences.holdFor2x && gesturesEnabled,
            excludedFrames: controlFrames
        ) { held in
            if held, !scrubbing, !showingOptions,
                UIApplication.shared.applicationState == .active
            {
                controller.beginBoost()
            } else {
                controller.endBoost()
            }
        }
    }

    private var adjustmentCapture: PlayerAdjustmentCapture {
        PlayerAdjustmentCapture(
            brightnessEnabled: gesturePreferences.brightnessSwipe && gesturesEnabled
                && !controller.isBoosting,
            volumeEnabled: gesturePreferences.volumeSwipe && gesturesEnabled && !controller.isBoosting,
            excludedFrames: controlFrames,
            began: { side in
                guard !controller.isBoosting else { return }
                adjustments.begin(side)
                hideTask?.cancel()
            },
            changed: { side, fraction in
                guard !controller.isBoosting else { return }
                adjustments.adjust(side, fraction: fraction)
            },
            ended: {
                adjustments.end()
                scheduleHide()
            })
    }

    /// Too narrow for anything between the buttons at the top, such as a small iPad window.
    private func isNarrow(_ size: CGSize) -> Bool { size.width < 620 }

    private func horizontalInset(_ size: CGSize) -> CGFloat { size.width > size.height ? 10 : 16 }

    /// Full size unless the window is too narrow for it beside the other buttons.
    private func volumeWidth(_ size: CGSize) -> CGFloat {
        min(PlayerVolumePanel.size.width, max(110, size.width - horizontalInset(size) * 2 - 190))
    }

    /// Fill the screen and Picture in Picture, together in one pill as in the system player.
    private var screenButtons: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.play(.light)
                controller.setFill(!controller.fillsScreen)
                revealControls()
            } label: {
                Image(systemName: controller.fillsScreen ? "arrow.down.right.and.arrow.up.left" : "crop")
                    .font(.system(size: 18, weight: .medium)).contentTransition(.symbolEffect(.replace))
                    .frame(width: 55, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityLabel(controller.fillsScreen ? "Fit Video" : "Fill Screen")
            if NativePictureInPicture.isSupported {
                Button {
                    Haptics.play(.light)
                    controller.pictureInPicture.leaveForHomeScreen()
                } label: {
                    Image(systemName: "pip.enter").font(.system(size: 18, weight: .medium))
                        .frame(width: 55, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Picture in Picture")
                .disabled(controller.externalScreen != nil).opacity(
                    controller.externalScreen == nil ? 1 : 0.35)
            }
        }
        .glassEffect(.clear.interactive(), in: .capsule)
    }

    /// The episode over the show's name, or just the film's, at the start of the timeline.
    private var titles: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let subtitle = request.subtitle {
                Text(subtitle).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            }
            Text(request.title).font(.title2.bold())
        }
        .lineLimit(1).shadow(color: .black.opacity(0.6), radius: 8)
        .accessibilityElement(children: .combine)
    }

    private func controls(size: CGSize, videoCenter: CGPoint) -> some View {
        let horizontalInset = horizontalInset(size)
        let transportSpacing = min(68, max(16, (size.width - horizontalInset * 2 - 220) / 2))
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    glassButton("Close", symbol: "xmark") { close() }.playbackControl()
                    screenButtons.playbackControl()
                    Spacer(minLength: 0)
                    // The volume panel's place. It is drawn above, as it can also show by itself.
                    Color.clear.frame(width: volumeWidth(size), height: 44)
                }
                Spacer(minLength: 16)
                VStack(spacing: 12) {
                    HStack(alignment: .bottom, spacing: 12) {
                        titles.padding(.leading, 16)
                        Spacer(minLength: 0)
                        if skipTarget == nil, offersNextEpisode, let nextEpisode {
                            upNextButton(nextEpisode).playbackControl().layoutPriority(1)
                        }
                        PlaybackSettingsMenu(menu: settings.menu, presentationChanged: optionsPresented)
                            .frame(width: 44, height: 44).playbackControl()
                    }
                    timeline.playbackControl()
                }
            }
            .padding(.horizontal, horizontalInset)
            .padding(.top, 12).padding(.bottom, 20)
            HStack(spacing: transportSpacing) {
                transportButton(
                    "Back 10 seconds", symbol: "gobackward.10", enabled: controller.isSeekable
                ) {
                    Haptics.play(.light)
                    controller.skip(seconds: -10)
                }
                Button {
                    Haptics.play(.light)
                    controller.togglePlayback()
                    revealControls()
                } label: {
                    Image(
                        systemName: controller.hasEnded
                            ? "arrow.counterclockwise" : controller.isPlaying ? "pause.fill" : "play.fill"
                    )
                    .font(.system(size: 42, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .offset(x: !controller.isPlaying && !controller.hasEnded ? 3 : 0)
                    .frame(width: 92, height: 92).contentShape(Circle())
                }.buttonStyle(.plain).glassEffect(.clear.interactive(), in: .circle)
                    .accessibilityLabel(
                        controller.hasEnded ? "Replay" : controller.isPlaying ? "Pause" : "Play"
                    )
                    .playbackControl()
                transportButton(
                    "Forward 10 seconds", symbol: "goforward.10", enabled: controller.isSeekable
                ) {
                    Haptics.play(.light)
                    controller.skip(seconds: 10)
                }
            }.position(videoCenter)
        }
        .frame(width: size.width, height: size.height)
    }

    private func upNextButton(_ episode: Episode) -> some View {
        Button {
            request.onNextEpisode?(episode)
            close()
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Label("Up Next", systemImage: "play.rectangle.on.rectangle")
                    .font(.subheadline.weight(.semibold))
                Text(episode.label + " · " + episode.displayTitle)
                    .font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(maxWidth: 280, alignment: .leading)
        }.buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 18))
            .accessibilityLabel("Up Next, \(episode.label), \(episode.displayTitle)")
            .accessibilityHint("Choose a stream for this episode")
    }

    private var timeline: some View {
        PlayerTimelineBar(
            controller: controller, scrubbing: scrubbing, scrubFraction: scrubFraction,
            onScrub: { fraction in
                controller.endBoost()
                scrubbing = true
                scrubFraction = fraction
                interactionID += 1
                revealControls()
            },
            onCommit: { fraction in
                controller.seek(fraction: fraction)
                scrubbing = false
                revealControls()
            },
            onAdjust: { seconds in
                controller.skip(seconds: seconds)
                revealControls()
            })
    }

    /// Hardware keyboard controls, present whether or not the on-screen controls are showing:
    /// Space plays or pauses, and the arrow keys skip 10 seconds.
    private var keyboardShortcuts: some View {
        Group {
            Button("Play or Pause") {
                controller.togglePlayback()
                revealControls()
            }.keyboardShortcut(.space, modifiers: [])
            Button("Back 10 Seconds") { controller.skip(seconds: -10) }
                .keyboardShortcut(.leftArrow, modifiers: []).disabled(!controller.isSeekable)
            Button("Forward 10 Seconds") { controller.skip(seconds: 10) }
                .keyboardShortcut(.rightArrow, modifiers: []).disabled(!controller.isSeekable)
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }

    private var settings: PlayerSettings {
        PlayerSettings(
            controller: controller, players: players,
            canFetchSubtitles: request.subtitleMedia != nil && !request.isLive,
            fetchSubtitles: { showingSubDL = true }, openIn: switchPlayer, changed: revealControls)
    }

    private func failure(_ message: String) -> some View {
        VStack(spacing: 20) {
            Image(systemName: "play.slash").font(.largeTitle)
            Text("Unable to play").font(.title2.bold())
            Text(message).font(.body).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Try again") {
                // Reopen here, where it was; only if the player can't is it started over.
                if controller.retry() { revealControls() } else { switchPlayer(.aether) }
            }.buttonStyle(.glassProminent).foregroundStyle(.black)
            if players.contains(where: { !$0.isInternal }) {
                Menu("Open in another player") {
                    ForEach(players.filter { !$0.isInternal }) { player in
                        Button("Open in \(player.title)") { switchPlayer(player) }
                    }
                }.buttonStyle(.glass)
            }
            Button("Choose another source") {
                request.onChooseSource?()
                close()
            }.buttonStyle(.glass)
        }.padding(28).frame(maxWidth: 480)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 32))
    }

    private func glassButton(
        _ title: String, symbol: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44).contentShape(Circle())
        }.buttonStyle(.plain).glassEffect(.clear.interactive(), in: .circle).accessibilityLabel(title)
    }

    private func transportButton(_ title: String, symbol: String, enabled: Bool, action: @escaping () -> Void)
        -> some View
    {
        Button {
            action()
            revealControls()
        } label: {
            Image(systemName: symbol).font(.system(size: 31, weight: .medium))
                .frame(width: 64, height: 64).contentShape(Circle())
        }.buttonStyle(.plain).glassEffect(.clear.interactive(), in: .circle)
            .disabled(!enabled).opacity(enabled ? 1 : 0.35).accessibilityLabel(title)
            .playbackControl()
    }

    /// The settings menu opened or closed. Controls stay up while it is open.
    private func optionsPresented(_ presented: Bool) {
        showingOptions = presented
        if presented {
            controller.endBoost()
            revealControls()
        } else {
            scheduleHide()
        }
    }

    private func toggleControls() {
        if controlsVisible {
            hideTask?.cancel()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { controlsVisible = false }
        } else {
            revealControls()
        }
    }

    private func revealControls() {
        guard applicationActive, controller.pictureInPictureState == .inactive else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { controlsVisible = true }
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard controller.isPlaying, !controller.isBuffering, !controller.isBoosting,
            !scrubbing, !showingOptions, !voiceOver,
            applicationActive, controller.pictureInPictureState == .inactive
        else { return }
        let interaction = interactionID
        hideTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, !scrubbing,
                !controller.isBoosting, interaction == interactionID
            else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { controlsVisible = false }
        }
    }

    private func close() {
        hideTask?.cancel()
        controller.stop()
        adjustments.restoreBrightness()
        closePlayer()
    }

    private func switchPlayer(_ player: VideoPlayer) {
        hideTask?.cancel()
        controller.stop()
        adjustments.restoreBrightness()
        choosePlayer(player)
    }
}
