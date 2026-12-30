import SwiftUI
import UIKit
import VesperCore

/// An episode card's measurements: with the text size, and larger on a wide window, as posters are.
///
/// The caption's height is worked out rather than measured once drawn, so a card is drawn once and its
/// picture can be made before it scrolls in.
struct EpisodeCardLayout: Hashable {
    static let cornerRadius: CGFloat = 14
    static let outline: CGFloat = 0.16
    static let spacing: CGFloat = 12
    static let captionTop: CGFloat = 12
    /// The caption's room at the foot is for the buttons.
    static let captionBottom: CGFloat = 58
    static let captionSpacing: CGFloat = 4
    static let overviewLines = 3
    static let overviewLineSpacing: CGFloat = 2

    let width: CGFloat
    let height: CGFloat
    private let captionHeight: CGFloat

    @MainActor private static var known: [Key: EpisodeCardLayout] = [:]
    private struct Key: Hashable {
        let isWide: Bool
        let textSize: UIContentSizeCategory
    }

    @MainActor static func fitting(posterWidth: CGFloat, textSize: UIContentSizeCategory) -> Self {
        let key = Key(isWide: posterWidth > Design.posterWidth, textSize: textSize)
        if let layout = known[key] { return layout }
        let layout = Self(isWide: key.isWide, textSize: textSize)
        known[key] = layout
        return layout
    }

    private init(isWide: Bool, textSize: UIContentSizeCategory) {
        let traits = UITraitCollection(preferredContentSizeCategory: textSize)
        // Rounded by the system to whole pixels, so the cards grow in a few steps.
        let scale = UIFontMetrics(forTextStyle: .body).scaledValue(for: 1, compatibleWith: traits)
        width = ((isWide ? 310 : 240) * scale).rounded()
        height = ((isWide ? 290 : 248) * scale).rounded()
        func line(_ style: UIFont.TextStyle) -> CGFloat {
            UIFont.preferredFont(forTextStyle: style, compatibleWith: traits).lineHeight
        }
        let overview =
            line(.subheadline) * CGFloat(Self.overviewLines)
            + Self.overviewLineSpacing * CGFloat(Self.overviewLines - 1)
        captionHeight =
            Self.captionTop + line(.caption1) + line(.headline) + overview + Self.captionSpacing * 2
            + Self.captionBottom
    }

    /// How the card's picture is drawn.
    func picture(scale: CGFloat) -> ArtworkDecodeSize? {
        ArtworkDecodeSize(
            // The largest text sizes make cards far larger than a still is sharp.
            width: width, height: height, scale: min(scale, 960 / width),
            finish: .episode(
                corner: PictureFinish.thousandths(Self.cornerRadius, of: width),
                height: PictureFinish.thousandths(height, of: width),
                caption: PictureFinish.thousandths(captionHeight, of: width)))
    }
}

/// The layout for where a view is shown.
struct EpisodeCardMetrics: DynamicProperty {
    @Environment(\.posterWidth) private var posterWidth
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.displayScale) private var displayScale

    @MainActor var layout: EpisodeCardLayout {
        .fitting(posterWidth: posterWidth, textSize: UIContentSizeCategory(textSize))
    }
    @MainActor var picture: ArtworkDecodeSize? { layout.picture(scale: displayScale) }
}
