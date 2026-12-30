import UIKit

/// Opens and closes the full-screen landscape pages, the player and the Usenet preparation screen. An
/// iPhone turns for them behind the curtain. An iPad has nothing to turn, so there they slide as any
/// full-screen page does.
@MainActor enum LandscapePages {
    /// False if the page was no longer wanted, or couldn't be opened, once the screen was black. The
    /// curtain is then still closed, for whoever asked to decide what comes instead.
    static func open(
        _ page: UIViewController, from presenter: UIViewController, isWanted: () -> Bool
    ) async -> Bool {
        let curtain = ScreenCurtain.shared
        guard let window = presenter.view.window, let scene = window.windowScene,
            !OrientationLock.turnsFreely || curtain.isClosed
        else {
            guard isWanted(), presenter.presentedViewController == nil else { return false }
            await withCheckedContinuation { done in
                presenter.present(page, animated: true) { done.resume() }
            }
            return true
        }
        await curtain.close(over: window)
        await OrientationLock.wait { !OrientationLock.isTurningUpright }
        guard isWanted(), presenter.presentedViewController == nil, presenter.view.window != nil,
            !presenter.isBeingDismissed
        else { return false }
        presenter.present(page, animated: false)
        if !OrientationLock.turnsFreely {
            await OrientationLock.wait { scene.isLandscape && page.transitionCoordinator == nil }
        }
        // Over already, it closes again without having been seen.
        if isWanted() { await curtain.open() }
        return true
    }

    enum Leaving {
        /// Back to the pages underneath.
        case toPage
        /// On to another landscape page, with its episode's name if there is one to look for.
        case toNext(NextEpisodeNote?)
    }

    /// `closed` runs as soon as the page is gone, still behind the curtain if there is one.
    static func close(_ page: UIViewController, _ leaving: Leaving, closed: () -> Void) async {
        // Already closed along with the pages under it.
        guard page.presentingViewController != nil else { return closed() }
        let scene = page.view.window?.windowScene
        func dismiss() async {
            page.dismiss(animated: false)
            await OrientationLock.wait { page.presentingViewController == nil }
            closed()
        }
        switch leaving {
        case .toNext(let next):
            guard let window = page.view.window, scene?.activationState == .foregroundActive else { break }
            let curtain = ScreenCurtain.shared
            await curtain.close(over: window)
            curtain.wait(for: next)
            await dismiss()
            return
        case .toPage:
            guard let scene, OrientationLock.canTurnUpright(scene) else { break }
            await OrientationLock.turnUpright(scene, close: dismiss)
            return
        }
        guard OrientationLock.turnsFreely, scene?.activationState == .foregroundActive else {
            // Off the screen, nobody sees it close.
            await dismiss()
            await ScreenCurtain.shared.open()
            return
        }
        page.dismiss(animated: !ScreenCurtain.shared.isClosed)
        await OrientationLock.wait { page.presentingViewController == nil }
        closed()
        await ScreenCurtain.shared.open()
    }
}

extension OrientationLock {
    /// Turns an iPhone back upright, and does `close`, behind the curtain. Then what is underneath is
    /// shown. With nothing to turn, it only opens the curtain.
    static func turnUpright(_ scene: UIWindowScene, close: () async -> Void = {}) async {
        let curtain = ScreenCurtain.shared
        guard canTurnUpright(scene), let window = scene.keyWindow else {
            await close()
            // Unless it is being turned already, which opens it when done.
            if !isTurningUpright { await curtain.open() }
            return
        }
        isTurningUpright = true
        await curtain.close(over: window)
        scene.refreshSupportedOrientations()
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        await wait { !scene.isLandscape && window.topController?.transitionCoordinator == nil }
        await close()
        // Time for the page to be laid out before it is seen.
        try? await Task.sleep(for: .milliseconds(80))
        isTurningUpright = false
        // Something else may be on its way already, such as the player again.
        if !curtain.isWaiting { await curtain.open() }
    }

    static func canTurnUpright(_ scene: UIWindowScene) -> Bool {
        !turnsFreely && !isTurningUpright && scene.isLandscape && scene.activationState == .foregroundActive
    }

    /// Waits for something UIKit is doing, though never for long, as the screen is black meanwhile.
    static func wait(until isDone: () -> Bool) async {
        for _ in 0..<40 where !isDone() { try? await Task.sleep(for: .milliseconds(25)) }
    }
}

extension UIWindowScene {
    var isLandscape: Bool { effectiveGeometry.interfaceOrientation.isLandscape }
}

extension UIWindow {
    /// The page on top of all the others, which decides which ways up the app allows.
    var topController: UIViewController? {
        var top = rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
}
