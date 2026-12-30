import SwiftUI

/// The buttons over a header's artwork, on Discover's hero and title pages. Play and the round buttons
/// beside it share one height, so the row reads as a set.
enum HeaderButtons {
    static let spacing: CGFloat = 12

    /// On an iPhone these are the TV app's own sizes; a wide window has room for larger ones.
    static func height(wide: Bool) -> CGFloat { wide ? 54 : 48 }
}

/// What's inside the Play button: the symbol, how far a started title has been watched, and a label.
struct PlayLabel: View {
    let title: String
    /// How much has been watched, from 0 to 1, once it has been started.
    var progress: Double? = nil
    var wide = false
    var minWidth: CGFloat = 160
    @ScaledMetric(relativeTo: .body) private var symbolSize: CGFloat = 18
    @ScaledMetric(relativeTo: .body) private var wideTextSize: CGFloat = 20

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "play.fill").font(
                .system(size: wide ? wideTextSize : symbolSize, weight: .semibold))
            if let progress {
                Capsule().fill(.black.opacity(0.2)).frame(width: 50, height: 8)
                    .overlay(alignment: .leading) {
                        Capsule().fill(.black).frame(width: max(8, 50 * min(1, progress)))
                    }
                    .transition(.opacity)
            }
            Text(title).contentTransition(.interpolate)
        }
        .font(wide ? .system(size: wideTextSize, weight: .semibold) : .body.weight(.semibold))
        .lineLimit(1).minimumScaleFactor(0.75)
        // The TV app gives a label on its own a little more room than one with a progress bar.
        .padding(.horizontal, progress == nil ? 27 : 24)
        .frame(minWidth: minWidth, minHeight: HeaderButtons.height(wide: wide))
    }
}

/// A round button as tall as the Play button it sits beside: a plain translucent disc on an iPhone, as
/// in the TV app, and Liquid Glass on a wide window. The system's own glass style adds padding around
/// its label, which made the circle larger than Play.
struct HeaderCircleButtonStyle: ButtonStyle {
    var wide = true
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let side = HeaderButtons.height(wide: wide)
        configuration.label
            .font(.system(size: wide ? 21 : 24, weight: .semibold)).foregroundStyle(.white)
            .frame(width: side, height: side)
            .contentShape(.circle)
            .modifier(HeaderDisc(glass: wide, interactive: isEnabled))
            .opacity(isEnabled ? (configuration.isPressed && !wide ? 0.7 : 1) : 0.5)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: isEnabled)
            .contentShape(.hoverEffect, .circle).pointerLift()
    }
}

private struct HeaderDisc: ViewModifier {
    let glass: Bool
    let interactive: Bool

    func body(content: Content) -> some View {
        if glass {
            content.glassEffect(.regular.interactive(interactive), in: .circle)
        } else {
            content.background {
                Circle().fill(.white.opacity(0.13))
                    .overlay { Circle().strokeBorder(.white.opacity(0.08), lineWidth: 1) }
            }
        }
    }
}

/// Opens a title's description, in place of the text itself.
struct HeaderInfoButton: View {
    let name: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { Image(systemName: "info") }
            .buttonStyle(HeaderCircleButtonStyle())
            .accessibilityLabel("About \(name)").accessibilityHint("Opens the full description")
    }
}
