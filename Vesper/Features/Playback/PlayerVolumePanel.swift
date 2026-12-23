import SwiftUI

/// The device's volume at the top right, as the system player shows it: a level bar to drag, then a
/// speaker that mutes. It is there with the controls, and by itself while the volume changes without them.
struct PlayerVolumePanel: View {
    static let size = CGSize(width: 202, height: 44)
    private static let speakerWidth: CGFloat = 48

    let adjustments: PlayerSystemAdjustments
    let controlsVisible: Bool
    /// Narrower than the full size only where the window is.
    var width = size.width
    let dragging: (Bool) -> Void
    @State private var held = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var barWidth: CGFloat { width - 62 }

    var body: some View {
        ZStack {
            if controlsVisible || adjustments.showing == .volume { panel.transition(.opacity) }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: adjustments.showing)
        .onAppear { adjustments.observeVolume() }
    }

    private var panel: some View {
        HStack(spacing: 0) {
            bar
            speaker
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.12), value: adjustments.volume)
        .animation(reduceMotion ? nil : .smooth(duration: 0.2), value: held)
        .frame(width: width, height: Self.size.height)
        .contentShape(.capsule).glassEffect(.clear.interactive(), in: .capsule)
    }

    private var bar: some View {
        Capsule().fill(.white.opacity(0.35))
            .overlay(alignment: .leading) {
                Rectangle().fill(.white).frame(width: barWidth * adjustments.volume)
            }
            .clipShape(.capsule)
            .frame(width: barWidth, height: held ? 12 : 8)
            .padding(.leading, 11)
            .frame(width: width - Self.speakerWidth, height: Self.size.height, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(drag)
            .accessibilityElement(children: .ignore).accessibilityLabel("Volume")
            .accessibilityValue(Double(adjustments.volume).formatted(.percent.precision(.fractionLength(0))))
            .accessibilityAdjustableAction { direction in
                adjustments.begin(.volume)
                adjustments.adjust(.volume, fraction: direction == .increment ? 0.0625 : -0.0625)
                adjustments.end()
            }
    }

    private var speaker: some View {
        let volume = adjustments.volume
        return Button {
            adjustments.toggleMute()
            // Counts as using the controls, so they stay a while longer.
            dragging(false)
        } label: {
            Image(
                systemName: volume <= 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", variableValue: volume
            )
            .font(.system(size: 17, weight: .medium)).contentTransition(.symbolEffect(.replace))
            .padding(.leading, 11)
            .frame(width: Self.speakerWidth, height: Self.size.height, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel(volume <= 0 ? "Unmute" : "Mute")
    }

    /// Follows the finger from wherever it lands, so touching the bar never makes the volume jump.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !held {
                    held = true
                    adjustments.begin(.volume)
                    dragging(true)
                }
                adjustments.adjust(.volume, fraction: value.translation.width / barWidth)
            }
            .onEnded { _ in
                held = false
                adjustments.end()
                dragging(false)
            }
    }
}
