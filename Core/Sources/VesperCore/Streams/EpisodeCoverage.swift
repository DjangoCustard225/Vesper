import Foundation

/// Which of a show's episodes a name says it holds: "S01E02", "S01E01-E10", "S01", "S01-S03" or "Season 1".
struct EpisodeCoverage: Equatable {
    private let seasons: ClosedRange<Int>
    /// Nil for all of them.
    private let episodes: ClosedRange<Int>?

    /// More than a double or triple episode.
    var isPack: Bool { episodes.map { $0.count > 3 } ?? true }

    func includes(season: Int, episode: Int) -> Bool {
        seasons.contains(season) && episodes?.contains(episode) != false
    }

    /// Nil when it says nothing about it.
    init?(_ name: String) {
        let name = name.lowercased()
        let words = name.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        /// Whether the next word ends a range that this one starts, as in "S01-S03".
        func isRange(_ index: Int) -> Bool {
            ["-", " - "].contains { name.contains(words[index] + $0 + words[index + 1]) }
        }
        for (index, word) in words.enumerated() {
            let next = index + 1 < words.count ? words[index + 1] : ""
            if word == "season" || word == "seasons", let season = Self.number(next) {
                let after = words.dropFirst(index + 2)
                if after.first == "episode", let episode = Self.number(after.dropFirst().first ?? "") {
                    self.init(season...season, episode...episode)
                } else if let last = Self.number(after.first ?? ""), last > season, isRange(index + 1) {
                    self.init(season...last, nil)
                } else {
                    self.init(season...season, nil)
                }
                return
            }
            guard let (season, listed) = Self.numbering(word) else { continue }
            if let first = listed.min(), let last = listed.max() {
                // "E10" after it, or "10" when a dash says it belongs.
                let end =
                    Self.number(next, after: "e")
                    ?? (!next.isEmpty && next.count < 4 && isRange(index) ? Self.number(next) : nil)
                self.init(season...season, first...max(last, end ?? last))
            } else if let episode = Self.number(next, after: "e") {
                self.init(season...season, episode...episode)
            } else if let last = Self.number(next, after: "s"), last > season, isRange(index) {
                self.init(season...last, nil)
            } else {
                self.init(season...season, nil)
            }
            return
        }
        return nil
    }

    private init(_ seasons: ClosedRange<Int>, _ episodes: ClosedRange<Int>?) {
        self.seasons = seasons
        self.episodes = episodes
    }

    /// The season and episodes in "s01e02", "s01e02e03" or "s01".
    private static func numbering(_ word: String) -> (season: Int, episodes: [Int])? {
        guard word.first == "s" else { return nil }
        let parts = word.dropFirst().split(separator: "e", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { number(String($0)) }
        guard numbers.count == parts.count, let season = numbers.first else { return nil }
        return (season, Array(numbers.dropFirst()))
    }

    private static func number(_ word: String, after letter: Character) -> Int? {
        word.first == letter ? number(String(word.dropFirst())) : nil
    }

    private static func number(_ word: String) -> Int? {
        (1...4).contains(word.count) && word.allSatisfy(\.isNumber) ? Int(word) : nil
    }
}
