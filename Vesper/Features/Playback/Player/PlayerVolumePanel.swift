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
    /// Also ends when iOS takes the touch away, which `onEnded` never hears of.
    @GestureState private var touching = false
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
        // Close behind a finger. A tap on the speaker, or the volume buttons, let it glide, as in the
        // system player.
        .animation(reduceMotion ? nil : .smooth(duration: held ? 0.12 : 0.35), value: adjustments.volume)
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
            .onChange(of: touching) { _, touching in if !touching { release() } }
            .onDisappear(perform: release)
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
            PlayerSpeakerSymbol(volume: volume)
                .padding(.leading, 11)
                .frame(width: Self.speakerWidth, height: Self.size.height, alignment: .leading)
                .contentShape(Rectangle())
        }
        // The glass answers the touch, so the speaker doesn't dim as well.
        .buttonStyle(.menuCard).accessibilityLabel(volume <= 0 ? "Unmute" : "Mute")
    }

    /// Follows the finger from wherever it lands, so touching the bar never makes the volume jump.
    private var drag: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($touching) { _, touching, _ in touching = true }
            .onChanged { value in
                if !held {
                    held = true
                    adjustments.begin(.volume)
                    dragging(true)
                }
                adjustments.adjust(.volume, fraction: value.translation.width / barWidth)
            }
            .onEnded { _ in release() }
    }

    private func release() {
        guard held else { return }
        held = false
        adjustments.end()
        dragging(false)
    }
}

/// The speaker stays where it is while its waves fade and a slash is drawn over it. As one symbol changing
/// into another, it shrank away first.
private struct PlayerSpeakerSymbol: View {
    let volume: CGFloat

    private var isMuted: Bool { volume <= 0 }

    var body: some View {
        Image(systemName: isMuted ? "speaker.slash.fill" : "speaker.fill")
            .contentTransition(.symbolEffect(.replace.magic(fallback: .replace)))
            .background(alignment: .leading) { waves.opacity(isMuted ? 0 : 1) }
            .font(.system(size: 17, weight: .medium))
    }

    /// Those of the speaker with waves, without the speaker itself.
    private var waves: some View {
        Image(systemName: "speaker.wave.3.fill", variableValue: isMuted ? nil : volume)
            .fixedSize()
            .mask {
                HStack(spacing: 0) {
                    Image(systemName: "speaker.fill").hidden()
                    // The first wave starts within the speaker's own margin.
                    Rectangle().padding(.leading, -4)
                }
            }
    }
}
