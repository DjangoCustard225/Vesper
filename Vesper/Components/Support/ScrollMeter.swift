import SwiftUI
import UIKit
import VesperCore

/// Measures how smoothly each screen scrolls, on the device in someone's hand, for the diagnostics they
/// can export. Nothing is sent anywhere.
///
/// It listens to the display only while the main run loop is tracking a finger or a glide, so it costs
/// nothing the rest of the time. Asking for the display's full rate then also keeps an iPhone or iPad
/// that can do 120 frames a second from settling for fewer mid-scroll.
@MainActor
final class ScrollMeter: NSObject {
    static let shared = ScrollMeter()

    var screen = "Home"
    private var link: CADisplayLink?
    /// The frame before, and how long the display meant to wait for the next. Nil between scrolls.
    private var last: (time: CFTimeInterval, due: CFTimeInterval)?
    private var screens: [String: ScrollDiagnostics] = [:]

    func start() {
        guard link == nil else { return }
        let link = CADisplayLink(target: self, selector: #selector(frame))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .tracking)
        self.link = link
    }

    /// Hands over what was measured, one summary for each screen scrolled for a second or more.
    func report() async {
        let measured = screens.values.filter { $0.seconds >= 1 }
        for summary in measured {
            screens[summary.screen] = nil
            await DiagnosticRecorder.shared.recordScroll(summary)
        }
    }

    @objc private func frame(_ link: CADisplayLink) {
        if let last {
            screens[screen, default: ScrollDiagnostics(screen: screen)]
                .add(interval: link.timestamp - last.time, expected: last.due)
        } else {
            // The default mode only runs again once the scroll has ended.
            RunLoop.main.perform(inModes: [.default]) {
                MainActor.assumeIsolated { ScrollMeter.shared.last = nil }
            }
        }
        last = (link.timestamp, link.targetTimestamp - link.timestamp)
    }
}

extension View {
    /// Names the screen in the scroll measurements.
    func measuresScrolling(_ screen: String) -> some View {
        onAppear { ScrollMeter.shared.screen = screen }
    }
}
