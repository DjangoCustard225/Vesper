import Foundation

/// What is drawn into a card's picture ahead of time, so that scrolling only moves it. Lengths are in
/// thousandths of the picture's width.
public enum ArtworkFinish: Hashable, Sendable {
    /// Rounded corners and an outline.
    case poster(corner: Int)
    /// A circle, for a person.
    case round
    /// An episode's still, shaded and blurred behind the caption at its foot, with rounded corners and an
    /// outline. `height` is the card's, and `caption` the caption's.
    case episode(corner: Int, height: Int, caption: Int)

    var identifier: String {
        switch self {
        case .poster(let corner): "r\(corner)"
        case .round: "o"
        case .episode(let corner, let height, let caption): "e\(corner)-\(height)-\(caption)"
        }
    }
}

/// Pixel dimensions rounded upward to share nearby layout sizes without losing display detail.
public struct ArtworkDecodeSize: Hashable, Sendable {
    public let width: Int
    public let height: Int
    /// Nil for a plain picture.
    public let finish: ArtworkFinish?

    public init?(width: Double, height: Double, scale: Double, finish: ArtworkFinish? = nil) {
        let pixels = [width * scale, height * scale]
        guard scale > 0, pixels.allSatisfy({ $0.isFinite && $0 > 0 && $0 <= 16_384 }) else { return nil }
        self.width = Int(ceil(pixels[0] / 32)) * 32
        self.height = Int(ceil(pixels[1] / 32)) * 32
        self.finish = finish
    }

    /// Aspect-fill requires enough pixels for both axes, including unusually cropped source artwork.
    public func maximumPixelSize(sourceWidth: Int, sourceHeight: Int) -> Int? {
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }
        let ratio = min(1, max(Double(width) / Double(sourceWidth), Double(height) / Double(sourceHeight)))
        return Int(ceil(Double(max(sourceWidth, sourceHeight)) * ratio))
    }

    public var cacheIdentifier: String { "\(width)x\(height)" + (finish?.identifier ?? "") }
}
