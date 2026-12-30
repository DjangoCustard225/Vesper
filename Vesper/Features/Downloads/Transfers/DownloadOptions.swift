import Foundation
import Observation

/// Settings for every download, wherever it comes from.
@MainActor @Observable final class DownloadOptions {
    static let shared = DownloadOptions()
    // Both were for Usenet alone at first, and are still saved under those names.
    private static let awakeKey = "usenetKeepAwake", notificationsKey = "usenetNotifications"

    /// Keeps the screen on for downloads that stop when it locks.
    var keepAwake: Bool { didSet { UserDefaults.standard.set(keepAwake, forKey: Self.awakeKey) } }
    var notifications: Bool {
        didSet { UserDefaults.standard.set(notifications, forKey: Self.notificationsKey) }
    }

    private init() {
        keepAwake = UserDefaults.standard.object(forKey: Self.awakeKey) as? Bool ?? true
        notifications = UserDefaults.standard.bool(forKey: Self.notificationsKey)
    }
}
