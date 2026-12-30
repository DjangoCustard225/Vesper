import SwiftUI
import VesperCore

/// Elapsed time, scrubber and remaining time, laid straight over the video as in the Apple TV app.
/// Kept separate so the clock redraws only the bar.
struct PlayerTimelineBar: View {
    /// Its touch area, which is taller than the bar in its middle.
    nonisolated static let height: CGFloat = 44
    let controller: AetherPlaybackController
    let scrubbing: Bool
    let scrubFraction: Double
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void
    let onAdjust: (Double) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 9) {
            Text(timeLabel(displayedElapsed)).fixedSize()
                .accessibilityHidden(true)
            PlayerScrubber(
                progress: scrubbing ? scrubFraction : controller.timeline.progress,
                isEnabled: controller.timeline.isSeekable, isEditing: scrubbing,
                elapsedLabel: timeLabel(displayedElapsed),
                onScrub: onScrub, onCommit: onCommit, onAdjust: onAdjust)
            Text(
                controller.timeline.duration > 0
                    ? "−" + timeLabel(max(0, controller.timeline.duration - displayedElapsed))
                    : controller.isBuffering ? "−−:−−" : "LIVE"
            )
            .fixedSize().accessibilityHidden(true)
        }
        .font(.system(size: 13, weight: .medium)).monospacedDigit()
        .foregroundStyle(.white.opacity(scrubbing ? 1 : 0.6))
        // Nothing is behind the times, so they stay readable over a bright picture.
        .shadow(color: .black.opacity(0.5), radius: 5)
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: scrubbing)
    }

    private var displayedElapsed: Double {
        scrubbing ? scrubFraction * controller.timeline.duration : controller.timeline.elapsed
    }

    private func timeLabel(_ seconds: Double) -> String {
        let label = PlaybackTimeline.label(seconds: seconds)
        return label.count == 4 ? "0" + label : label
    }
}

private struct PlayerScrubber: View {
    let progress: Double
    let isEnabled: Bool
    let isEditing: Bool
    let elapsedLabel: String
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void
    let onAdjust: (Double) -> Void
    @GestureState private var dragging = false
    @State private var lastFraction: Double = 0
    @State private var committed = false
    @State private var atEdge = false

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.35))
                Rectangle().fill(.white)
                    .frame(width: geometry.size.width * min(1, max(0, progress)))
            }
            .frame(height: isEditing ? 13 : 8).clipShape(Capsule())
            .frame(height: PlayerTimelineBar.height).contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { value in
                        guard isEnabled else { return }
                        committed = false
                        lastFraction = fraction(at: value.location.x, width: geometry.size.width)
                        // A hard stop when a drag reaches the start or end, but not when it starts there.
                        let edge = lastFraction == 0 || lastFraction == 1
                        if edge, !atEdge, isEditing { Haptics.play(.limit) }
                        atEdge = edge
                        onScrub(lastFraction)
                    }
                    .onEnded { value in
                        guard isEnabled else { return }
                        committed = true
                        onCommit(fraction(at: value.location.x, width: geometry.size.width))
                    }
            )
            .onChange(of: dragging) { _, active in
                // Gesture cancellation must release the auto-hide lock as well.
                if !active, isEditing, !committed { onCommit(lastFraction) }
            }
        }
        .frame(height: PlayerTimelineBar.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Playback position")
        .accessibilityValue(elapsedLabel)
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            switch direction {
            case .increment: onAdjust(10)
            case .decrement: onAdjust(-10)
            @unknown default: break
            }
        }
    }

    private func fraction(at location: CGFloat, width: CGFloat) -> Double {
        guard width > 0 else { return 0 }
        return Double(min(1, max(0, location / width)))
    }
}
