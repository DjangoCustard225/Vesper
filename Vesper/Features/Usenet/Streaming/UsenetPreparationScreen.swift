import SwiftUI
import UIKit
import UsenetEngine

/// UIKit queries this controller's landscape policy for the full-screen preparation cover.
struct UsenetPreparationScreen: UIViewControllerRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let isPresented: Bool
    let isActive: @MainActor () -> Bool
    let currentStage: @MainActor () -> UsenetPreparationStage
    /// Whether there is a video to go on to once it is done.
    let opensPlayer: @MainActor () -> Bool
    let content: UsenetPreparationView
    let onDismiss: () -> Void
    func makeUIViewController(context: Context) -> Presenter {
        let presenter = Presenter()
        presenter.update = self
        return presenter
    }

    func updateUIViewController(_ presenter: Presenter, context: Context) {
        presenter.update = self
        presenter.synchronize()
    }

    static func dismantleUIViewController(_ presenter: Presenter, coordinator: ()) { presenter.finish() }

    final class Presenter: UIViewController {
        var update: UsenetPreparationScreen?
        private var screen: UsenetPreparationController?
        private var dismissing = false
        private var cancelled = false
        /// A fast lookup or cancellation can finish while the screen is still opening. That is looked at
        /// again once it is.
        private var opening = false
        private var observationID = UUID()
        private var activation: NotificationCenter.ObservationToken?
        override func viewDidLoad() {
            super.viewDidLoad()
            let center = NotificationCenter.default
            activation = center.addObserver(of: UIApplication.self, for: .didBecomeActive) { [weak self] _ in
                self?.synchronize()
            }
        }

        isolated deinit { activation.map(NotificationCenter.default.removeObserver) }
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            synchronize()
        }

        func synchronize() {
            guard !opening, !dismissing, let update else { return }
            let observation = UUID()
            observationID = observation
            let (active, stage) = withObservationTracking {
                (update.isActive(), update.currentStage())
            } onChange: { [weak self] in
                Task { @MainActor [weak self] in
                    await Task.yield()
                    guard let self, self.observationID == observation else { return }
                    self.synchronize()
                }
            }
            if cancelled {
                if screen != nil { finish() } else if !active { cancelled = false }
                return
            }
            guard active else {
                finish()
                return
            }
            var content = update.content
            content.stage = stage
            let cancel = content.cancel
            content.cancel = { [weak self] in
                guard let self, !self.cancelled else { return }
                self.cancelled = true
                cancel()
                self.finish()
            }
            if let screen {
                screen.rootView = content
                return
            }
            guard UIApplication.shared.applicationState == .active, viewIfLoaded?.window != nil else {
                return
            }
            guard let presenter = readyPresenter(retry: { [weak self] in self?.synchronize() }) else {
                return
            }
            let screen = UsenetPreparationController(rootView: content)
            screen.modalPresentationStyle = .fullScreen
            screen.isModalInPresentation = true
            self.screen = screen
            opening = true
            OrientationLock.hold()
            Task {
                let opened = await LandscapePages.open(screen, from: presenter) {
                    self.update?.isActive() == true && !self.cancelled
                }
                opening = false
                if !opened {
                    self.screen = nil
                    // Over before it was needed, as a quick lookup can be, it goes straight to the player.
                    if self.update?.opensPlayer() == true {
                        ScreenCurtain.shared.wait()
                    } else {
                        await ScreenCurtain.shared.reveal()
                    }
                    OrientationLock.release()
                }
                synchronize()
            }
        }

        func finish() {
            guard !opening, !dismissing else { return }
            guard let screen else {
                update?.onDismiss()
                return
            }
            dismissing = true
            // Straight on to the player. Without one, as after an error, the sources are shown.
            let goesOn = !cancelled && update?.opensPlayer() == true
            Task { await LandscapePages.close(screen, goesOn ? .toNext(nil) : .toPage) { self.didDismiss() } }
        }

        private func didDismiss() {
            screen = nil
            dismissing = false
            OrientationLock.release()
            update?.onDismiss()
            if update?.isActive() == true && !cancelled { synchronize() }
        }
    }
}

final class UsenetPreparationController: UIHostingController<UsenetPreparationView> {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { OrientationLock.videoMask }
    override var preferredInterfaceOrientationForPresentation: UIInterfaceOrientation {
        if OrientationLock.turnsFreely { return super.preferredInterfaceOrientationForPresentation }
        return OrientationLock.isTurningUpright ? .portrait : .landscapeRight
    }
    override var prefersStatusBarHidden: Bool { true }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        setNeedsUpdateOfSupportedInterfaceOrientations()
        OrientationLock.turnToLandscape(view.window?.windowScene)
    }
}
