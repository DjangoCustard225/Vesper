import SwiftUI
import VesperCore

/// The controls that come and go over the video.
extension BuiltInPlayerView {
    func controls(size: CGSize, videoCenter: CGPoint) -> some View {
        let margins = margins(size)
        return ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                topRow(size)
                Spacer(minLength: 16)
                if section == nil { timelineArea.transition(.opacity) }
                if hasSections { sectionArea(margins) }
            }
            .padding(.horizontal, margins.side)
            .padding(.top, margins.top).padding(.bottom, margins.bottom)
            if section == nil {
                PlayerTransportButtons(
                    controller: controller, isWaiting: isWaiting,
                    spacing: min(68, max(16, (size.width - margins.side * 2 - 220) / 2)),
                    pressed: revealControls
                )
                .position(videoCenter).transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height)
    }

    private func topRow(_ size: CGSize) -> some View {
        HStack(spacing: 12) {
            closeButton
            PlayerScreenButtons(controller: controller, pressed: revealControls).playbackControl()
            Spacer(minLength: 0)
            // The volume panel's place. It is drawn above, as it can also show by itself.
            Color.clear.frame(width: volumeWidth(size), height: 44)
        }
        .modifier(WindowControlsClearance())
    }

    var closeButton: some View {
        Button(action: { close() }) {
            Image(systemName: "xmark").font(.system(size: 18, weight: .semibold))
                .frame(width: 44, height: 44).contentShape(Circle())
        }
        .buttonStyle(.plain).glassEffect(.clear.interactive(), in: .circle)
        .accessibilityLabel("Close").playbackControl()
    }

    /// Full size unless the window is too narrow for it beside the other buttons.
    func volumeWidth(_ size: CGSize) -> CGFloat {
        // An iPad window's own close and resize buttons take some of the row.
        let others: CGFloat = OrientationLock.turnsFreely ? 260 : 190
        return min(PlayerVolumePanel.size.width, max(110, size.width - margins(size).side * 2 - others))
    }

    // MARK: - Timeline

    /// The timeline's touch area is taller than its bar, which leaves the gaps around it.
    private var timelineArea: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 12) {
                Spacer(minLength: 0)
                if skipTarget == nil, offersNextEpisode, let nextEpisode {
                    PlayerNextEpisodeButton(episode: nextEpisode) { goOn(to: nextEpisode) }
                        .playbackControl().transition(appearing(from: .bottomTrailing))
                }
                PlaybackSettingsMenu(menu: settings.menu, presentationChanged: optionsPresented)
                    .frame(width: 44, height: 44).playbackControl()
            }
            .animation(
                reduceMotion ? nil : .smooth(duration: 0.3), value: skipTarget == nil && offersNextEpisode)
            timeline.playbackControl()
        }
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

    private var settings: PlayerSettings {
        PlayerSettings(
            controller: controller, players: players,
            canFetchSubtitles: request.subtitleMedia != nil && !request.isLive,
            hasSubtitleKey: request.canSearchSubtitles,
            fetchSubtitles: { showingSubDL = true }, openIn: switchPlayer, changed: revealControls)
    }

    // MARK: - Sections

    /// The buttons under the timeline and, once one is chosen, its section, which lifts them up.
    private func sectionArea(_ margins: PlayerMargins) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            PlayerSectionButtons(sections: sections, selected: section) { choice in
                Haptics.play(.light)
                open(choice == section ? nil : choice)
            }
            .playbackControl()
            if let section {
                Group {
                    switch section {
                    case .info:
                        PlayerInfoSection(
                            controller: controller, name: request.title, title: title,
                            isNarrow: margins.isNarrow, height: margins.section - 18, startOver: startOver,
                            showTitle: {
                                // The details may still be on their way.
                                if let media = title?.media ?? request.subtitleMedia {
                                    leave(for: .title(media))
                                }
                            },
                            showDescription: { showingDescription = true })
                    case .episodes:
                        if let title {
                            PlayerEpisodesSection(
                                title: title, height: margins.section - 18, margin: margins.side, play: play)
                        }
                    case .cast:
                        PlayerCastSection(
                            people: extras.people, height: margins.section - 18, margin: margins.side
                        ) { tapped(.person($0)) }
                    case .related:
                        PlayerRelatedSection(
                            titles: extras.related, height: margins.section - 18, margin: margins.side
                        ) { tapped(.title($0)) }
                    }
                }
                .padding(.top, 18).frame(height: margins.section)
                .contentShape(Rectangle()).playbackControl()
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    if value.translation.height > abs(value.translation.width) { lastPull = .now }
                }
                .onEnded { value in
                    if value.translation.height > abs(value.translation.width) { lastPull = .now }
                    // Pulled down, the section goes away again.
                    let down = value.translation.height
                    if section != nil, down > 40, down > abs(value.translation.width) * 1.5 { open(nil) }
                })
    }

    /// A card in a row was tapped, rather than the section pulled down over it.
    private func tapped(_ page: AppPage) {
        guard section != nil, Date.now.timeIntervalSince(lastPull) > 0.4 else { return }
        leave(for: page)
    }

    /// The video's place is saved as it closes, so it can be picked up again.
    private func leave(for page: AppPage) {
        Haptics.play(.light)
        request.onShowPage?(page)
        close()
    }

    private func startOver() {
        Haptics.play(.light)
        // A finished video opens again from the start by itself.
        if !controller.hasEnded { controller.seek(fraction: 0) }
        if !controller.isPlaying { controller.togglePlayback() }
        open(nil)
    }

    private func play(_ episode: Episode) {
        guard section == .episodes, Date.now.timeIntervalSince(lastPull) > 0.4 else { return }
        guard episode.id != title?.episode?.id else {
            open(nil)
            return
        }
        Haptics.play(.light)
        goOn(to: episode)
    }

    // MARK: - Keyboard

    /// Hardware keyboard controls, present whether or not the on-screen controls are showing:
    /// Space plays or pauses, and the arrow keys skip 10 seconds,
    /// and Escape closes the player.
    var keyboardShortcuts: some View {
        Group {
            Button("Play or Pause") {
                controller.togglePlayback()
                revealControls()
            }.keyboardShortcut(.space, modifiers: [])
            Button("Back 10 Seconds") { controller.skip(seconds: -10) }
                .keyboardShortcut(.leftArrow, modifiers: []).disabled(!controller.isSeekable)
            Button("Forward 10 Seconds") { controller.skip(seconds: 10) }
                .keyboardShortcut(.rightArrow, modifiers: []).disabled(!controller.isSeekable)
            Button("Close") { if section == nil { close() } else { open(nil) } }.keyboardShortcut(
                .escape, modifiers: [])
        }
        .opacity(0).allowsHitTesting(false).accessibilityHidden(true)
    }
}
