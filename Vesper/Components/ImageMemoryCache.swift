import Synchronization
import UIKit

/// Decoded images kept in memory, least recently used dropped first. Unlike NSCache, iOS doesn't
/// empty it when the app goes to the background, so the first scroll after coming back finds the
/// posters already decoded. The app trims it on the way out and clears it on a memory warning.
/// Lookups take a lock, not an actor, so rendering never waits on other work.
final class ImageMemoryCache: Sendable {
    private struct Entry {
        let image: UIImage
        let cost: Int
        var used: UInt64
    }

    private struct State {
        var entries: [String: Entry] = [:]
        var totalCost = 0
        var clock: UInt64 = 0

        mutating func evict(toCost cost: Int, count: Int) {
            guard totalCost > cost || entries.count > count else { return }
            // Oldest first. A full sort is fine at these sizes (a few hundred entries at most).
            for (key, entry) in entries.sorted(by: { $0.value.used < $1.value.used }) {
                guard totalCost > cost || entries.count > count else { break }
                entries.removeValue(forKey: key)
                totalCost -= entry.cost
            }
        }
    }

    private let state = Mutex(State())
    private let costLimit: Int
    private let countLimit: Int

    init(costLimit: Int = .max, countLimit: Int) {
        self.costLimit = costLimit
        self.countLimit = countLimit
    }

    func image(for key: String) -> UIImage? {
        state.withLock { state in
            guard var entry = state.entries[key] else { return nil }
            state.clock += 1
            entry.used = state.clock
            state.entries[key] = entry
            return entry.image
        }
    }

    func insert(_ image: UIImage, for key: String) {
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 0
        state.withLock { state in
            state.clock += 1
            let entry = Entry(image: image, cost: cost, used: state.clock)
            if let old = state.entries.updateValue(entry, forKey: key) { state.totalCost -= old.cost }
            state.totalCost += cost
            state.evict(toCost: costLimit, count: countLimit)
        }
    }

    func removeAll() {
        state.withLock { $0 = State() }
    }

    /// Keeps the most recently used images up to this fraction of the limits.
    func trim(to fraction: Double) {
        state.withLock { state in
            let base = costLimit == .max ? state.totalCost : costLimit
            state.evict(toCost: Int(Double(base) * fraction), count: Int(Double(countLimit) * fraction))
        }
    }
}
