import UIKit

/// What lies over the app's pages, such as a sheet or the player, which SwiftUI doesn't tell the pages
/// under it.
@MainActor enum PageCover {
    static var isShowing: Bool { !covered.isEmpty }

    /// Closes all of it and then does `open`, so a page opened from outside the app isn't left behind a
    /// video. A video's place is saved as it closes.
    static func close(then open: () -> Void) async {
        // An episode still being looked for is given up, before its page has been seen.
        if ScreenCurtain.shared.isWaiting {
            for page in covered { page.dismiss(animated: false) }
            await waitUntilClosed()
            open()
            await ScreenCurtain.shared.giveWay()
            return
        }
        for page in covered {
            guard let scene = page.view.window?.windowScene, OrientationLock.canTurnUpright(scene) else {
                page.dismiss(animated: true)
                continue
            }
            await OrientationLock.turnUpright(scene) {
                page.dismiss(animated: false)
                await waitUntilClosed()
                open()
            }
            return
        }
        await waitUntilClosed()
        open()
    }

    /// SwiftUI can't open anything new until the last of it has gone.
    private static func waitUntilClosed() async {
        for _ in 0..<40 where isShowing { try? await Task.sleep(for: .milliseconds(50)) }
    }

    /// The bottom page of each window that has something over it.
    private static var covered: [UIViewController] {
        UIApplication.shared.connectedScenes.compactMap {
            ($0 as? UIWindowScene)?.keyWindow?.rootViewController
        }
        .filter { $0.presentedViewController != nil }
    }
}
