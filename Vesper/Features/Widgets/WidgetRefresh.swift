import BackgroundTasks
import Foundation
import Synchronization

/// The scheduler callback transfers ownership to the main actor before the task is used.
private final class WidgetRefreshTaskBox: @unchecked Sendable {
    let value: BGAppRefreshTask
    private let completed = Mutex(false)
    init(_ value: BGAppRefreshTask) { self.value = value }

    /// Reports the result once, from whichever comes first: the work finishing or iOS ending it.
    func complete(success: Bool) {
        let first = completed.withLock { done in
            defer { done = true }
            return !done
        }
        guard first else { return }
        value.setTaskCompleted(success: success)
    }
}

/// Keeps the widgets current while Vesper isn't open: pulls watch progress from Trakt or SIMKL, and
/// looks for newly aired episodes.
/// iOS decides when this runs, based on how often Vesper is used.
@MainActor
enum WidgetRefresh {
    static let identifier = "app.vesper.widgets.refresh"
    private static let interval: TimeInterval = 3 * 3600

    /// Must run before the app finishes launching.
    static func register(store: AppStore) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) {
            [weak store] task in
            guard let task = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let box = WidgetRefreshTaskBox(task)
            MainActor.assumeIsolated {
                guard let store else {
                    box.complete(success: false)
                    return
                }
                run(box, store: store)
            }
        }
    }

    static func schedule() {
        let request = BGAppRefreshTaskRequest(identifier: identifier)
        request.earliestBeginDate = Date(timeIntervalSinceNow: interval)
        // Fails in the simulator and when background refresh is off; the widgets then update on launch.
        Task { try? await BGTaskScheduler.shared.submitTaskRequest(request) }
    }

    private static func run(_ box: WidgetRefreshTaskBox, store: AppStore) {
        schedule()
        let work = Task { @MainActor in
            switch store.activeTrackingService {
            case .trakt: await store.syncTrakt()
            case .simkl: await store.syncSimkl()
            case .none: break
            }
            await WidgetPublisher.shared.publish(store: store, refreshUpNext: true)
            await store.flushWatchProgress()
            await store.flushLibrary()
            box.complete(success: !Task.isCancelled)
        }
        // iOS wants the task finished as soon as it expires, not once the cancelled work winds down,
        // or it may end Vesper in the background.
        box.value.expirationHandler = { @Sendable in
            work.cancel()
            box.complete(success: false)
        }
    }
}
