import AetherEngine
import SwiftUI
import UIKit

/// A display connected by cable (or AirPlay screen mirroring). While the player is open the video fills
/// that screen in its own window, and this device keeps the controls. With nothing shown, iOS mirrors.
@MainActor final class ExternalDisplay {
    static let shared = ExternalDisplay()

    private var scene: UIWindowScene?
    private var window: UIWindow?
    private var surface: AetherPlayerView?
    private weak var controller: AetherPlaybackController?

    func connect(_ scene: UIWindowScene) {
        self.scene = scene
        if let controller { present(controller) }
    }

    func disconnect(_ scene: UIScene) {
        guard scene === self.scene else { return }
        tearDown()
        self.scene = nil
    }

    /// The player opened: put its video on the external screen, if one is connected.
    func show(_ controller: AetherPlaybackController) {
        self.controller = controller
        if scene == nil {
            // A screen that connected before anything here was listening.
            scene = UIApplication.shared.connectedScenes.lazy.compactMap { $0 as? UIWindowScene }
                .first { $0.session.role == .windowExternalDisplayNonInteractive }
        }
        present(controller)
    }

    /// The player closed: give the screen back to mirroring.
    func hide(_ controller: AetherPlaybackController) {
        guard self.controller === controller else { return }
        tearDown()
        self.controller = nil
    }

    private func present(_ controller: AetherPlaybackController) {
        if let surface {
            // Opened again after failing: the window is still up, and only needs the new picture.
            controller.attachExternal(surface)
            return
        }
        guard let scene else { return }
        let surface = AetherPlayerView(frame: .zero)
        let window = UIWindow(windowScene: scene)
        let host = UIHostingController(
            rootView: AetherVideoSurface(controller: controller, externalSurface: surface)
                .ignoresSafeArea().background(Color.black))
        host.view.backgroundColor = .black
        window.rootViewController = host
        window.isHidden = false
        self.window = window
        self.surface = surface
        controller.attachExternal(surface)
    }

    private func tearDown() {
        if let surface { controller?.detachExternal(surface) }
        window?.isHidden = true
        window?.rootViewController = nil
        window = nil
        surface = nil
    }
}

/// Receives the external display's scene. Since iOS 27 the scene only connects while the player is
/// presented, as the player's view controller registers for it (see LandscapePlayerController).
@objc(VesperExternalDisplaySceneDelegate)
final class ExternalDisplaySceneDelegate: UIResponder, UIWindowSceneDelegate {
    func scene(
        _ scene: UIScene, willConnectTo session: UISceneSession,
        options connectionOptions: UIScene.ConnectionOptions
    ) {
        guard let scene = scene as? UIWindowScene else { return }
        MainActor.assumeIsolated { ExternalDisplay.shared.connect(scene) }
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        MainActor.assumeIsolated { ExternalDisplay.shared.disconnect(scene) }
    }
}
