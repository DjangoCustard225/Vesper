import Foundation

/// How large a source says its episode is, to tell a small copy from a large one by the same group.
enum EpisodeSize {
    /// Nil when it isn't given, or is that of a whole season.
    static func bytes(of option: StreamOption, named name: ReleaseName) -> Int64? {
        name.isPack || option.nzbRelease?.isSeasonPack == true ? nil : total(of: option)
    }

    /// Whatever size is given, a whole season's too.
    static func total(of option: StreamOption) -> Int64? {
        if let size = option.nzbRelease?.size ?? option.source.behaviorHints?.videoSize, size > 0 {
            return size
        }
        // Many add-ons only write it in the details, such as "35 seeds, 2.1 GB".
        let source = option.source
        return [source.description, source.title, source.name].lazy.compactMap { $0.flatMap(written(in:)) }
            .first
    }

    /// Lengths and scenes differ from one episode to the next, but not by more than about double.
    static func areAlike(_ first: Int64, _ second: Int64) -> Bool { difference(first, second) <= 4 }

    /// How far apart two sizes are, whichever is larger: 0 when close, 4 when one is double the other.
    static func difference(_ first: Int64, _ second: Int64) -> Int {
        guard first > 0, second > 0 else { return 0 }
        return Int((abs(log2(Double(first) / Double(second))) * 4).rounded())
    }

    /// The first size written in a text: "2.1 GB", "850MB" or "1,8 GiB".
    static func written(in text: String) -> Int64? {
        let words = text.lowercased().split { $0.isWhitespace || "|()[]/·".contains($0) }.map(String.init)
        for (index, word) in words.enumerated() {
            let number = word.prefix { $0.isNumber || $0 == "." || $0 == "," }
            guard let first = number.first, first.isNumber else { continue }
            var unit = String(word.dropFirst(number.count))
            if unit.isEmpty, index + 1 < words.count { unit = words[index + 1] }
            guard let scale = units[unit.trimmingCharacters(in: .punctuationCharacters)],
                let value = value(number), value > 0
            else { continue }
            return Int64(min(value * scale, 1e15))
        }
        return nil
    }

    private static let units: [String: Double] = [
        "gb": 1e9, "gib": 1_073_741_824, "mb": 1e6, "mib": 1_048_576,
    ]

    /// A comma stands for the point, unless it sets thousands apart as in "1,234".
    private static func value(_ number: Substring) -> Double? {
        let parts = number.split(separator: ",", omittingEmptySubsequences: false)
        let separatesThousands = parts.count == 2 && parts[1].count == 3 && parts[0] != "0"
        return Double(number.replacing(",", with: separatesThousands || number.contains(".") ? "" : "."))
    }
}
