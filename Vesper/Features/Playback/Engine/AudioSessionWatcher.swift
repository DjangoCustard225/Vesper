import AVFoundation

/// Says when something else takes over the device's sound, or it starts coming out somewhere else.
@MainActor final class AudioSessionWatcher {
    enum Change: Sendable {
        /// Vesper's sound was turned off. An interruption, such as a call, Siri or an alarm, ends by
        /// itself, and the video may go on after it.
        case lost(isInterruption: Bool)
        case interruptionEnded(shouldResume: Bool)
        /// The headphones or speaker in use went away.
        case outputRemoved
        case routeChanged
    }

    private var observers: [NSObjectProtocol] = []
    private let report: @MainActor (Change) -> Void

    init(report: @escaping @MainActor (Change) -> Void) {
        self.report = report
        observe(AVAudioSession.didBecomeInactiveNotification) { information in
            let context =
                information?[AVAudioSession.deactivationContextKey] as? AVAudioSession.DeactivationContext
            return [.lost(isInterruption: context?.interruptionContext != nil)]
        }
        observe(AVAudioSession.resumptionRecommendationNotification) { information in
            let context =
                information?[AVAudioSession.resumptionContextKey] as? AVAudioSession.ResumptionContext
            return [.interruptionEnded(shouldResume: context?.recommendation == .shouldResume)]
        }
        observe(AVAudioSession.routeChangeNotification) { information in
            let reason = information?[AVAudioSessionRouteChangeReasonKey] as? UInt
            let isRemoval = reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue
            return isRemoval ? [.outputRemoved, .routeChanged] : [.routeChanged]
        }
    }

    isolated deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private func observe(
        _ name: Notification.Name, changes: @escaping @Sendable ([AnyHashable: Any]?) -> [Change]
    ) {
        let observer = NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) {
            [weak self] notification in
            let changes = changes(notification.userInfo)
            Task { @MainActor in
                for change in changes { self?.report(change) }
            }
        }
        observers.append(observer)
    }
}
