import Foundation

/// Whether the device is saving power or running hot, when work done only for looks, or ahead of need,
/// is left out. Views that read it are drawn again as it changes.
@MainActor @Observable final class PowerSaving {
    static let shared = PowerSaving()

    private(set) var isOn = PowerSaving.isNeeded

    private init() {
        for name in [
            Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification,
        ] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { PowerSaving.shared.update() }
            }
        }
    }

    private func update() {
        let isNeeded = Self.isNeeded
        if isNeeded != isOn { isOn = isNeeded }
    }

    private static var isNeeded: Bool {
        let device = ProcessInfo.processInfo
        return device.isLowPowerModeEnabled || device.thermalState == .serious
            || device.thermalState == .critical
    }
}
