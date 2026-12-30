import Foundation

/// Which archive a file is part of, and where in it, from its name: `film.part02.rar`, `film.rar`,
/// `film.r00`. Nil for a file that isn't part of a RAR archive.
struct RARVolumeName: Equatable {
    let archive: String
    let number: Int

    // Compiled once, as every file in a release is checked.
    private static let part = try? NSRegularExpression(pattern: #"^(.*)\.part(\d+)\.rar$"#)
    private static let letter = try? NSRegularExpression(pattern: #"^(.*)\.([r-z])(\d{2})$"#)

    init?(_ name: String) {
        let name = (name as NSString).lastPathComponent.lowercased()
        if let groups = Self.groups(of: Self.part, in: name), let number = Int(groups[1]) {
            archive = groups[0]
            self.number = number
        } else if name.hasSuffix(".rar") {
            archive = String(name.dropLast(4))
            number = 0
        } else if let groups = Self.groups(of: Self.letter, in: name), let digits = Int(groups[2]),
            let letter = groups[1].utf8.first
        {
            // `film.rar` is followed by .r00 to .r99, then .s00 and so on.
            archive = groups[0]
            number = 1 + (Int(letter) - Int(UInt8(ascii: "r"))) * 100 + digits
        } else {
            return nil
        }
    }

    private static func groups(of pattern: NSRegularExpression?, in name: String) -> [String]? {
        let everything = NSRange(name.startIndex..., in: name)
        guard let match = pattern?.firstMatch(in: name, range: everything) else { return nil }
        return (1..<match.numberOfRanges).compactMap { group in
            Range(match.range(at: group), in: name).map { String(name[$0]) }
        }
    }
}
