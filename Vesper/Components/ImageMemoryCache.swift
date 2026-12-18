import UIKit

/// Decoded images kept in memory, least recently used dropped first. Unlike NSCache, iOS doesn't
/// empty it when the app goes to the background, so the first scroll after coming back finds the
/// posters already decoded. The app trims it on the way out and clears it on a memory warning.
/// Lookups take a lock, not an actor, so rendering never waits on other work.
final class ImageMemoryCache: @unchecked Sendable {
    private struct Entry {
        let image: UIImage
        let cost: Int
        var used: UInt64
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var totalCost = 0
    private var clock: UInt64 = 0
    private let costLimit: Int
    private let countLimit: Int

    init(costLimit: Int = .max, countLimit: Int) {
        self.costLimit = costLimit
        self.countLimit = countLimit
    }

    func image(for key: String) -> UIImage? {
        lock.lock()
        defer { lock.unlock() }
        guard var entry = entries[key] else { return nil }
        clock += 1
        entry.used = clock
        entries[key] = entry
        return entry.image
    }

    func insert(_ image: UIImage, for key: String) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        lock.lock()
        defer { lock.unlock() }
        clock += 1
        if let old = entries.updateValue(Entry(image: image, cost: cost, used: clock), forKey: key) {
            totalCost -= old.cost
        }
        totalCost += cost
        evict(toCost: costLimit, count: countLimit)
    }

    func removeAll() {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll()
        totalCost = 0
    }

    /// Keeps the most recently used images up to this fraction of the limits.
    func trim(to fraction: Double) {
        lock.lock()
        defer { lock.unlock() }
        let cost = costLimit == .max ? Int(Double(totalCost) * fraction) : Int(Double(costLimit) * fraction)
        evict(toCost: cost, count: Int(Double(countLimit) * fraction))
    }

    private func evict(toCost cost: Int, count: Int) {
        guard totalCost > cost || entries.count > count else { return }
        // Oldest first. A full sort is fine at these sizes (a few hundred entries at most).
        for (key, entry) in entries.sorted(by: { $0.value.used < $1.value.used }) {
            guard totalCost > cost || entries.count > count else { break }
            entries.removeValue(forKey: key)
            totalCost -= entry.cost
        }
    }
}
