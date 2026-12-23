import CoreImage
import UIKit
import VesperCore

/// Two colours a tile's picture is toned in: its light parts take the first at the top of the tile and
/// the second at the bottom, and its shadows stay black.
struct BrowseTint: Hashable, Sendable {
    let top: UIColor
    let bottom: UIColor

    init(_ top: UInt32, _ bottom: UInt32) {
        func color(_ hex: UInt32) -> UIColor {
            UIColor(
                red: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255,
                blue: CGFloat(hex & 255) / 255, alpha: 1)
        }
        self.top = color(top)
        self.bottom = color(bottom)
    }
}

/// Tiles are toned once into a plain picture and kept, so scrolling them costs nothing extra.
enum BrowseTileArtwork {
    private static let images = ImageMemoryCache(countLimit: 40)
    // The colours are mixed as they are written, without converting to linear light.
    private static let context = CIContext(options: [
        .cacheIntermediates: false, .workingColorSpace: NSNull(),
    ])

    static func picture(_ url: URL, size: ArtworkDecodeSize?, tint: BrowseTint?) async -> UIImage? {
        let key = "\(tint.map { String($0.hashValue) } ?? "")|\(url.absoluteString)"
        if let image = images.image(for: key) { return image }
        guard let source = try? await ArtworkPipeline.shared.image(for: url, size: size) else { return nil }
        guard let tint else { return source }
        let toned = await Task.detached(priority: .userInitiated) { tone(source, tint) }.value
        if let toned { images.insert(toned, for: key) }
        return toned
    }

    private static func tone(_ image: UIImage, _ tint: BrowseTint) -> UIImage? {
        guard let source = image.cgImage else { return nil }
        let input = CIImage(cgImage: source), height = input.extent.height
        let (dark, light) = range(of: source)
        let gain = 1 / max(0.2, light - dark)
        let grey = CIVector(x: 0.299 * gain, y: 0.587 * gain, z: 0.114 * gain, w: 0)
        let picture = input.applyingFilter(
            "CIColorMatrix",
            parameters: [
                "inputRVector": grey, "inputGVector": grey, "inputBVector": grey,
                "inputBiasVector": CIVector(x: -dark * gain, y: -dark * gain, z: -dark * gain, w: 0),
            ]
        ).applyingFilter("CIColorClamp")
        // Core Image counts height from the bottom.
        guard
            let gradient = CIFilter(
                name: "CILinearGradient",
                parameters: [
                    "inputPoint0": CIVector(x: 0, y: height * 0.95), "inputColor0": CIColor(color: tint.top),
                    "inputPoint1": CIVector(x: 0, y: height * 0.3),
                    "inputColor1": CIColor(color: tint.bottom),
                ])?.outputImage
        else { return nil }
        let toned = picture.applyingFilter(
            "CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: gradient])
        return context.createCGImage(toned, from: input.extent).map(UIImage.init(cgImage:))
    }

    /// How dark and light the picture really gets, ignoring stray pixels, so a dim one is as vivid as the
    /// rest.
    private static func range(of image: CGImage) -> (dark: CGFloat, light: CGFloat) {
        let width = 40, height = 60
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn = pixels.withUnsafeMutableBytes { buffer in
            guard
                let context = CGContext(
                    data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                    bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                    bitmapInfo: CGImageAlphaInfo.none.rawValue)
            else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return (0, 1) }
        pixels.sort()
        let edge = pixels.count / 100
        return (CGFloat(pixels[edge]) / 255, CGFloat(pixels[pixels.count - 1 - edge]) / 255)
    }
}
