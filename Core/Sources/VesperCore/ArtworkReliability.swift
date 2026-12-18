import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How a failed artwork load is handled: tried again later, or replaced by another picture.
public enum ArtworkFailure {
    /// Statuses that mean the picture is gone, rather than that the server is having a moment.
    public static let missingStatuses: Set<Int> = [404, 410]

    /// Failures that trying again can't fix: the picture is gone, unreadable, too large, or the
    /// address isn't a web address. Anything else, such as a timeout, a dropped connection, being
    /// offline or a server error, may well work on another try.
    public static func isPermanent(_ error: Error) -> Bool {
        if error is CancellationError { return false }
        if let error = error as? URLError {
            let permanent: Set<URLError.Code> = [
                .fileDoesNotExist, .cannotDecodeContentData, .cannotDecodeRawData, .badURL, .unsupportedURL,
                .dataLengthExceedsMaximum,
            ]
            return permanent.contains(error.code)
        }
        return error is AddonError
    }

    /// The wait, in seconds, before trying a failed picture again while it's on screen. A few
    /// quick tries cover a passing failure; after those, the next try waits for the network to
    /// come back or the app to return to the foreground.
    public static func retryDelay(afterAttempt attempt: Int) -> TimeInterval? {
        let delays: [TimeInterval] = [2, 5, 15]
        return delays.indices.contains(attempt) ? delays[attempt] : nil
    }
}

public enum ArtworkFallback {
    /// Cinemeta's poster for a title with an IMDb id, the poster Stremio's own catalogs show. It
    /// stands in when a title's poster is missing or its address no longer works.
    public static func poster(for item: MediaItem) -> String? {
        guard let imdb = MediaIdentity.validIMDb(item.imdbID) ?? MediaIdentity.validIMDb(item.id) else {
            return nil
        }
        let poster = "https://images.metahub.space/poster/medium/\(imdb)/img"
        return poster == item.poster ? nil : poster
    }
}
