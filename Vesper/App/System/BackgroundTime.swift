import UIKit

/// Asks iOS for the short time it allows after leaving the app, so that what was being saved or sent
/// is finished before Vesper is suspended.
@MainActor
final class BackgroundTime {
    private var identifier = UIBackgroundTaskIdentifier.invalid

    /// Holds that time until `work` ends or iOS takes it back.
    static func hold(_ name: String, until work: @escaping @MainActor () async -> Void) {
        let time = BackgroundTime()
        time.identifier = UIApplication.shared.beginBackgroundTask(withName: name) {
            // iOS calls this on the main thread and needs the time back before it returns.
            MainActor.assumeIsolated { time.release() }
        }
        Task {
            await work()
            time.release()
        }
    }

    private func release() {
        guard identifier != .invalid else { return }
        UIApplication.shared.endBackgroundTask(identifier)
        identifier = .invalid
    }
}
