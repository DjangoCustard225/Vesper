import Foundation

/// How far ahead a video is loaded while it plays, and how much storage that may take for the time being.
public enum StreamingCache: String, CaseIterable, Sendable {
    /// All of it, as far as there is room. On mobile data, or while the device is hot or saving power, as
    /// `limited`.
    case automatic
    case limited
    /// Only what steady playback needs.
    case legacy

    /// What the player is told.
    public struct Plan: Equatable, Sendable {
        /// In pieces of about four seconds.
        public let segmentsAhead: Int
        /// What may be kept beyond the pieces around the one playing.
        public let bytes: Int

        /// The least that plays steadily: about 40 seconds ahead.
        public static let smallest = Plan(segmentsAhead: 10, bytes: 0)
    }

    /// Always left free for the rest of the device.
    public static let reserve: Int64 = 5_000_000_000

    /// `free` is nil when it can't be read. `workingBytes` is what the source needs for itself meanwhile.
    public func plan(free: Int64?, workingBytes: Int64 = 0, loadsFreely: Bool) -> Plan {
        let room = (free ?? 0) - Self.reserve - workingBytes
        switch self {
        case .automatic where loadsFreely:
            guard room >= 500_000_000 else { return Self.limited.plan(room: room) }
            return Plan(segmentsAhead: .max, bytes: Int(clamping: room))
        case .automatic, .limited: return Self.limited.plan(room: room)
        case .legacy: return .smallest
        }
    }

    private func plan(room: Int64) -> Plan {
        // Five minutes ahead.
        room >= 250_000_000 ? Plan(segmentsAhead: 75, bytes: Int(min(room, 1_000_000_000))) : .smallest
    }

    /// Whether the device is filling up from elsewhere, so that a video's cache should give way. Well below
    /// the reserve, which the cache itself never goes under, so it isn't dropped for small changes.
    public static func mustShrink(_ plan: Plan, free: Int64?) -> Bool {
        guard plan != .smallest, let free else { return false }
        return free < reserve / 2
    }

    /// Whether to stop loading a whole video, once off Wi-Fi or hot. That drops what is loaded, so not when more of
    /// what's left to watch is here than is still to come, or nearly so.
    public static func stopsLoadingAhead(
        _ plan: Plan, elapsed: Double, loadedTo loaded: Double, duration: Double
    ) -> Bool {
        guard plan.segmentsAhead == .max, duration > 0 else { return false }
        return duration - loaded > 2 * max(0, loaded - elapsed)
    }

    /// How much of a Usenet release is kept while it streams.
    public static func usenetBytes(free: Int64?) -> Int {
        (free ?? 0) > reserve ? 512 * 1024 * 1024 : 128 * 1024 * 1024
    }
}
