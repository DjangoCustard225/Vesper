import ImageIO
import Synchronization
import UIKit
import VesperCore

/// A picture as a view asks for it.
private struct PictureRequest: Hashable, Sendable {
    let url: URL
    let size: ArtworkDecodeSize?
}

/// Every picture in the app comes from here. Each is looked for in memory, then on disk or the server,
/// and views asking for the same one share the work.
///
/// Pictures on screen go first. When one that was only being fetched ahead comes into view, its request
/// is promoted.
actor ArtworkPipeline {
    static let shared = ArtworkPipeline()
    private nonisolated let client = ArtworkDataClient.shared
    /// Room for many screens of posters, by how much memory the device has, so scrolling back over them
    /// finds them ready. An iPad shows some forty at a time, and used to decode them again each way.
    private nonisolated let memory = ImageMemoryCache(
        costLimit: min(max(Int(ProcessInfo.processInfo.physicalMemory / 32), 96 << 20), 256 << 20),
        countLimit: 800)
    /// Each picture's name in the cache. Working it out takes the address apart, and a card asks for it
    /// every time it's drawn.
    private nonisolated let keys = Mutex<[PictureRequest: String]>([:])
    private var requests = SharedRequestPool<UIImage>()
    private var generation = UUID()
    private var clearingTask: Task<Void, Never>?
    private let preparation = PriorityRequestLimiter(limit: 3, prefetchLimit: 1)

    private init() {}

    nonisolated private func key(for url: URL, size: ArtworkDecodeSize?) -> String {
        let request = PictureRequest(url: url, size: size)
        if let key = keys.withLock({ $0[request] }) { return key }
        let key =
            (size?.cacheIdentifier ?? "original") + "|" + TMDBPictureSize.fitting(url, size).absoluteString
        keys.withLock {
            if $0.count >= 4096 { $0.removeAll(keepingCapacity: true) }
            $0[request] = key
        }
        return key
    }

    nonisolated func cachedImage(for url: URL, size: ArtworkDecodeSize? = nil) -> UIImage? {
        memory.image(for: key(for: url, size: size))
    }

    func clearMemory() async {
        memory.removeAll()
        BlurredArtworkCache.images.removeAll()
        await client.clearMemory()
    }

    /// Leaving the app, or starting a video: keep the last few screens, so coming back doesn't decode
    /// every poster again, and give the rest of the memory to whatever runs instead.
    nonisolated func keepRecent() { memory.trim(toCost: 48 << 20) }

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

    /// The picture at the size it will be shown, ready to draw.
    func image(
        for url: URL, size: ArtworkDecodeSize? = nil, priority: ArtworkPriority = .visible
    ) async throws -> UIImage {
        await clearingTask?.value
        try Task.checkCancellation()
        let key = key(for: url, size: size), url = TMDBPictureSize.fitting(url, size)
        if let image = memory.image(for: key) { return image }
        let client = client, preparation = preparation
        // Changes when the cache is cleared, so a picture from before isn't put back in it.
        let token = generation
        do {
            return try await requests.value(
                for: key, priority: priority,
                onPromotion: {
                    await client.promote(url)
                    await preparation.promote(key)
                }
            ) { demand in
                let data = try await self.data(for: url, priority: demand.priority)
                try Task.checkCancellation()
                let queued = ArtworkTimer()
                let (image, queueTime, decodeTime) = try await preparation.run(key: key, demand: demand) {
                    let queueTime = queued.milliseconds
                    let decoding = ArtworkTimer()
                    let image = try await Self.decode(data, size: size)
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

    /// A picture's file, from a download's own copy or the server.
    private nonisolated func data(for url: URL, priority: ArtworkPriority) async throws -> Data {
        guard DownloadFiles.isArtwork(url) else { return try await client.data(for: url, priority: priority) }
        return try await Task.detached {
            guard DownloadFiles.size(url) <= 12 * 1024 * 1024 else {
                throw URLError(.cannotDecodeContentData)
            }
            return try Data(contentsOf: url, options: .mappedIfSafe)
        }.value
    }

    /// The picture, decoded at the size it is shown and with a card's finish if it has one, so nothing
    /// is left to do while scrolling.
    private nonisolated static func decode(_ data: Data, size: ArtworkDecodeSize?) async throws -> UIImage {
        let image: UIImage
        if let size, let thumbnail = thumbnail(data, size: size) {
            image = thumbnail
        } else {
            guard let original = UIImage(data: data) else { throw URLError(.cannotDecodeContentData) }
            image = await original.byPreparingForDisplay() ?? original
        }
        return size.flatMap { PictureFinish.draw(image, size: $0) } ?? image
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
