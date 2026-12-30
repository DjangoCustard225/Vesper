import SwiftUI
import VesperCore

/// Back 10 seconds, play or pause, and forward 10 seconds, in the middle of the video.
struct PlayerTransportButtons: View {
    let controller: AetherPlaybackController
    /// The video is taking a while, which the play button says in place of its symbol.
    let isWaiting: Bool
    let spacing: CGFloat
    /// Any of them was pressed, so the controls stay up.
    let pressed: () -> Void

    var body: some View {
        HStack(spacing: spacing) {
            skipButton("Back 10 seconds", symbol: "gobackward.10", seconds: -10)
            playButton
            skipButton("Forward 10 seconds", symbol: "goforward.10", seconds: 10)
        }
    }

    private var playButton: some View {
        Button {
            Haptics.play(.light)
            controller.togglePlayback()
            pressed()
        } label: {
            Image(
                systemName: controller.hasEnded
                    ? "arrow.counterclockwise" : controller.isPlaying ? "pause.fill" : "play.fill"
            )
            .font(.system(size: 42, weight: .semibold))
            .contentTransition(.symbolEffect(.replace))
            // A triangle looks off to the left when it is centred exactly.
            .offset(x: !controller.isPlaying && !controller.hasEnded ? 3 : 0)
            .opacity(isWaiting ? 0 : 1)
            .overlay { if isWaiting { ProgressView().controlSize(.large).transition(.opacity) } }
            .frame(width: 92, height: 92).contentShape(Circle())
        }
        .buttonStyle(.plain).glassEffect(.clear.interactive(), in: .circle)
        .accessibilityLabel(controller.hasEnded ? "Replay" : controller.isPlaying ? "Pause" : "Play")
        .accessibilityValue(isWaiting ? "Loading" : "")
        .playbackControl()
    }

    private func skipButton(_ title: String, symbol: String, seconds: Double) -> some View {
        Button {
            Haptics.play(.light)
            controller.skip(seconds: seconds)
            pressed()
        } label: {
            Image(systemName: symbol).font(.system(size: 31, weight: .medium))
                .frame(width: 64, height: 64).contentShape(Circle())
        }
        .buttonStyle(.plain).glassEffect(.clear.interactive(), in: .circle)
        .disabled(!controller.isSeekable).opacity(controller.isSeekable ? 1 : 0.35)
        .accessibilityLabel(title).playbackControl()
    }
}

/// Fill the screen and Picture in Picture, together in one pill as in the system player.
struct PlayerScreenButtons: View {
    let controller: AetherPlaybackController
    let pressed: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button {
                Haptics.play(.light)
                controller.setFill(!controller.fillsScreen)
                pressed()
            } label: {
                icon(controller.fillsScreen ? "arrow.down.right.and.arrow.up.left" : "crop")
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain).accessibilityLabel(controller.fillsScreen ? "Fit Video" : "Fill Screen")
            if NativePictureInPicture.isSupported {
                let isAvailable = controller.externalScreen == nil
                Button {
                    Haptics.play(.light)
                    controller.pictureInPicture.leaveForHomeScreen()
                } label: {
                    icon("pip.enter")
                }
                .buttonStyle(.plain).accessibilityLabel("Picture in Picture")
                .disabled(!isAvailable).opacity(isAvailable ? 1 : 0.35)
            }
        }
        .glassEffect(.clear.interactive(), in: .capsule)
    }

    private func icon(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 18, weight: .medium))
            .frame(width: 55, height: 44).contentShape(Rectangle())
    }
}

/// One line, as tall as the settings button beside it, so it stays clear of the play button. The
/// episode's name is under Episodes, and VoiceOver reads it here.
struct PlayerNextEpisodeButton: View {
    let episode: Episode
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "forward.end.fill").font(.system(size: 13, weight: .semibold))
                Text("Next Episode").font(.system(size: 15, weight: .semibold)).fixedSize()
            }
            .padding(.horizontal, 16).frame(height: 44).contentShape(.capsule)
        }
        .buttonStyle(.plain).glassEffect(.clear.interactive(), in: .capsule)
        .accessibilityLabel("Next Episode, \(episode.label), \(episode.displayTitle)")
        .accessibilityHint("Chooses a source for this episode")
    }
}

/// Moves a row at the top clear of the close and resize buttons an iPad window has in that corner.
struct WindowControlsClearance: ViewModifier {
    func body(content: Content) -> some View {
        if OrientationLock.turnsFreely {
            content.containerCornerOffset(.leading, sizeToFit: true)
        } else {
            content
        }
    }
}
