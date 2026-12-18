import SwiftUI
import TipKit

/// Points out that titles have more options on a long press. Shown once, until dismissed or until
/// one of those options is used.
struct TitleOptionsTip: Tip {
    var title: Text { Text("More Options") }
    var message: Text? {
        Text("Press and hold a title to mark it watched, add it to your library, and more.")
    }
    var image: Image? { Image(systemName: "hand.tap") }
}

enum AppTips {
    static func configure() {
        try? Tips.configure([.displayFrequency(.immediate)])
    }

    /// Someone found the options, so the tip has nothing left to teach.
    static func usedTitleOptions() {
        TitleOptionsTip().invalidate(reason: .actionPerformed)
    }
}
