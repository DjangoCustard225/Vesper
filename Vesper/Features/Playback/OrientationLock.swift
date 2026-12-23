import SwiftUI
import UIKit

/// Vesper is portrait-only, except while sources, the player or a Usenet preparation screen is
/// showing. Each of those holds landscape open for as long as it's on screen.
@MainActor enum OrientationLock {
    private static var holds = 0

    static var allowsLandscape: Bool { holds > 0 }
    static var mask: UIInterfaceOrientationMask { allowsLandscape ? .allButUpsideDown : .portrait }

    static func hold() {
        holds += 1
        if holds == 1 { refresh() }
    }

    static func release() {
        guard holds > 0 else { return }
        holds -= 1
        if holds == 0 { refresh() }
    }

    private static func refresh() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.refreshSupportedOrientations()
            // Leaving the last landscape screen turns the app back upright.
            if !allowsLandscape { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) }
        }
    }
}

extension View {
    /// Lets the device rotate to landscape while this view is on screen.
    func allowsLandscape() -> some View { modifier(LandscapeHold()) }
}

private struct LandscapeHold: ViewModifier {
    @State private var holding = false

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard !holding else { return }
                holding = true
                OrientationLock.hold()
            }
            .onDisappear {
                guard holding else { return }
                holding = false
                OrientationLock.release()
            }
    }
}

extension UIWindowScene {
    /// Has the system ask again which ways up the app allows.
    func refreshSupportedOrientations() {
        for window in windows {
            window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}

extension UIViewController {
    /// The outermost controller holding this one, once it can present a full-screen page. Nil while it
    /// can't; if it's only still appearing, `retry` runs when that's done.
    func readyPresenter(retry: @escaping @MainActor () -> Void) -> UIViewController? {
        var presenter = self
        while let parent = presenter.parent { presenter = parent }
        guard presenter.presentedViewController == nil, !presenter.isBeingDismissed else { return nil }
        guard presenter.isBeingPresented else { return presenter }
        presenter.transitionCoordinator?.animate(alongsideTransition: nil) { _ in
            Task { @MainActor in retry() }
        }
        return nil
    }
}
