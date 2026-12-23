import Foundation

#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// How a failed artwork load is handled: tried again, or left alone because trying can't help.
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

    /// Failures to get through at all, as opposed to an answer that isn't the picture. The open
    /// connection may be dead, so the next try should use a new one.
    static func isConnectionFailure(_ error: Error) -> Bool {
        guard let code = (error as? URLError)?.code else { return false }
        return RetryPolicy.transientErrors.contains(code) || code == .secureConnectionFailed
    }

    /// The wait, in seconds, before trying a failed picture again while it's on screen. A few
    /// quick tries cover a passing failure; after those, the next try waits for the network to
    /// come back or the app to return to the foreground.
    public static func retryDelay(afterAttempt attempt: Int) -> TimeInterval? {
        let delays: [TimeInterval] = [2, 5, 15, 45]
        return delays.indices.contains(attempt) ? delays[attempt] : nil
    }
}
