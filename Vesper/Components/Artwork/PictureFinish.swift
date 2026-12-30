import SwiftUI
import UIKit
import VesperCore

/// Cards' pictures drawn whole, corners, shading and outline included, away from the screen.
///
/// Clipped, shaded and outlined as they're shown, each card is several layers the graphics chip cuts and
/// blends on every frame, and an iPad shows some forty at once. Drawn beforehand, each is one picture
/// that only moves.
enum PictureFinish {
    /// A length as `ArtworkFinish` keeps it, the same whatever size the picture is drawn at.
    static func thousandths(_ length: CGFloat, of width: CGFloat) -> Int {
        Int((length / max(width, 1) * 1000).rounded())
    }

    /// Nil when the size asks for a plain picture.
    static func draw(_ picture: UIImage, size: ArtworkDecodeSize) -> UIImage? {
        guard let finish = size.finish, let source = picture.cgImage else { return nil }
        let width = CGFloat(size.width)
        switch finish {
        case .poster(let corner): return poster(source, width: width, corner: corner)
        case .round: return round(source, width: width)
        case .episode(let corner, let height, let caption):
            return episode(
                picture, source, size: CGSize(width: width, height: part(height, of: width).rounded()),
                corner: part(corner, of: width), caption: part(caption, of: width))
        }
    }

    private static func part(_ thousandths: Int, of width: CGFloat) -> CGFloat {
        width * CGFloat(thousandths) / 1000
    }

    private static func poster(_ source: CGImage, width: CGFloat, corner: Int) -> UIImage? {
        let radius = part(corner, of: width)
        let canvas = PictureCanvas(size: CGSize(width: width, height: width * 3 / 2))
        canvas?.clipped(to: canvas?.card(radius: radius)) { $0.fill(with: source) }
        canvas?.outline(
            radius: radius, pointsToPixels: radius / Design.posterCornerRadius, opacity: PosterFinish.outline)
        return canvas?.image
    }

    private static func round(_ source: CGImage, width: CGFloat) -> UIImage? {
        let canvas = PictureCanvas(size: CGSize(width: width, height: width))
        canvas?.clipped(to: canvas.map { CGPath(ellipseIn: $0.bounds, transform: nil) }) {
            $0.fill(with: source)
        }
        return canvas?.image
    }

    private static func episode(
        _ picture: UIImage, _ source: CGImage, size: CGSize, corner: CGFloat, caption: CGFloat
    ) -> UIImage? {
        let scale = corner / EpisodeCardLayout.cornerRadius
        // A frosted strip behind the caption: the still, blurred, fading in just above the text.
        let strip = min(size.height, caption + 24 * scale)
        let top = (size.height - strip) / size.height
        let wash = BlurWash(
            aspect: size.width / size.height, fade: (top, top + 0.25 * strip / size.height), saturation: 1.2,
            dim: 0.25)
        let blur = BlurredArtworkCache.render(picture, amount: 0.06, wash: wash)?.cgImage
        let canvas = PictureCanvas(size: size)
        canvas?.clipped(to: canvas?.card(radius: corner)) {
            $0.fill(with: source)
            $0.darkenTowardsFoot(to: 0.35)
            if let blur { $0.fill(with: blur) }
        }
        canvas?.outline(radius: corner, pointsToPixels: scale, opacity: EpisodeCardLayout.outline)
        return canvas?.image
    }
}

/// A bitmap in the screen's own layout, so it's shown without being converted first.
private struct PictureCanvas {
    let bounds: CGRect
    private let context: CGContext

    init?(size: CGSize) {
        guard
            let context = CGContext(
                data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                    | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        self.context = context
        bounds = CGRect(origin: .zero, size: size)
    }

    var image: UIImage? { context.makeImage().map { UIImage(cgImage: $0) } }

    func card(radius: CGFloat, inset: CGFloat = 0) -> CGPath {
        RoundedRectangle(cornerRadius: max(0, radius - inset), style: .continuous)
            .path(in: bounds.insetBy(dx: inset, dy: inset)).cgPath
    }

    func clipped(to shape: CGPath?, draw: (PictureCanvas) -> Void) {
        guard let shape else { return }
        context.saveGState()
        context.addPath(shape)
        context.clip()
        draw(self)
        context.restoreGState()
    }

    /// Covers the canvas with the picture, centred, as `scaledToFill` does.
    func fill(with picture: CGImage) {
        let width = CGFloat(picture.width), height = CGFloat(picture.height)
        let scale = max(bounds.width / width, bounds.height / height)
        let drawn = CGSize(width: width * scale, height: height * scale)
        context.draw(
            picture,
            in: CGRect(
                x: (bounds.width - drawn.width) / 2, y: (bounds.height - drawn.height) / 2,
                width: drawn.width, height: drawn.height))
    }

    func darkenTowardsFoot(to opacity: CGFloat) {
        let colors = [UIColor(white: 0, alpha: 0).cgColor, UIColor(white: 0, alpha: opacity).cgColor]
        guard
            let gradient = CGGradient(
                colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])
        else { return }
        // A bitmap's origin is at its foot.
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: bounds.maxY), end: .zero, options: [])
    }

    /// Half a point wide, just inside the edge.
    func outline(radius: CGFloat, pointsToPixels: CGFloat, opacity: CGFloat) {
        let line = max(1, pointsToPixels / 2)
        context.addPath(card(radius: radius, inset: line / 2))
        context.setStrokeColor(UIColor(white: 1, alpha: opacity).cgColor)
        context.setLineWidth(line)
        context.strokePath()
    }
}
