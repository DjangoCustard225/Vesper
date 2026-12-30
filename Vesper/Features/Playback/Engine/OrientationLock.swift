import SwiftUI
import UIKit

/// On an iPhone, Vesper is portrait-only, except while sources, the player or a Usenet preparation
/// screen is showing. Each of those holds landscape open for as long as it's on screen. An iPad is held
/// either way, so there nothing is ever locked or turned.
@MainActor enum OrientationLock {
    private static var holds = 0
    /// Landscape pages allow upright too while `turnUpright` closes them.
    static var isTurningUpright = false

    static var turnsFreely: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    static var allowsLandscape: Bool { turnsFreely || holds > 0 }
    static var mask: UIInterfaceOrientationMask {
        if turnsFreely { return .all }
        guard allowsLandscape, !isTurningUpright else { return .portrait }
        return ScreenCurtain.shared.isWaiting ? .landscape : .allButUpsideDown
    }
    /// What a full-screen video page supports: landscape on an iPhone, any way up on an iPad.
    static var videoMask: UIInterfaceOrientationMask {
        turnsFreely ? .all : isTurningUpright ? .portrait : .landscape
    }

    static func hold() {
        holds += 1
        if holds == 1 { refresh() }
    }

    static func release() {
        guard holds > 0 else { return }
        holds -= 1
        if holds == 0 { refresh() }
    }

    /// Turns an iPhone on its side for a full-screen video page.
    static func turnToLandscape(_ scene: UIWindowScene?) {
        guard !turnsFreely else { return }
        scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscape))
    }

    private static func refresh() {
        guard !turnsFreely else { return }
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            // Leaving the last landscape screen turns the app back upright.
            if !allowsLandscape, canTurnUpright(scene) {
                Task { if canTurnUpright(scene) { await turnUpright(scene) } }
                continue
            }
            scene.refreshSupportedOrientations()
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
            window.topController?.setNeedsUpdateOfSupportedInterfaceOrientations()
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
