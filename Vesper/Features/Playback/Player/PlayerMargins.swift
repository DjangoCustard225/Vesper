import CoreGraphics

/// Space between the player's controls and the edges of its window, on top of the safe area.
struct PlayerMargins {
    /// Too narrow for anything between the buttons at the top, such as a small iPad window.
    let isNarrow: Bool
    let side: CGFloat
    let top: CGFloat
    let bottom: CGFloat

    /// The height an open section has under its button.
    let section: CGFloat
    private let sectionButtons: CGFloat

    /// Clear of the timeline and settings button over it, where subtitles sit.
    var aboveControls: CGFloat { bottom + sectionButtons + 102 }
    /// Right on the timeline, level with the settings button, where Skip Intro and other notes sit.
    var onTimeline: CGFloat { bottom + sectionButtons + PlayerTimelineBar.height }

    /// `hasSections` leaves room for the buttons under the timeline.
    @MainActor init(_ size: CGSize, hasSections: Bool) {
        isNarrow = size.width < 620
        section = size.height < 500 ? 172 : 236
        sectionButtons = hasSections ? PlayerSectionButtons.height : 0
        if OrientationLock.turnsFreely {
            // An iPad has no safe area at its sides, so all of the space there comes from here, the
            // same either way up. A small window keeps its buttons level with the window's own.
            side = isNarrow ? 16 : 24
            top = isNarrow ? 12 : 16
            bottom = 8
        } else {
            // On its side, an iPhone's safe area already holds the controls well in.
            side = size.width > size.height ? 10 : 16
            top = 12
            bottom = hasSections ? 4 : 20
        }
    }
}
