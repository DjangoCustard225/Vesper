import CoreImage
import ImageIO
import SwiftUI
import UIKit
import VesperCore

actor ArtworkPipeline {
    static let shared = ArtworkPipeline()
    private nonisolated let client = ArtworkDataClient.shared
    private nonisolated let memory = ImageMemoryCache(costLimit: 96 * 1024 * 1024, countLimit: 120)
    private var requests = SharedRequestPool<UIImage>()
    private var generation = UUID()
    private var clearingTask: Task<Void, Never>?
    private let preparation = PriorityRequestLimiter(limit: 2, prefetchLimit: 1)

    private init() {}

    nonisolated private func key(for url: URL, size: ArtworkDecodeSize?) -> String {
        (size?.cacheIdentifier ?? "original") + "|" + TMDBPictureSize.fitting(url, size).absoluteString
    }

    nonisolated func cachedImage(for url: URL, size: ArtworkDecodeSize? = nil) -> UIImage? {
        memory.image(for: key(for: url, size: size))
    }

    func clearMemory() async {
        memory.removeAll()
        BlurredArtworkCache.images.removeAll()
        await client.clearMemory()
    }

    /// Leaving the app: keep the most recent half, so coming back doesn't decode every poster again
    /// while the app still gives memory back to whatever runs in its place.
    nonisolated func trimForBackground() {
        memory.trim(to: 0.5)
        BlurredArtworkCache.images.trim(to: 0.5)
    }

    func clearCache() async {
        if let clearingTask {
            await clearingTask.value
            return
        }
        generation = UUID()
        let previous = requests
        requests = SharedRequestPool()
        memory.removeAll()
        let task = Task {
            await previous.cancelAll()
            await client.clearCache()
        }
        clearingTask = task
        await task.value
        clearingTask = nil
    }

    func image(
        for url: URL, size: ArtworkDecodeSize? = nil, priority: ArtworkPriority = .visible
    ) async throws -> UIImage {
        await clearingTask?.value
        try Task.checkCancellation()
        let key = key(for: url, size: size), url = TMDBPictureSize.fitting(url, size)
        if let image = memory.image(for: key) { return image }
        let client = client, preparation = preparation, token = generation
        do {
            return try await requests.value(
                for: key, priority: priority,
                onPromotion: {
                    await client.promote(url)
                    await preparation.promote(key)
                }
            ) { demand in
                let data: Data
                if DownloadFiles.isArtwork(url) {
                    data = try await Task.detached {
                        guard DownloadFiles.size(url) <= 12 * 1024 * 1024 else {
                            throw URLError(.cannotDecodeContentData)
                        }
                        return try Data(contentsOf: url, options: .mappedIfSafe)
                    }.value
                } else {
                    data = try await client.data(for: url, priority: demand.priority)
                }
                try Task.checkCancellation()
                let queued = ArtworkTimer()
                let (image, queueTime, decodeTime) = try await preparation.run(key: key, demand: demand) {
                    let queueTime = queued.milliseconds
                    let decoding = ArtworkTimer()
                    let image: UIImage
                    if let size, let thumbnail = Self.thumbnail(data, size: size) {
                        image = thumbnail
                    } else {
                        guard let original = UIImage(data: data) else {
                            throw URLError(.cannotDecodeContentData)
                        }
                        image = await original.byPreparingForDisplay() ?? original
                    }
                    return (image, queueTime, decoding.milliseconds)
                }
                try Task.checkCancellation()
                try await self.store(image, for: key, token: token)
                await DiagnosticRecorder.shared.recordArtwork(
                    .preparationQueue, milliseconds: queueTime, priority: demand.priority)
                await DiagnosticRecorder.shared.recordArtwork(
                    .preparation, milliseconds: decodeTime, priority: demand.priority)
                return image
            }
        } catch is CancellationError {
            try Task.checkCancellation()
            guard token != generation else { throw CancellationError() }
            return try await image(for: url, size: size, priority: priority)
        }
    }

    /// Downloads a picture likely to be wanted later without decoding it, which costs the processor and
    /// memory that pictures on screen need.
    func download(_ url: URL, size: ArtworkDecodeSize?) async {
        guard !DownloadFiles.isArtwork(url) else { return }
        _ = try? await client.data(for: TMDBPictureSize.fitting(url, size), priority: .prefetch)
    }

    private func store(_ image: UIImage, for key: String, token: UUID) throws {
        guard token == generation else { throw CancellationError() }
        memory.insert(image, for: key)
    }

    nonisolated private static func thumbnail(_ data: Data, size: ArtworkDecodeSize) -> UIImage? {
        guard
            let source = CGImageSourceCreateWithData(
                data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
            CGImageSourceGetCount(source) == 1,
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            let width = properties[kCGImagePropertyPixelWidth] as? Int,
            let height = properties[kCGImagePropertyPixelHeight] as? Int
        else { return nil }
        let orientation = properties[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        guard
            let maximum = size.maximumPixelSize(
                sourceWidth: rotated ? height : width, sourceHeight: rotated ? width : height)
        else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maximum,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map {
            UIImage(cgImage: $0)
        }
    }
}

private struct ArtworkPrefetchModifier: ViewModifier {
    /// Coming up next: made ready to show.
    let urls: [URL]
    /// Further away: only downloaded.
    let later: [URL]
    let size: ArtworkDecodeSize?
    @State private var active = false
    @State private var controller: ArtworkPrefetchController
    @State private var laterController: ArtworkPrefetchController

    init(urls: [URL], later: [URL], size: ArtworkDecodeSize?) {
        self.urls = urls
        self.later = later
        self.size = size
        _controller = State(initialValue: Self.makeController(size: size))
        _laterController = State(initialValue: Self.makeLaterController(size: size))
    }

    private static func makeController(size: ArtworkDecodeSize?) -> ArtworkPrefetchController {
        ArtworkPrefetchController(limit: 3) { url in
            _ = try? await ArtworkPipeline.shared.image(for: url, size: size, priority: .prefetch)
        }
    }

    private static func makeLaterController(size: ArtworkDecodeSize?) -> ArtworkPrefetchController {
        ArtworkPrefetchController(limit: 2) { await ArtworkPipeline.shared.download($0, size: size) }
    }

    func body(content: Content) -> some View {
        content
            .onAppear {
                active = true
                controller.update(urls)
                laterController.update(later)
            }
            .onChange(of: urls) { _, urls in if active { controller.update(urls) } }
            .onChange(of: later) { _, later in if active { laterController.update(later) } }
            .onChange(of: size) { _, size in
                controller.cancel()
                laterController.cancel()
                controller = Self.makeController(size: size)
                laterController = Self.makeLaterController(size: size)
                guard active else { return }
                controller.update(urls)
                laterController.update(later)
            }
            .onDisappear {
                active = false
                controller.cancel()
                laterController.cancel()
            }
    }
}

private struct TitlePagePreparation: ViewModifier {
    @Environment(AppStore.self) private var store
    let items: [MediaItem]

    func body(content: Content) -> some View {
        content.task(id: items.map(\.key)) {
            // A short pause, so titles only passed over while scrolling aren't fetched.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await store.prepareTitlePages(items)
        }
    }
}

extension View {
    /// Readies these titles' pages in the background, so they open with their artwork shown.
    func preparesTitlePages(_ items: [MediaItem]) -> some View {
        modifier(TitlePagePreparation(items: items))
    }

    func prefetchArtwork(_ urls: [URL], size: ArtworkDecodeSize? = nil, later: [URL] = []) -> some View {
        modifier(ArtworkPrefetchModifier(urls: urls, later: later, size: size))
    }
}

struct CachedArtworkImage<Content: View>: View {
    let url: URL?
    var decodeSize: ArtworkDecodeSize? = nil
    var fadesIn = false
    var retainsPreviousImage = false
    @ViewBuilder let content: (AsyncImagePhase) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase = AsyncImagePhase.empty
    private struct Request: Hashable {
        let url: URL?
        let size: ArtworkDecodeSize?
        /// Moves on when a failed picture is worth another try.
        let retry: Int
    }

    private var request: Request {
        Request(url: url, size: decodeSize, retry: retries)
    }
    @State private var loadedRequest: Request?
    @State private var retries = 0

    private var displayedPhase: AsyncImagePhase {
        // Once loading starts, phase owns presentation so a cache insertion cannot skip the fade.
        if loadedRequest == request { return phase }
        if let url, let image = ArtworkPipeline.shared.cachedImage(for: url, size: decodeSize) {
            return .success(Image(uiImage: image))
        }
        if retainsPreviousImage, phase.image != nil { return phase }
        return .empty
    }

    var body: some View {
        ZStack {
            content(displayedPhase)
                .id(displayedPhase.image != nil)
                .transition(fadesIn ? .opacity : .identity)
        }.task(id: request) {
            await load(request)
        }
        // Only a failed picture watches for the network or the app coming back, so loaded ones never
        // redraw for it. Failing, or loading, switches between zero and the count; only the count
        // moving on while the picture is still failed is a reason to try again.
        .onChange(of: phase.image == nil && phase.error != nil ? NetworkRecovery.shared.revision : 0) {
            previous, revision in
            if previous != 0, revision != 0 { retries += 1 }
        }
    }

    private func load(_ request: Request) async {
        guard let url else {
            withTransaction(Transaction(animation: nil)) {
                loadedRequest = nil
                phase = .empty
            }
            return
        }
        if let image = ArtworkPipeline.shared.cachedImage(for: url, size: decodeSize) {
            withTransaction(Transaction(animation: nil)) {
                loadedRequest = request
                phase = .success(Image(uiImage: image))
            }
            return
        }
        withTransaction(Transaction(animation: nil)) {
            loadedRequest = request
            if !retainsPreviousImage || phase.image == nil { phase = .empty }
        }
        var attempt = 0
        while !Task.isCancelled {
            do {
                let image = try await ArtworkPipeline.shared.image(for: url, size: decodeSize)
                guard !Task.isCancelled else { return }
                withAnimation(fadesIn && !reduceMotion ? .easeOut(duration: 0.22) : nil) {
                    phase = .success(Image(uiImage: image))
                }
                return
            } catch {
                guard !Task.isCancelled else { return }
                if ArtworkFailure.isPermanent(error) {
                    fail(error)
                    return
                }
                // A passing failure: keep the loading look and try again shortly, a few times.
                // After that the picture shows as failed until the network or the app comes back.
                guard let delay = ArtworkFailure.retryDelay(afterAttempt: attempt) else {
                    fail(error)
                    return
                }
                attempt += 1
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    private func fail(_ error: Error) {
        if !retainsPreviousImage || phase.image == nil { phase = .failure(error) }
    }
}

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

    private var key: String? {
        url.map { "\(amount)|\(wash?.key ?? "")|\($0.absoluteString)" }
    }

    var body: some View {
        ZStack {
            // The previous blur stays until the next is ready, so a change of artwork never flashes.
            if let image, loadedKey != nil {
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
            withAnimation(.easeOut(duration: 0.2)) {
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
    static let images = ImageMemoryCache(countLimit: 48)
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// Shrinks to a thumbnail, then blurs it; detail lost by shrinking is invisible under the blur.
    nonisolated static func render(_ source: UIImage, amount: CGFloat, wash: BlurWash? = nil) -> UIImage? {
        let width: CGFloat = 64
        guard source.size.width > 0, source.size.height > 0 else { return nil }
        let sourceAspect = source.size.width / source.size.height
        let aspect = wash?.aspect ?? sourceAspect
        let size = CGSize(width: width, height: max(1, (width / aspect).rounded()))
        // Aspect-fill the source into the thumbnail, centred, as the frame shows it.
        let scale = max(size.width / source.size.width, size.height / source.size.height)
        let drawn = CGSize(width: source.size.width * scale, height: source.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let thumbnail = UIGraphicsImageRenderer(size: size, format: format).image { _ in
            source.draw(
                in: CGRect(
                    x: (size.width - drawn.width) / 2, y: (size.height - drawn.height) / 2,
                    width: drawn.width, height: drawn.height))
        }
        guard let input = thumbnail.cgImage.map(CIImage.init(cgImage:)),
            let filter = CIFilter(name: "CIGaussianBlur")
        else { return nil }
        // Clamp first so the edges stay opaque instead of fading to transparent.
        filter.setValue(input.clampedToExtent(), forKey: kCIInputImageKey)
        filter.setValue(width * amount, forKey: kCIInputRadiusKey)
        guard var output = filter.outputImage?.cropped(to: input.extent) else { return nil }
        if let wash, wash.saturation != 1 || wash.dim > 0 {
            output = output.applyingFilter(
                "CIColorControls", parameters: [kCIInputSaturationKey: wash.saturation])
            let keep = 1 - min(max(wash.dim, 0), 1)
            output = output.applyingFilter(
                "CIColorMatrix",
                parameters: [
                    "inputRVector": CIVector(x: keep, y: 0, z: 0, w: 0),
                    "inputGVector": CIVector(x: 0, y: keep, z: 0, w: 0),
                    "inputBVector": CIVector(x: 0, y: 0, z: keep, w: 0),
                ])
        }
        guard let rendered = context.createCGImage(output, from: input.extent) else { return nil }
        guard let wash, wash.fades else { return UIImage(cgImage: rendered) }
        // Bake the fade into the alpha: clear above it, solid below.
        let faded = UIGraphicsImageRendererFormat()
        faded.scale = 1
        faded.opaque = false
        return UIGraphicsImageRenderer(size: size, format: faded).image { context in
            UIImage(cgImage: rendered).draw(in: CGRect(origin: .zero, size: size))
            guard
                let gradient = CGGradient(
                    colorsSpace: CGColorSpaceCreateDeviceRGB(),
                    colors: [UIColor(white: 0, alpha: 0).cgColor, UIColor(white: 0, alpha: 1).cgColor]
                        as CFArray,
                    locations: [0, 1])
            else { return }
            context.cgContext.setBlendMode(.destinationIn)
            context.cgContext.drawLinearGradient(
                gradient, start: CGPoint(x: 0, y: wash.fadeStart * size.height),
                end: CGPoint(x: 0, y: max(wash.fadeStart, wash.fadeEnd) * size.height),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        }
    }
}
