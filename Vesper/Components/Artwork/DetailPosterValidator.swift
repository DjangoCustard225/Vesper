import UIKit
import VesperCore
import Vision

/// Provider language tags alone cannot establish whether artwork contains a title.
actor DetailPosterValidator {
    private let cache: ResponseCache
    private var memory: [String: Bool] = [:]
    private let requests = SharedRequestPool<Bool>()
    private var generation = UUID()
    /// One poster at a time ahead of need, with room kept for the page someone has just opened.
    private let readers = PriorityRequestLimiter(limit: 2, prefetchLimit: 1)
    /// A picture's address always leads to the same picture, so the answer holds.
    private static let lifetime: TimeInterval = 365 * 24 * 3600

    init(cache: ResponseCache) { self.cache = cache }

    /// Reading a poster runs a neural network, the heaviest thing Vesper does outside of playing a video.
    /// One looked at ahead of time (`.prefetch`) is read in the background, when nothing is being
    /// scrolled, and dropped part-way if its title goes out of view.
    func isTextless(_ raw: String, priority: ArtworkPriority = .visible) async throws -> Bool {
        let key = "textless-v1:" + raw
        if let result = memory[key] { return result }
        let generation = generation, cache = cache
        let result = try await requests.value(
            for: key, priority: priority, onPromotion: { [readers] in await readers.promote(key) }
        ) { [self] demand in
            if let saved = await cache.value(Bool.self, key: key, ttl: Self.lifetime), saved.isFresh {
                return saved.value
            }
            let token = await cache.token()
            let url = try AddonURL.http(raw)
            // Text that matters stays legible at this size, and decoding and reading a ~2000×3000
            // original first was most of the wait before a title page showed its poster.
            let image = try await ArtworkPipeline.shared.image(
                for: url, size: ArtworkDecodeSize(width: 640, height: 960, scale: 1),
                priority: demand.priority)
            if demand.priority == .prefetch { await UserIdle.untilNotTracking() }
            try Task.checkCancellation()
            let result = try await self.readers.run(key: key, demand: demand) {
                try await Self.hasNoText(image)
            }
            try Task.checkCancellation()
            await cache.save(result, key: key, token: token)
            return result
        }
        try Task.checkCancellation()
        guard generation == self.generation else { throw CancellationError() }
        if memory.count >= 200 { memory.removeAll() }
        memory[key] = result
        return result
    }

    private nonisolated static func hasNoText(_ image: UIImage) async throws -> Bool {
        guard let image = image.cgImage else { return false }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true
        request.minimumTextHeight = 0.012
        // Vision allows a request to be cancelled from elsewhere while it runs.
        nonisolated(unsafe) let running = request
        try await withTaskCancellationHandler {
            try VNImageRequestHandler(cgImage: image).perform([running])
        } onCancel: {
            running.cancel()
        }
        return !(request.results ?? []).contains { observation in
            guard let text = observation.topCandidates(1).first, text.confidence >= 0.3 else { return false }
            return text.string.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.count >= 2
        }
    }

    func clearCache() async throws {
        generation = UUID()
        memory.removeAll()
        await requests.cancelAll()
        try await cache.removeAll()
    }
}
