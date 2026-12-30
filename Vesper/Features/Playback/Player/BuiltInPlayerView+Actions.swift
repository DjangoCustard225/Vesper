import SwiftUI
import UIKit
import VesperCore

/// Touches, showing and hiding the controls, and closing.
extension BuiltInPlayerView {
    // MARK: - Gestures

    func gestureSurface<Content: View>(_ content: Content, center: CGPoint) -> some View {
        content.contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .global) { location in
                // A tap on a control that UIKit draws, such as settings, also reaches this surface.
                guard !controlFrames.contains(where: { $0.contains(location) }) else { return }
                // With only the volume or brightness level showing, a tap puts it away and no more.
                if !controlsVisible, adjustments.showing != nil {
                    adjustments.dismiss()
                    return
                }
                // Outside an open section, a tap goes back to the player's controls.
                if section != nil {
                    open(nil)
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
        controller.error == nil && !scrubbing && !showingOptions && !showingSubDL && !showingDescription
            && section == nil
            && applicationActive && controller.pictureInPictureState == .inactive
    }

    var holdCapture: PlayerHoldCapture {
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

    var adjustmentCapture: PlayerAdjustmentCapture {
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

    // MARK: - Showing and hiding

    /// Opens a section, or goes back to the player's own controls.
    func open(_ next: PlayerSection?) {
        guard section != next else { return }
        controller.endBoost()
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { section = next }
        revealControls()
    }

    /// The settings menu opened or closed. Controls stay up while it is open.
    func optionsPresented(_ presented: Bool) {
        showingOptions = presented
        if presented {
            controller.endBoost()
            revealControls()
        } else {
            scheduleHide()
        }
    }

    func toggleControls() {
        if controlsVisible {
            hideTask?.cancel()
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { controlsVisible = false }
        } else {
            revealControls()
        }
    }

    func revealControls() {
        guard applicationActive, controller.pictureInPictureState == .inactive else { return }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { controlsVisible = true }
        scheduleHide()
    }

    func scheduleHide() {
        hideTask?.cancel()
        guard controller.isPlaying, !controller.isBuffering, !controller.isBoosting,
            !scrubbing, !showingOptions, section == nil, !voiceOver,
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

    /// At once, without fading, as the app is leaving the screen.
    func hideControls() {
        hideTask?.cancel()
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            controlsVisible = false
            section = nil
        }
    }

    // MARK: - Closing

    func close(for next: NextEpisodeNote? = nil) {
        hideTask?.cancel()
        closePlayer(next)
        // The picture and sound go on while the screen fades, rather than cutting out before it.
        Task {
            try? await Task.sleep(for: .milliseconds(180))
            controller.stop()
            adjustments.restoreBrightness()
        }
    }

    /// Closes for another episode, which opens as soon as it is found.
    func goOn(to episode: Episode) {
        request.onNextEpisode?(episode)
        close(
            for: NextEpisodeNote(show: request.title, episode: episode.label + " · " + episode.displayTitle))
    }

    func switchPlayer(_ player: VideoPlayer) {
        hideTask?.cancel()
        controller.stop()
        adjustments.restoreBrightness()
        choosePlayer(player)
    }
}
