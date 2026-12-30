import SwiftUI

enum Design {
    static let background = Color.black
    static let surface = Color(white: 0.075)
    /// Loading placeholders, which pulse while their content is on the way.
    static let skeleton = Color(white: 0.13)
    /// Poster width in rows and the smallest in grids, on a phone-width window.
    static let posterWidth: CGFloat = 100
    /// The same on a wide window, such as a full-screen iPad, where phone-sized posters look lost.
    static let widePosterWidth: CGFloat = 140
    /// Between the screen's edge and a page's content.
    static let pageMargin: CGFloat = 20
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

@MainActor private enum Pointer {
    static let isPossible = UIDevice.current.userInterfaceIdiom != .phone
}

extension EnvironmentValues {
    /// Poster width for rows and grids, set at the root from the window's width.
    @Entry var posterWidth: CGFloat = Design.posterWidth
}

extension View {
    /// Rises under a pointer. Left off on a phone, which has none, rather than tracked for every card.
    @ViewBuilder func pointerLift() -> some View {
        if Pointer.isPossible { hoverEffect(.lift) } else { self }
    }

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

extension View {
    /// The heading over a row or section, as large as the TV app's: the same at every ordinary text size,
    /// and larger with the accessibility ones.
    func sectionHeading() -> some View { modifier(SectionHeading()) }
}

private struct SectionHeading: ViewModifier {
    @Environment(\.dynamicTypeSize) private var size

    func body(content: Content) -> some View {
        content.font(.title3.weight(.semibold))
            .dynamicTypeSize(size.isAccessibilitySize ? size : min(size, .large))
    }
}

extension View {
    /// Keeps a list or form in a centred column on a wide window, rather than rows the width of an iPad.
    func readableColumn() -> some View { modifier(ReadableColumn()) }
}

private struct ReadableColumn: ViewModifier {
    private static let limit: CGFloat = 720
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            // Nil keeps the list's own margins.
            .contentMargins(
                .horizontal, width > Self.limit + 40 ? (width - Self.limit) / 2 : nil, for: .scrollContent
            )
            .onGeometryChange(for: CGFloat.self) {
                $0.size.width
            } action: {
                width = $0
            }
    }
}

/// The main Play action on the hero and title pages: solid white with black text, dimming and
/// settling slightly under a finger.
struct PrimaryPlayButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(.black)
            .background(Color(white: 0.96), in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.78 : 1) : 0.5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: configuration.isPressed)
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: isEnabled)
            .pointerLift()
    }
}
