import CoreImage
import SwiftUI
import UIKit
import VesperCore

/// A heavily blurred copy of an artwork, rendered once from a tiny thumbnail and cached.
/// A live `.blur` on a full-screen image is re-rendered by the GPU on every scroll frame;
/// this is a plain bitmap, so it moves for free.
struct BlurredArtwork: View {
    let url: URL?
    /// Blur radius as a fraction of the image's width.
    var amount: CGFloat = 0.1
    /// Cropping, colour and a fade baked into the bitmap, so none of it costs a live filter or
    /// mask, each an offscreen pass on every frame the screen redraws.
    var wash: BlurWash? = nil
    @State private var image: UIImage?
    @State private var loadedKey: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// One already in memory shows with the card, rather than a moment after it.
    private var drawn: UIImage? {
        if loadedKey == key { return image }
        return key.flatMap { BlurredArtworkCache.images.image(for: $0) } ?? image
    }

    private var key: String? {
        url.map { "\(amount)|\(wash?.key ?? "")|\($0.absoluteString)" }
    }

    var body: some View {
        ZStack {
            // The previous blur stays until the next is ready, so a change of artwork never flashes.
            if let image = drawn {
                Image(uiImage: image).resizable().interpolation(.medium).scaledToFill()
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: key) {
            guard let url, let key else {
                image = nil
                loadedKey = nil
                return
            }
            if let cached = BlurredArtworkCache.images.image(for: key) {
                image = cached
                loadedKey = key
                return
            }
            // The blur starts from a 64-pixel-wide thumbnail, so decoding the full image is wasted work.
            guard
                let source = try? await ArtworkPipeline.shared.image(
                    for: url, size: ArtworkDecodeSize(width: 128, height: 128, scale: 1)),
                !Task.isCancelled
            else {
                return
            }
            let amount = amount, wash = wash
            let blurred = await Task.detached(priority: .userInitiated) {
                BlurredArtworkCache.render(source, amount: amount, wash: wash)
            }.value
            guard !Task.isCancelled, let blurred else { return }
            BlurredArtworkCache.images.insert(blurred, for: key)
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                image = blurred
                loadedKey = key
            }
        }
    }
}

/// How a blurred artwork is cropped, toned and faded before it's cached.
struct BlurWash: Hashable, Sendable {
    /// The frame's width over its height. The bitmap is cropped to it, centred, so the fade
    /// lines up with the frame exactly.
    let aspect: CGFloat
    /// The fade from clear to solid, top to bottom, as fractions of the frame's height.
    var fadeStart: CGFloat = 0
    var fadeEnd: CGFloat = 0
    var saturation: CGFloat = 1
    /// How far the colours are darkened toward black, 0 to 1.
    var dim: CGFloat = 0

    init(aspect: CGFloat, fade: (CGFloat, CGFloat)? = nil, saturation: CGFloat = 1, dim: CGFloat = 0) {
        // Rounded so layout noise doesn't render a new bitmap.
        func round(_ value: CGFloat, _ step: CGFloat) -> CGFloat { (value / step).rounded() * step }
        self.aspect = round(max(0.05, aspect), 0.01)
        if let fade {
            fadeStart = round(min(max(0, fade.0), 1), 0.005)
            fadeEnd = round(min(max(fade.0, fade.1), 1), 0.005)
        }
        self.saturation = saturation
        self.dim = dim
    }

    var key: String { "\(aspect),\(fadeStart),\(fadeEnd),\(saturation),\(dim)" }
    var fades: Bool { fadeEnd > 0 }
}

enum BlurredArtworkCache {
    /// Each is only a few kilobytes, so a whole season's fit.
    static let images = ImageMemoryCache(countLimit: 400)
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Shrinks to a thumbnail, then blurs it; detail lost by shrinking is invisible under the blur.
    nonisolated static func render(_ source: UIImage, amount: CGFloat, wash: BlurWash? = nil) -> UIImage? {
        guard source.size.width > 0, source.size.height > 0 else { return nil }
        let width: CGFloat = 64
        let aspect = wash?.aspect ?? source.size.width / source.size.height
        let size = CGSize(width: width, height: max(1, (width / aspect).rounded()))
        guard let input = shrink(source, toFill: size).cgImage.map(CIImage.init(cgImage:)),
            var output = blur(input, radius: width * amount)
        else { return nil }
        if let wash { output = tone(output, wash) }
        guard let rendered = context.createCGImage(output, from: input.extent) else { return nil }
        let image = UIImage(cgImage: rendered)
        guard let wash, wash.fades else { return image }
        return fade(image, size: size, wash)
    }

    /// Fills the size, centred, as the frame shows it.
    private nonisolated static func shrink(_ source: UIImage, toFill size: CGSize) -> UIImage {
        let scale = max(size.width / source.size.width, size.height / source.size.height)
        let drawn = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let origin = CGPoint(x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            source.draw(in: CGRect(origin: origin, size: drawn))
        }
    }

    private nonisolated static func blur(_ image: CIImage, radius: CGFloat) -> CIImage? {
        guard let filter = CIFilter(name: "CIGaussianBlur") else { return nil }
        // Clamped first, so the edges stay opaque instead of fading to transparent.
        filter.setValue(image.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(radius, forKey: kCIInputRadiusKey)
        return filter.outputImage?.cropped(to: image.extent)
    }

    private nonisolated static func tone(_ image: CIImage, _ wash: BlurWash) -> CIImage {
        guard wash.saturation != 1 || wash.dim > 0 else { return image }
        let keep = 1 - min(max(wash.dim, 0), 1)
        return
            image
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: wash.saturation])
            .applyingFilter(
                "CIColorMatrix",
                parameters: [
                    "inputRVector": CIVector(x: keep, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: keep, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: keep, w: 0),
                ])
    }

    /// Makes the picture clear above the fade and solid below it.
    private nonisolated static func fade(_ image: UIImage, size: CGSize, _ wash: BlurWash) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            image.draw(in: CGRect(origin: .zero, size: size))
            let colors = [UIColor(white: 0, alpha: 0).cgColor, UIColor(white: 0, alpha: 1).cgColor]
            guard
                let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])
            else { return }
            context.cgContext.setBlendMode(.destinationIn)
            context.cgContext.drawLinearGradient(
                gradient, start: CGPoint(x: 0, y: wash.fadeStart * size.height),
                end: CGPoint(x: 0, y: max(wash.fadeStart, wash.fadeEnd) * size.height),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }
}
