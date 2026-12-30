import SwiftUI
import UIKit
import VesperCore

/// The lower part of a phone's title page header: the artwork melts into one flat, dark shade of its own
/// colour, which the title, buttons and description sit on, and which ends in a clean edge.
struct HeaderPanel: View {
    /// The artwork, whose colour the panel takes.
    let url: URL?
    let decodeSize: ArtworkDecodeSize?
    /// Where the shade starts to show and where it is solid, in points from the top.
    let fade: ClosedRange<CGFloat>
    let height: CGFloat

    var body: some View {
        let tone = HeaderPanelTone.color(for: url, decodeSize: decodeSize)
        LinearGradient(stops: stops(tone), startPoint: .top, endPoint: .bottom)
    }

    /// Eased at both ends, so there is no line where it starts or settles.
    private func stops(_ tone: Color) -> [Gradient.Stop] {
        let start = fade.lowerBound / max(height, 1), end = fade.upperBound / max(height, 1)
        return (0...8).map { step in
            let along = CGFloat(step) / 8
            let eased = along * along * (3 - 2 * along)
            return Gradient.Stop(color: tone.opacity(eased), location: min(1, start + (end - start) * along))
        }
    }
}

/// Keeps the panel with the text on it, while the artwork behind drifts up at its slower pace.
struct HeaderPanelMotion: ViewModifier {
    let offset: ImmersiveScrollOffset
    let parallax: Bool

    func body(content: Content) -> some View {
        content.offset(y: parallax ? -max(0, offset.value) * (1 - ImmersiveScrollOffset.drift) : 0)
    }
}

/// The dark shade an artwork gives its panel.
@MainActor private enum HeaderPanelTone {
    private static let plain = Color(white: 0.1)
    private static var known: [URL: Color] = [:]

    static func color(for url: URL?, decodeSize: ArtworkDecodeSize?) -> Color {
        guard let url else { return plain }
        if let color = known[url] { return color }
        guard let image = ArtworkPipeline.shared.cachedImage(for: url, size: decodeSize),
            let average = average(of: image)
        else { return plain }
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        average.getHue(&hue, saturation: &saturation, brightness: nil, alpha: nil)
        // Always as dark, whatever the artwork, so white text reads the same on every page.
        let color = Color(hue: hue, saturation: min(0.3, saturation * 0.6), brightness: 0.115)
        if known.count >= 400 { known = [:] }
        known[url] = color
        return color
    }

    /// The average colour of the artwork's lower half, which the panel takes over from.
    private static func average(of image: UIImage) -> UIColor? {
        guard let picture = image.cgImage,
            let lower = picture.cropping(
                to: CGRect(
                    x: 0, y: picture.height / 2, width: picture.width,
                    height: max(1, picture.height / 2)))
        else { return nil }
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let drawn = pixels.withUnsafeMutableBytes { bytes in
            guard
                let context = CGContext(
                    data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8,
                    bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(lower, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        guard drawn else { return nil }
        func mean(_ channel: Int) -> CGFloat {
            let total = stride(from: channel, to: pixels.count, by: 4).reduce(0) { $0 + Int(pixels[$1]) }
            return CGFloat(total) / CGFloat(side * side * 255)
        }
        return UIColor(red: mean(0), green: mean(1), blue: mean(2), alpha: 1)
    }
}
