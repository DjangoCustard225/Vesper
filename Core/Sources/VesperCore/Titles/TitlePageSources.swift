import Foundation

/// Which saved answers each title's page was made from, so a refreshed one only drops the pages that
/// used it.
public struct TitlePageSources: Sendable {
    /// Title keys, by the cache ID of an answer.
    private var titles: [String: Set<String>] = [:]

    public init() {}

    /// Note it before the answers are asked for, as one can be refreshed at any moment after.
    public mutating func note(_ title: String, madeFrom cacheIDs: [String?]) {
        for id in cacheIDs.compactMap({ $0 }) { titles[id, default: []].insert(title) }
    }

    public func titles(madeFrom cacheID: String) -> Set<String> { titles[cacheID] ?? [] }

    public mutating func removeAll() { titles = [:] }
}
