import Foundation

/// A chapter marked in the video file itself.
public struct VideoChapter: Equatable, Sendable {
    public let name: String
    public let startSeconds: Double
    public let endSeconds: Double

    public init(name: String, startSeconds: Double, endSeconds: Double) {
        self.name = name
        self.startSeconds = startSeconds
        self.endSeconds = endSeconds
    }
}

extension PlaybackSegments {
    private static let introNames: Set<String> = [
        "intro", "introduction", "opening", "opening credits", "opening titles", "opening theme", "op",
        "title sequence", "titles", "main title", "main titles", "main credits", "theme song",
    ]
    private static let recapNames: Set<String> = ["recap", "previously", "previously on"]
    private static let creditNames: Set<String> = [
        "credits", "end credits", "ending credits", "closing credits", "closing titles", "end titles",
        "ending", "ending theme", "ed", "outro",
    ]
    private static let sceneNames: Set<String> = [
        "post credits", "post credit", "post credits scene", "post credit scene", "after credits",
        "after credits scene", "stinger",
    ]

    /// What the file's own chapters say. They are timed for this exact copy, where community timings may
    /// be from another one. Only names that plainly mean one of these are used, and only where such a
    /// part would be; a film's "Opening" is one of its scenes.
    public init(chapters: [VideoChapter], duration: Double, isMovie: Bool) {
        self.init()
        guard duration > 0 else { return }
        func first(_ names: Set<String>, lasting: ClosedRange<Double>, within: ClosedRange<Double>)
            -> IntroSegment?
        {
            for chapter in chapters where names.contains(Self.plain(chapter.name)) {
                guard within.contains(chapter.startSeconds / duration),
                    lasting.contains(chapter.endSeconds - chapter.startSeconds)
                else { continue }
                return IntroSegment(
                    startMilliseconds: chapter.startSeconds * 1000,
                    endMilliseconds: min(chapter.endSeconds, duration) * 1000)
            }
            return nil
        }
        if !isMovie {
            intro = first(Self.introNames, lasting: 5...240, within: 0...0.5)
            recap = first(Self.recapNames, lasting: 5...300, within: 0...0.3)
        } else {
            postCredits = first(Self.sceneNames, lasting: 3...900, within: 0.5...1)
        }
        credits = first(Self.creditNames, lasting: 3...1800, within: 0.5...1)
    }

    /// Lower case, without numbers, punctuation or a trailing "start": "Intro Start", "OP 1", "End-Credits".
    private static func plain(_ name: String) -> String {
        var words = name.lowercased().split { !$0.isLetter }.map(String.init)
        if words.count > 1, let last = words.last, ["start", "starts", "begin", "begins"].contains(last) {
            words.removeLast()
        }
        return words.joined(separator: " ")
    }

    /// These parts, with `other` filling in the ones missing here.
    public func filled(from other: PlaybackSegments?) -> PlaybackSegments {
        PlaybackSegments(
            intro: intro ?? other?.intro, recap: recap ?? other?.recap, credits: credits ?? other?.credits,
            postCredits: postCredits ?? other?.postCredits)
    }
}
