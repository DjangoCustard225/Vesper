import SwiftUI
import UIKit
import VesperCore

/// Present the player as the actual full-screen controller so UIKit queries its orientation policy.
struct BuiltInPlayerPresentation: UIViewControllerRepresentable {
    @Binding var request: PlaybackRequest?
    let gesturePreferences: PlayerGesturePreferences
    let players: [VideoPlayer]
    let onDismiss: () -> Void
    let choosePlayer: (VideoPlayer) -> Void

    func makeUIViewController(context: Context) -> Presenter {
        let presenter = Presenter()
        presenter.update = self
        return presenter
    }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        presenter.update = self
        presenter.synchronize()
    }

    static func dismantleUIViewController(_ presenter: Presenter, coordinator: ()) {
        presenter.leave()
    }

    @MainActor final class Presenter: UIViewController {
        var update: BuiltInPlayerPresentation?
        private var player: LandscapePlayerController?
        private var dismissing = false
        private var opening = false
        private var isGone = false
        /// The episode chosen to go on to, while the player closes for it.
        private var goingOnTo: NextEpisodeNote?
        private var observers: [NotificationCenter.ObservationToken] = []

        override func viewDidLoad() {
            super.viewDidLoad()
            let center = NotificationCenter.default
            observers = [
                center.addObserver(of: UIApplication.self, for: .didBecomeActive) { [weak self] _ in
                    self?.synchronize()
                },
                center.addObserver(of: UIScene.self, for: .didActivate) { [weak self] _ in
                    self?.synchronize()
                },
            ]
        }

        isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            synchronize()
        }

        func synchronize() {
            guard !opening, !dismissing else { return }
            guard !isGone, let update, let request = update.request else {
                finish()
                return
            }
            if let player {
                if player.rootView.players != update.players { player.rootView.players = update.players }
                return
            }
            guard UIApplication.shared.applicationState == .active,
                viewIfLoaded?.window?.windowScene?.activationState == .foregroundActive
            else { return }
            // Present from the active sheet or navigation controller containing the sources. An automatic
            // resume can resolve before the sources sheet finishes opening.
            guard let presenter = readyPresenter(retry: { [weak self] in self?.synchronize() }) else {
                return
            }
            open(makePlayer(request, update), for: request.id, from: presenter)
        }

        private func makePlayer(
            _ request: PlaybackRequest, _ update: BuiltInPlayerPresentation
        ) -> LandscapePlayerController {
            let root = BuiltInPlayerView(
                request: request, gesturePreferences: update.gesturePreferences, players: update.players,
                closePlayer: { [weak self] next in
                    self?.goingOnTo = next
                    self?.update?.request = nil
                    self?.finish()
                },
                choosePlayer: { [weak self] choice in
                    self?.update?.choosePlayer(choice)
                    self?.finish()
                },
                restorePresentation: { [weak self] completion in
                    guard let self, let player = self.player, !self.dismissing else {
                        completion(false)
                        return
                    }
                    player.restorePictureInPicturePresentation(completion: completion)
                })
            let player = LandscapePlayerController(rootView: root)
            let orientation = view.window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .unknown
            if orientation.isLandscape || OrientationLock.turnsFreely, orientation != .unknown {
                player.startingOrientation = orientation
            }
            player.modalPresentationStyle = .fullScreen
            return player
        }

        private func open(
            _ player: LandscapePlayerController, for request: UUID, from presenter: UIViewController
        ) {
            opening = true
            // Keeps this until the player has gone, even when the page under it closes first, as the
            // phone has to be let back upright. `didDismiss` lets go again.
            player.onDismiss = { self.didDismiss() }
            self.player = player
            // Landscape has to be allowed before the player asks for it as it's presented.
            OrientationLock.hold()
            Task {
                let opened = await LandscapePages.open(player, from: presenter) {
                    !self.isGone && self.update?.request?.id == request
                }
                opening = false
                if !opened {
                    player.onDismiss = nil
                    self.player = nil
                    OrientationLock.release()
                    await ScreenCurtain.shared.reveal()
                }
                // It may have been cancelled, or replaced, in the meantime.
                synchronize()
            }
        }

        /// The view it plays for has gone, and nothing more is opened.
        func leave() {
            isGone = true
            finish()
        }

        func finish() {
            guard let player, !opening, !dismissing else { return }
            dismissing = true
            let leaving = goingOnTo.map { LandscapePages.Leaving.toNext($0) } ?? .toPage
            goingOnTo = nil
            Task { await LandscapePages.close(player, leaving) { self.didDismiss() } }
        }

        private func didDismiss() {
            guard let player else { return }
            self.player = nil
            dismissing = false
            player.onDismiss = nil
            update?.request = nil
            OrientationLock.release()
            update?.onDismiss()
        }
    }
}

@MainActor private final class LandscapePlayerController: UIHostingController<BuiltInPlayerView> {
    var onDismiss: (() -> Void)?
    var startingOrientation = UIInterfaceOrientation.landscapeRight
    /// Asks for a display connected by cable while the player is up. Since iOS 27 the system only
    /// hands an app the external screen once a presented view controller registers for it; without
    /// this, the screen just mirrors the phone. Held for as long as the player is, as the
    /// registration ends with it.
    private var externalDisplay: UISceneAccessoryRegistration?

    override func viewDidLoad() {
        super.viewDidLoad()
        let configuration = UISceneConfiguration(
            name: "External Display", sessionRole: .windowExternalDisplayNonInteractive)
        configuration.delegateClass = ExternalDisplaySceneDelegate.self
        externalDisplay = registerSceneAccessory(.externalNonInteractive(sceneConfiguration: configuration))
    }

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { OrientationLock.videoMask }

    /// It has to be one of those supported, also when the last player is only just closing.
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        OrientationLock.isTurningUpright ? .portrait : startingOrientation
    }

    func restorePictureInPicturePresentation(completion: @escaping @MainActor (Bool) -> Void) {
        guard isViewLoaded, view.window != nil, !isBeingDismissed else {
            completion(false)
            return
        }
        setNeedsUpdateOfSupportedInterfaceOrientations()
        let settled: @MainActor (Bool) -> Void = { [weak self] cancelled in
            guard let self, !cancelled, !self.isBeingDismissed,
                let window = self.viewIfLoaded?.window, !self.view.bounds.isEmpty
            else {
                completion(false)
                return
            }
            UIView.performWithoutAnimation { window.layoutIfNeeded() }
            completion(true)
        }
        // AVKit needs the real destination frame before its return animation starts. Keep the
        // existing controller mounted and wait for any UIKit rotation/presentation to settle.
        if let transitionCoordinator,
            transitionCoordinator.animate(alongsideTransition: nil, completion: { settled($0.isCancelled) })
        {
            return
        }
        DispatchQueue.main.async { settled(false) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsUpdateOfSupportedInterfaceOrientations()
        OrientationLock.turnToLandscape(view.window?.windowScene)
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isBeingDismissed || presentingViewController == nil { onDismiss?() }
    }
}
