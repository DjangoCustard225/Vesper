import Foundation

public enum ArtworkPrefetchWindow {
    public struct Row: Sendable {
        public let id: String
        public let items: [MediaItem]
        public init(id: String, items: [MediaItem]) {
            self.id = id
            self.items = items
        }
    }

    /// Only the first screen of a populated Home row, never an entire catalog: the next one, or the one
    /// `distance` rows ahead.
    public static func urls(
        rows: [Row], visibleRows: Set<String>, forward: Bool = true, posterCount: Int, distance: Int = 1
    ) -> [URL] {
        let populated = rows.filter { !$0.items.isEmpty }
        guard posterCount > 0, !populated.isEmpty else { return [] }
        let visible = populated.indices.filter { visibleRows.contains(populated[$0].id) }
        let index: Int
        if let first = visible.first, let last = visible.last {
            index = forward ? last + distance : first - distance
        } else {
            index = forward ? distance - 1 : populated.count - distance
        }
        guard populated.indices.contains(index) else { return [] }
        return posterURLs(populated[index].items.prefix(posterCount))
    }

    /// One viewport in the direction of travel, excluding already visible artwork: the next, or the one
    /// `distance` viewports ahead. `visible` holds the positions on screen, so the cost follows what is
    /// shown rather than how long the list has grown.
    public static func urls(
        items: [MediaItem], visible: [Int], forward: Bool = true, distance: Int = 1
    ) -> [URL] {
        guard let first = visible.min(), let last = visible.max(), first >= 0, last < items.count
        else { return [] }
        let count = visible.count
        let skipped = count * (distance - 1)
        let start = min(items.count, last + 1 + skipped), end = max(0, first - skipped)
        let indices =
            forward
            ? Array(start..<min(items.count, start + count))
            : Array((max(0, end - count)..<end).reversed())
        return posterURLs(indices.lazy.map { items[$0] })
    }

    private static func posterURLs(_ items: some Sequence<MediaItem>) -> [URL] {
        var seen = Set<URL>()
        return items.compactMap {
            guard let raw = $0.poster, let url = ArtworkURL.http(raw), seen.insert(url).inserted else {
                return nil
            }
            return url
        }
    }
}
