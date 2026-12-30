import Foundation
import Synchronization

/// Picture addresses, checked once and remembered. A row of posters asks for the same few hundred over
/// and over while it scrolls, and taking an address apart costs more than anything else a card does.
public enum ArtworkURL {
    private static let limit = 4096
    private static let known = Mutex<[String: URL?]>([:])

    /// The address, or nil when it isn't a web address.
    public static func http(_ raw: String) -> URL? {
        if let url = known.withLock({ $0[raw] }) { return url }
        let url = try? AddonURL.http(raw)
        known.withLock {
            if $0.count >= limit { $0.removeAll(keepingCapacity: true) }
            $0.updateValue(url, forKey: raw)
        }
        return url
    }
}
