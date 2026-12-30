import Foundation

/// When the player reconnects a stream that stopped mid-playback, such as on a dropped connection
/// or a switch between Wi-Fi and mobile data, instead of showing that it couldn't play.
public struct PlaybackRecovery: Sendable {
    /// The waits before each reconnect. Once they're used up, the failure is shown.
    public static let delays: [TimeInterval] = [1, 4]
    /// How long playback has to run past the point it reconnected at before it gets fresh tries.
    public static let steadyPlayback: TimeInterval = 30

    private var armed = false
    private var attempts = 0
    private var resumedAt: Double?

    public init() {}

    /// Whether a reconnect is under way, so a load that fails is part of it rather than a first open.
    public var isRecovering: Bool { attempts > 0 }

    /// The stream opened. Only a stream that has played is reconnected: one that never opened is
    /// most likely a dead link, which trying again won't fix.
    public mutating func opened(at position: Double) {
        armed = true
        if isRecovering { resumedAt = position }
    }

    /// The wait before the next reconnect, or nil when the failure should be shown.
    public mutating func nextDelay() -> TimeInterval? {
        guard armed, attempts < Self.delays.count else { return nil }
        defer { attempts += 1 }
        return Self.delays[attempts]
    }

    /// Playback reached `elapsed`. Steady playback past the reconnect point earns fresh tries, so a
    /// drop an hour later is handled as well as the first.
    public mutating func played(to elapsed: Double) {
        guard let resumedAt, elapsed >= resumedAt + Self.steadyPlayback else { return }
        attempts = 0
        self.resumedAt = nil
    }
}
