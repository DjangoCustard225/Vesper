import SwiftUI

/// Dims what's pressed, as the plain style does, and lights it up again quickly. The plain style takes
/// its time, so what a finger touches first stays dim while the page scrolls.
struct CardButtonStyle: ButtonStyle {
    /// Off for what has a press-and-hold menu. iOS takes a picture of it as the finger lands, and still
    /// shows that one, dimmed, after the page has started to scroll.
    var dims = true

    func makeBody(configuration: Configuration) -> some View {
        Pressable(label: configuration.label, pressed: dims && configuration.isPressed)
    }

    private struct Pressable<Label: View>: View {
        let label: Label
        let pressed: Bool
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            label.opacity(!isEnabled ? 0.5 : pressed ? 0.75 : 1)
                .animation(pressed ? nil : .easeOut(duration: 0.15), value: pressed)
        }
    }
}

extension ButtonStyle where Self == CardButtonStyle {
    static var card: Self { Self() }
    /// For cards and rows with a press-and-hold menu.
    static var menuCard: Self { Self(dims: false) }
}
