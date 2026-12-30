import Foundation

/// What a release's name says about it, such as "Show.S01E02.1080p.WEB-DL.DDP5.1.H.264-NTb".
struct ReleaseName: Equatable {
    let group: String
    /// "1080p", or nil when it isn't named.
    let resolution: String?
    /// What else sets two releases by one group apart, such as HDR or the codec.
    let traits: Set<String>
    /// Which episodes it says it holds, if it does.
    private let coverage: EpisodeCoverage?

    var isPack: Bool { coverage?.isPack == true }

    /// Nil when no group can be made out.
    init?(_ raw: String) {
        let name = Self.withoutExtension(raw.trimmingCharacters(in: .whitespacesAndNewlines))
        let words = name.lowercased().split { !$0.isLetter && !$0.isNumber && $0 != "+" }.map(String.init)
        // Any other text can end in a dash and a word, as "Spider-Man" does.
        guard words.contains(where: Self.isTechnical) else { return nil }
        guard let group = Self.trailingGroup(name) ?? Self.leadingGroup(name) else { return nil }
        self.group = group
        resolution =
            words.first { Self.resolutions.contains($0) }
            ?? (words.contains("4k") || words.contains("uhd") ? "2160p" : nil)
        traits = Set(words.compactMap { Self.traitNames[$0] })
        coverage = EpisodeCoverage(name)
    }

    /// The first of a source's texts that names its group.
    init?(_ option: StreamOption) {
        guard let name = Self.texts(of: option).lazy.compactMap({ ReleaseName($0) }).first else { return nil }
        self = name
    }

    /// Whether the source is a whole season, or one file out of one.
    static func isPack(_ option: StreamOption) -> Bool {
        option.nzbRelease?.isSeasonPack == true
            || texts(of: option).contains { EpisodeCoverage($0)?.isPack == true }
    }

    private static func texts(of option: StreamOption) -> [String] {
        let source = option.source
        let lines = [source.description, source.title].compactMap { $0 }
            .flatMap { $0.split(whereSeparator: \.isNewline).map(String.init) }
        return [option.nzbRelease?.title, source.behaviorHints?.filename].compactMap { $0 } + lines
    }

    /// Whether the name could be this episode's: not when it says it's another one.
    func allows(season: Int?, episode: Int?) -> Bool {
        guard let season, let episode, let coverage else { return true }
        return coverage.includes(season: season, episode: episode)
    }

    // MARK: - Reading the name

    private static let resolutions: Set<String> = [
        "2160p", "1440p", "1080p", "1080i", "720p", "576p", "480p",
    ]
    private static let traitNames = [
        "dv": "dv", "dovi": "dv", "hdr": "hdr", "hdr10": "hdr", "hdr10+": "hdr", "remux": "remux",
        "web": "web", "webrip": "webrip", "bluray": "bluray", "bdrip": "bluray", "hdtv": "hdtv",
        "x265": "hevc", "h265": "hevc", "265": "hevc", "hevc": "hevc", "x264": "avc", "h264": "avc",
        "264": "avc", "avc": "avc", "av1": "av1",
    ]
    private static let extensions: Set<String> = [
        "mkv", "mp4", "m4v", "avi", "ts", "m2ts", "mov", "wmv", "webm", "nzb",
    ]
    /// What follows a dash in a name without being the group.
    private static let notGroups: Set<String> = [
        "dl", "rip", "ray", "hd", "hdma", "ma", "es", "hra", "x", "subs", "sub", "audio", "dub", "dubbed",
        "multi", "atmos", "remux", "repack", "proper",
    ]
    /// Added after the group when a release is posted to Usenet again.
    private static let reposts: Set<String> = [
        "xpost", "obfuscated", "obfuscation", "scrambled", "postbot", "asrequested", "nzbgeek", "buymore",
        "whiterev", "rakuv", "rakuvfinhel", "chamele0n",
    ]

    private static func isTechnical(_ word: String) -> Bool {
        resolutions.contains(word) || traitNames[word] != nil || word == "4k" || word == "dvdrip"
    }

    private static func withoutExtension(_ name: String) -> String {
        guard let dot = name.lastIndex(of: "."),
            extensions.contains(name[name.index(after: dot)...].lowercased())
        else { return name }
        return String(name[..<dot])
    }

    /// "NTb" in "….H.264-NTb", also with a tracker's tag after it.
    private static func trailingGroup(_ name: String) -> String? {
        var name = Substring(name)
        while true {
            while name.last?.isWhitespace == true { name.removeLast() }
            if name.last == "]", let start = name.lastIndex(of: "["), start != name.startIndex {
                name = name[..<start]
                continue
            }
            guard let dash = name.lastIndex(of: "-"), dash != name.startIndex else { return nil }
            let word = name[name.index(after: dash)...]
            if reposts.contains(word.lowercased()) {
                name = name[..<dash]
                continue
            }
            // " - 05" separates an episode's number.
            guard !name[name.index(before: dash)].isWhitespace, isGroup(word) else { return nil }
            return String(word)
        }
    }

    /// "SubsPlease" in "[SubsPlease] Show - 05 (1080p)".
    private static func leadingGroup(_ name: String) -> String? {
        guard name.first == "[", let end = name.firstIndex(of: "]") else { return nil }
        let word = name[name.index(after: name.startIndex)..<end]
            .trimmingCharacters(in: .whitespaces)
        return (2...30).contains(word.count) && !word.contains(".") ? word : nil
    }

    private static func isGroup(_ word: Substring) -> Bool {
        let low = word.lowercased()
        return (2...25).contains(word.count)
            && word.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "@" }
            && !word.allSatisfy(\.isNumber) && !notGroups.contains(low) && !isTechnical(low)
            && !low.hasSuffix("bit") && EpisodeCoverage(low) == nil
    }
}
