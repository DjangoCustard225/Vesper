import Foundation

/// One search result as the indexer lists it.
struct NewznabItem {
    var title = "", guid = "", enclosure = "", date = "", link = ""
    var length: Int64?
    var attributes: [String: String] = [:]

    /// The release, or nil for one that isn't what was searched for. Indexers return plenty of those.
    /// `titleSearch` says the search was by name, as indexers' IDs are sometimes wrong.
    func release(context: NZBSearchContext?, titleSearch: Bool) -> NZBRelease? {
        guard !title.isEmpty, title.utf8.count <= 4096 else { return nil }
        if let context, !NewznabMatch(item: self, context: context, titleSearch: titleSearch).isWanted {
            return nil
        }
        let ids = [enclosure, guid, link, attributes["guid"] ?? ""]
        guard let id = ids.lazy.compactMap(NewznabIdentity.releaseID).first else { return nil }
        return NZBRelease(
            id: id, title: title,
            size: (Int64(attributes["size"] ?? "") ?? length).flatMap { $0 > 0 ? $0 : nil },
            posted: FixedDateParser.rss.date(from: date), isSeasonPack: context?.seasonPack == true,
            requiresPassword: requiresPassword)
    }

    private var requiresPassword: Bool {
        let value = (attributes["password"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        return ["true", "yes"].contains(value) || (Int(value) ?? 0) > 0
    }
}
