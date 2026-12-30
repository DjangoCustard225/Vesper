import UIKit

/// The parts of an app that SwiftUI has no way to say: rotation, external displays, and downloads that
/// finished while Vesper wasn't running.
@MainActor final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?
    ) -> UIInterfaceOrientationMask {
        OrientationLock.mask
    }

    /// A display connected by cable gets the scene delegate that lets the player show its video there.
    /// Other screens get an empty configuration, which SwiftUI fills in with its own delegate.
    func application(
        _ application: UIApplication, configurationForConnecting connectingSceneSession: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: connectingSceneSession.role)
        if connectingSceneSession.role == .windowExternalDisplayNonInteractive {
            configuration.delegateClass = ExternalDisplaySceneDelegate.self
        }
        return configuration
    }

    func application(
        _ application: UIApplication, handleEventsForBackgroundURLSession identifier: String,
        completionHandler: @escaping () -> Void
    ) {
        guard identifier == DownloadManager.sessionID else {
            completionHandler()
            return
        }
        DownloadManager.shared.backgroundCompletion = completionHandler
        DownloadManager.shared.start()
    }
}
