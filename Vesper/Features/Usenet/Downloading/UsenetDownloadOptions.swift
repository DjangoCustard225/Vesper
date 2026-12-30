import Foundation
import Observation

@MainActor @Observable final class UsenetDownloadOptions {
    static let shared = UsenetDownloadOptions()
    var bandwidthKBps: Int {
        didSet { UserDefaults.standard.set(max(0, bandwidthKBps), forKey: "usenetBandwidthKBps") }
    }
    var repair: Bool { didSet { UserDefaults.standard.set(repair, forKey: "usenetRepair") } }

    private init() {
        let defaults = UserDefaults.standard
        bandwidthKBps = min(1_000_000, max(0, defaults.integer(forKey: "usenetBandwidthKBps")))
        repair = defaults.object(forKey: "usenetRepair") as? Bool ?? true
    }
}
