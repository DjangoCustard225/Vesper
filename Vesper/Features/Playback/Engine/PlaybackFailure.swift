import AetherEngine

/// Why a stream stopped, in words for the player, and what opening it again should do differently.
/// Repeating an identical request fails the same way for most causes.
struct PlaybackFailure {
    static let unplayable = "This source could not be played. Try another source or an external player."

    let kind: PlaybackErrorKind?
    let message: String

    init(_ info: PlaybackErrorInfo?) {
        kind = info?.kind
        message =
            switch info?.kind {
            case .sourceRefused?:
                "The server refused this link" + (info?.underlyingCode.map { " (\($0))" } ?? "")
                    + ". It may have expired or been removed."
            case .sourceRateLimited?: "The server is limiting requests. Wait a moment, then try again."
            case .sourceOpenFailed?, .vodSourceFailed?, .liveSourceUnavailable?, .hlsIngestFailed?:
                "The video couldn’t be read from its server. It may be offline, or the file may be damaged."
            case .sourceCertificateRejected?: "The server’s security certificate isn’t trusted."
            case .storageExhausted?: "There isn’t enough free space on this device to play this video."
            case .encryptedWithoutKey?, .decryptionFailed?: "This video is protected and can’t be played."
            case .dolbyVisionRequiresHardware?: "This device can’t play this kind of Dolby Vision."
            case let kind?: Self.unplayable + " (\(kind.rawValue))"
            case nil: Self.unplayable
            }
    }

    /// The decoder to use next: the other one, after one of them turned the file down.
    func nextDecoder(after current: DecodePath) -> DecodePath {
        switch kind {
        case .nativeItemFailed?, .masterPlaylistRejected?, .noPlayableTrackWithinBudget?,
            .audioBridgeProducedNoOutput?, .audioTrackSwitchFailed?:
            .software
        case .softwarePipelineFailed?, .dolbyVisionRequiresHardware?: .automatic
        default: current
        }
    }

    /// A server that is limiting requests refuses one made straight away.
    var retryDelay: Duration { kind == .sourceRateLimited ? .seconds(5) : .zero }
}
