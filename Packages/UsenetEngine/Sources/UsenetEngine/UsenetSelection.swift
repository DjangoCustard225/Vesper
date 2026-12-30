import Foundation

/// Picks a video by the hints a stream add-on gives: its place in the release, or a file name pattern.
public enum UsenetSelection {
    public static func candidates(_ videos: [UsenetVideo], fileIndex: Int?, pattern: String?) throws
        -> [UsenetVideo]
    {
        var values = videos
        if let index = fileIndex {
            guard videos.indices.contains(index) else { throw UsenetError.noVideo }
            values = [videos[index]]
        }
        if let pattern, !pattern.isEmpty {
            var text = pattern, options: NSRegularExpression.Options = []
            if text.hasPrefix("/"), let end = text.lastIndex(of: "/"), end != text.startIndex {
                let flags = text[text.index(after: end)...]
                guard flags.allSatisfy({ $0 == "i" }) else { throw UsenetError.unsupported }
                if flags.contains("i") { options.insert(.caseInsensitive) }
                text = String(text[text.index(after: text.startIndex)..<end])
            }
            // Restrict the test build to bounded, non-recursive file-name patterns.
            guard text.utf8.count <= 256, !text.contains("("), !text.contains(")"), !text.contains("{"),
                !text.contains(#"\1"#), text.filter({ "*+?".contains($0) }).count <= 2,
                let regex = try? NSRegularExpression(pattern: text, options: options)
            else { throw UsenetError.unsupported }
            values = values.filter { name in
                name.name.utf8.count <= 2048
                    && regex.firstMatch(in: name.name, range: NSRange(name.name.startIndex..., in: name.name))
                        != nil
            }
        }
        guard !values.isEmpty else { throw UsenetError.noVideo }
        return values
    }
}
