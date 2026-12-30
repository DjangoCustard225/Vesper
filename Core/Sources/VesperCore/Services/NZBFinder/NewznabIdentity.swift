import Foundation

/// Normalize identifiers only. Feed links are never followed or retained as authenticated URLs.
enum NewznabIdentity {
    static func imdb(_ value: String?) -> String? {
        guard var value = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
            return nil
        }
        if value.hasPrefix("tt") { value.removeFirst(2) }
        guard !value.isEmpty, value.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
        let number = String(value.drop(while: { $0 == "0" }))
        return number.isEmpty ? nil : number
    }

    static func releaseID(_ value: String) -> String? {
        var value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parts = URLComponents(string: value),
            parts.scheme != nil || parts.host != nil || value.hasPrefix("/")
        {
            if parts.scheme != nil || parts.host != nil {
                guard ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
                    ["nzbfinder.ws", "www.nzbfinder.ws"].contains(parts.host?.lowercased() ?? "")
                else { return nil }
            }
            if let id = parts.queryItems?.first(where: { ["id", "guid"].contains($0.name.lowercased()) })?
                .value
            {
                value = id
            } else if parts.path.contains("/details/") || parts.path.lowercased().hasSuffix(".nzb") {
                value = (parts.path as NSString).lastPathComponent
            } else {
                return nil
            }
        }
        if value.lowercased().hasSuffix(".nzb") { value.removeLast(4) }
        guard !value.isEmpty, value.utf8.count <= 256,
            value.unicodeScalars.allSatisfy({
                CharacterSet.alphanumerics.contains($0) || "-_".unicodeScalars.contains($0)
            })
        else { return nil }
        return value
    }
}
