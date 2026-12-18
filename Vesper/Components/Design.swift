import SwiftUI
import VesperCore

enum Design {
    static let background = Color.black
    static let surface = Color(white: 0.075)
    /// Loading placeholders, which pulse while their content is on the way.
    static let skeleton = Color(white: 0.13)
    /// Poster width in rows and the smallest in grids, on a phone-width window.
    static let posterWidth: CGFloat = 100
    /// The same on a wide window, such as a full-screen iPad, where phone-sized posters look lost.
    static let widePosterWidth: CGFloat = 140
    static let posterSpacing: CGFloat = 12
    static let posterCornerRadius: CGFloat = 12
    static let minimumHitTarget: CGFloat = 44
    /// From the full screen height, so the tab bar minimizing or expanding never resizes the hero.
    static func heroHeight(forScreen height: CGFloat) -> CGFloat { min(840, max(560, height * 0.72)) }

    static func columns(posterWidth: CGFloat) -> [GridItem] {
        [
            GridItem(
                .adaptive(minimum: posterWidth, maximum: posterWidth * 1.4), spacing: posterSpacing,
                alignment: .top)
        ]
    }
}

extension EnvironmentValues {
    /// Poster width for rows and grids, set at the root from the window's width.
    @Entry var posterWidth: CGFloat = Design.posterWidth
}

extension View {
    func accentButtonForeground() -> some View { foregroundStyle(.black) }

    /// Shared scroll styling. Also hides scroll bars, which the app root does too, so sheets and
    /// covers stay consistent however they inherit the environment.
    func appScrollEdges() -> some View {
        scrollEdgeEffectHidden(false, for: .vertical)
            .scrollEdgeEffectStyle(.soft, for: .all)
            .scrollIndicators(.hidden)
    }

    func appBackground() -> some View { background(Design.background).appScrollEdges() }
}

/// The main Play action on the hero and title pages: solid white with black text, dimming and
/// settling slightly under a finger.
struct PrimaryPlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.black)
            .background(.white, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: isEnabled)
            .hoverEffect(.lift)
    }
}
