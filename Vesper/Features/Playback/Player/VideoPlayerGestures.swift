import SwiftUI
import UIKit

/// Puts a gesture on the window, so it works over the whole player without covering its controls.
@MainActor class PlayerGestureCaptureView: UIView, UIGestureRecognizerDelegate {
    private let recognizer: UIGestureRecognizer
    private(set) weak var installedWindow: UIWindow?
    private weak var playerView: UIView?
    var excludedFrames: [CGRect] = []

    init(recognizer: UIGestureRecognizer) {
        self.recognizer = recognizer
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        recognizer.delegate = self
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard installedWindow !== window else { return }
        detach()
        installedWindow = window
        var responder: UIResponder? = self
        while let current = responder {
            if let controller = current as? UIViewController {
                playerView = controller.view
                break
            }
            responder = current.next
        }
        window?.addGestureRecognizer(recognizer)
    }

    /// Finishes the gesture if it's under way.
    func finish() {}

    func detach() {
        finish()
        installedWindow?.removeGestureRecognizer(recognizer)
        installedWindow = nil
        playerView = nil
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let playerView, let touchedView = touch.view, touchedView.isDescendant(of: playerView) else {
            return false
        }
        // SwiftUI buttons and the timeline can share their hosting UIView. Test
        // their actual frames as well as UIKit controls before claiming a touch.
        let point = touch.location(in: touch.window)
        guard !excludedFrames.contains(where: { $0.contains(point) }) else { return false }
        var view: UIView? = touchedView
        while let current = view {
            if current is UIControl || current is UIScrollView { return false }
            view = current.superview
        }
        return true
    }
}

struct PlayerHoldCapture: UIViewRepresentable {
    let enabled: Bool
    let excludedFrames: [CGRect]
    let holdChanged: (Bool) -> Void

    func makeUIView(context: Context) -> PlayerHoldCaptureView {
        let view = PlayerHoldCaptureView()
        view.configure(self)
        return view
    }

    func updateUIView(_ view: PlayerHoldCaptureView, context: Context) { view.configure(self) }

    static func dismantleUIView(_ view: PlayerHoldCaptureView, coordinator: ()) { view.detach() }
}

@MainActor final class PlayerHoldCaptureView: PlayerGestureCaptureView {
    private let hold = UILongPressGestureRecognizer()
    private var holdChanged: ((Bool) -> Void)?
    private var holding = false

    init() {
        super.init(recognizer: hold)
        hold.minimumPressDuration = 0.25
        hold.allowableMovement = 20
        hold.numberOfTouchesRequired = 1
        hold.addTarget(self, action: #selector(handleHold(_:)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ capture: PlayerHoldCapture) {
        excludedFrames = capture.excludedFrames
        holdChanged = capture.holdChanged
        if !capture.enabled { finish() }
        hold.isEnabled = capture.enabled
    }

    override func finish() {
        guard holding else { return }
        holding = false
        holdChanged?(false)
    }

    @objc private func handleHold(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            holding = true
            holdChanged?(true)
        case .ended, .cancelled, .failed: finish()
        default: break
        }
    }
}

struct PlayerAdjustmentCapture: UIViewRepresentable {
    let brightnessEnabled: Bool
    let volumeEnabled: Bool
    let excludedFrames: [CGRect]
    let began: (PlayerSwipeSide) -> Void
    let changed: (PlayerSwipeSide, CGFloat) -> Void
    let ended: () -> Void

    func makeUIView(context: Context) -> PlayerAdjustmentCaptureView {
        let view = PlayerAdjustmentCaptureView()
        view.configure(self)
        return view
    }

    func updateUIView(_ view: PlayerAdjustmentCaptureView, context: Context) {
        view.configure(self)
    }

    static func dismantleUIView(_ view: PlayerAdjustmentCaptureView, coordinator: ()) {
        view.detach()
    }
}

@MainActor final class PlayerAdjustmentCaptureView: PlayerGestureCaptureView {
    private let pan = UIPanGestureRecognizer()
    private var brightnessEnabled = false
    private var volumeEnabled = false
    private var began: ((PlayerSwipeSide) -> Void)?
    private var changed: ((PlayerSwipeSide, CGFloat) -> Void)?
    private var ended: (() -> Void)?
    private var pendingSide: PlayerSwipeSide?
    private var activeSide: PlayerSwipeSide?

    init() {
        super.init(recognizer: pan)
        pan.minimumNumberOfTouches = 1
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = true
        pan.addTarget(self, action: #selector(handlePan(_:)))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(_ capture: PlayerAdjustmentCapture) {
        excludedFrames = capture.excludedFrames
        brightnessEnabled = capture.brightnessEnabled
        volumeEnabled = capture.volumeEnabled
        began = capture.began
        changed = capture.changed
        ended = capture.ended
        pan.isEnabled = brightnessEnabled || volumeEnabled
    }

    override func finish() {
        if activeSide != nil { ended?() }
        activeSide = nil
        pendingSide = nil
    }

    @objc private func handlePan(_ recognizer: UIPanGestureRecognizer) {
        guard let window = installedWindow else { return }
        switch recognizer.state {
        case .began:
            guard let side = pendingSide else { return }
            activeSide = side
            began?(side)
            changed?(side, -recognizer.translation(in: window).y / max(1, window.bounds.height))
        case .changed:
            guard let side = activeSide else { return }
            changed?(side, -recognizer.translation(in: window).y / max(1, window.bounds.height))
        case .ended, .cancelled, .failed: finish()
        default: break
        }
    }

    override func gestureRecognizer(
        _ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch
    ) -> Bool {
        pendingSide = nil
        guard let window = installedWindow, super.gestureRecognizer(gestureRecognizer, shouldReceive: touch)
        else { return false }
        // Select the side from the first touch in full-window coordinates.
        let side: PlayerSwipeSide = touch.location(in: window).x < window.bounds.midX ? .brightness : .volume
        guard side == .brightness ? brightnessEnabled : volumeEnabled else { return false }
        pendingSide = side
        return true
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let window = installedWindow, let pendingSide else { return false }
        guard pendingSide == .brightness ? brightnessEnabled : volumeEnabled else { return false }
        let offset = pan.translation(in: window)
        return abs(offset.y) >= abs(offset.x) * 0.8
    }
}

/// Where the controls are on screen.
struct PlaybackControlFrames: PreferenceKey {
    static let defaultValue: [CGRect] = []

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) { value += nextValue() }
}

extension View {
    /// Marks a control on screen, so the player's own gestures leave touches on it alone.
    func playbackControl() -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: PlaybackControlFrames.self, value: [geometry.frame(in: .global)])
            }.allowsHitTesting(false)
        }
    }
}
