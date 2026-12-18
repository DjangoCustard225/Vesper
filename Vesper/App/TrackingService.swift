import Foundation
import VesperCore

enum TrackingService: String, CaseIterable, Identifiable {
    case none, trakt, simkl
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "None";
        case .trakt: "Trakt";
        case .simkl: "SIMKL"
        }
    }

    static let preferenceKey = "activeTrackingService"

    /// The chosen service. Until one is chosen it's the account already connected, and that answer is
    /// saved, so Settings and the Trakt and SIMKL stores keep agreeing after an account disconnects.
    static var current: Self {
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: preferenceKey) { return Self(rawValue: value) ?? .trakt }
        let trakt = Result { try SecureStorage.load(.traktTokens) != nil }
        let simkl = Result { try SecureStorage.load(.simklTokens) != nil }
        let resolved: Self =
            (try? trakt.get()) == true ? .trakt : ((try? simkl.get()) == true ? .simkl : .trakt)
        // A locked Keychain can't answer yet; decide again on the next read instead of saving a guess.
        if (try? trakt.get()) != nil, (try? simkl.get()) != nil {
            defaults.set(resolved.rawValue, forKey: preferenceKey)
        }
        return resolved
    }
}
