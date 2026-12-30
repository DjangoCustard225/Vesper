import SwiftUI

/// Fades from a loading shape to what it stood for. The two lie over each other meanwhile, so nothing
/// around them moves. What is there from the start just shows.
struct LoadingSwap<Loaded: View, Placeholder: View>: View {
    let isLoading: Bool
    @ViewBuilder let loaded: Loaded
    @ViewBuilder let placeholder: Placeholder
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            if isLoading {
                placeholder.transition(.opacity)
            } else {
                loaded.transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: isLoading)
    }
}
