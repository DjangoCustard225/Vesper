import Foundation
import QuartzCore

/// Waits for a moment when deferred work won't be felt: the screen has drawn and nobody is touching
/// or scrolling it.
///
/// Scrolling is read from the main run loop rather than from the views. While a finger is down, and
/// while a list glides after a flick, UIKit runs the main run loop in its tracking mode; SwiftUI scroll
/// views are UIKit scroll views underneath, so they do the same. Work queued for the default mode only
/// runs once tracking ends, so no view has to report anything and nothing polls.
///
/// Only the start is held back. Work that suspends after starting can resume mid-scroll, so its heavy
/// parts (network, files, decoding) belong off the main actor regardless.
@MainActor
enum UserIdle {
    /// Returns once the screen has drawn and isn't being touched or scrolled. Returns early when the
    /// task is cancelled; callers check `Task.isCancelled` before acting.
    static func wait() async {
        await frames(2)
        guard !Task.isCancelled else { return }
        await untilNotTracking()
    }

    /// Returns after `count` display refreshes, so a redraw already pending reaches the screen first.
    static func frames(_ count: Int) async {
        guard count > 0 else { return }
        let gate = OneShot()
        let counter = FrameCounter(remaining: count) { gate.open() }
        await withTaskCancellationHandler {
            await gate.wait { counter.start() }
        } onCancel: {
            Task { @MainActor in gate.open() }
        }
        counter.stop()
    }

    /// Returns when the main run loop next runs in its default mode, which it doesn't while tracking.
    static func untilNotTracking() async {
        let gate = OneShot()
        await withTaskCancellationHandler {
            await gate.wait {
                RunLoop.main.perform(inModes: [.default]) { MainActor.assumeIsolated { gate.open() } }
                // Adding work doesn't wake a run loop that is asleep, and on a still screen nothing else
                // would, so the wait lasted until the next touch.
                CFRunLoopWakeUp(CFRunLoopGetMain())
            }
        } onCancel: {
            Task { @MainActor in gate.open() }
        }
    }
}

/// A continuation that resumes exactly once, whichever of its openers gets there first.
@MainActor
private final class OneShot {
    private var continuation: CheckedContinuation<Void, Never>?
    private var isOpen = false

    func wait(starting start: () -> Void) async {
        guard !isOpen else { return }
        await withCheckedContinuation { continuation in
            self.continuation = continuation
            start()
        }
    }

    func open() {
        guard !isOpen else { return }
        isOpen = true
        continuation?.resume()
        continuation = nil
    }
}

/// Counts display refreshes with a display link, then calls back once.
@MainActor
private final class FrameCounter: NSObject {
    private var remaining: Int
    private let done: () -> Void
    private var link: CADisplayLink?

    init(remaining: Int, done: @escaping () -> Void) {
        self.remaining = remaining
        self.done = done
    }

    func start() {
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
    }

    @objc private func tick() {
        remaining -= 1
        guard remaining <= 0 else { return }
        stop()
        done()
    }
}
