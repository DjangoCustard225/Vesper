import UIKit

/// Short haptics for actions and their outcomes. iOS skips them when System Haptics is off.
@MainActor
enum Haptics {
    enum Kind {
        /// A small confirmation, such as a skip or removing a title.
        case light
        /// A larger jump, such as Skip Intro.
        case medium
        /// A hard stop at the end of a range.
        case limit
        case success
        case error
        /// A choice moving to another option, such as a season or track.
        case selection
    }

    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let notification = UINotificationFeedbackGenerator()
    private static let selectionGenerator = UISelectionFeedbackGenerator()

    static func play(_ kind: Kind) {
        switch kind {
        case .light: light.impactOccurred()
        case .medium: medium.impactOccurred()
        case .limit: rigid.impactOccurred()
        case .success: notification.notificationOccurred(.success)
        case .error: notification.notificationOccurred(.error)
        case .selection: selectionGenerator.selectionChanged()
        }
    }
}
