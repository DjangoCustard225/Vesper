import SwiftUI

extension View {
    /// Runs `action` once this view is gone for good. `onDisappear` also runs when a sheet or a
    /// full-screen page only covers it.
    func onRemoval(_ action: @escaping @MainActor () -> Void) -> some View {
        background { RemovalObserver(action: action).frame(width: 0, height: 0) }
    }
}

private struct RemovalObserver: UIViewRepresentable {
    let action: @MainActor () -> Void

    @MainActor final class Coordinator {
        let action: @MainActor () -> Void

        init(action: @escaping @MainActor () -> Void) { self.action = action }
    }

    func makeCoordinator() -> Coordinator { Coordinator(action: action) }

    func makeUIView(context: Context) -> UIView { UIView() }

    func updateUIView(_ view: UIView, context: Context) {}

    static func dismantleUIView(_ view: UIView, coordinator: Coordinator) { coordinator.action() }
}
