import Foundation
import Observation

/// Which version of each saved answer is in use, by its cache ID. A screen is only drawn again when one it
/// asked about changes, not for every title refreshed in the background.
@MainActor
public final class MetadataVersions {
    @Observable
    fileprivate final class Entry {
        var version: UUID?
    }

    private var entries: [String: Entry] = [:]

    public init() {}

    /// Nil until the answer has been refreshed once.
    public func version(of id: String) -> UUID? { entry(id).version }

    public func renew(_ ids: Set<String>) {
        for id in ids { entry(id).version = UUID() }
    }

    /// Entries stay, as screens may still be following them.
    public func reset() {
        for entry in entries.values where entry.version != nil { entry.version = nil }
    }

    private func entry(_ id: String) -> Entry {
        if let entry = entries[id] { return entry }
        let entry = Entry()
        entries[id] = entry
        return entry
    }
}
