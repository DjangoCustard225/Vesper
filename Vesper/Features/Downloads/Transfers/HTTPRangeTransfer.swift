import Foundation
import VesperCore

/// Downloads one part of a file, giving up as soon as the server sends something else.
///
/// The session calls its delegate from its own thread, so `lock` guards everything that changes.
final class HTTPRangeTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let identity: HTTPRangeIdentity
    private let range: Range<Int64>
    private let report: @Sendable (Int64) -> Void
    /// The system deletes its own copy as soon as the delegate returns, so the part is kept here.
    private let location = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    private let lock = NSLock()
    private var continuation: CheckedContinuation<(URL, URLResponse), Error>?
    private var task: URLSessionDownloadTask?
    private var isCancelled = false
    private var lastReport: TimeInterval = 0
    /// Why the server's answer was turned down.
    private var rejection: HTTPDownloadError?
    private var received: (URL, URLResponse)?
    private var receivingError: Error?

    init(identity: HTTPRangeIdentity, range: Range<Int64>, report: @escaping @Sendable (Int64) -> Void) {
        self.identity = identity
        self.range = range
        self.report = report
    }

    /// Why an answer isn't the part that was asked for, or nil when it is.
    static func rejection(
        of response: HTTPURLResponse, range: Range<Int64>, identity: HTTPRangeIdentity
    ) -> HTTPDownloadError? {
        func header(_ name: String) -> String? { response.value(forHTTPHeaderField: name) }
        // 200 means the server ignored the range and is sending the whole file.
        if response.statusCode == 200 { return .invalidRange }
        guard response.statusCode == 206 else {
            return .status(response.statusCode, header("Retry-After"))
        }
        guard let actual = HTTPContentRange(header("Content-Range")),
            actual.lower == range.lowerBound, actual.upper == range.upperBound - 1,
            actual.total == identity.total,
            HTTPDownloadPolicy.isIdentityEncoding(header("Content-Encoding"))
        else { return .invalidRange }
        return HTTPDownloadPolicy.strongETag(header("ETag")) == identity.etag ? nil : .changed
    }

    /// The part's temporary file, which the caller moves or deletes, and the server's answer.
    func download(session: URLSession, request: URLRequest) async throws -> (URL, URLResponse) {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let task = lock.withLock { () -> URLSessionDownloadTask? in
                    guard !isCancelled else { return nil }
                    self.continuation = continuation
                    self.task = session.downloadTask(with: request)
                    return self.task
                }
                if let task { task.resume() } else { continuation.resume(throwing: CancellationError()) }
            }
        } onCancel: {
            let task = lock.withLock {
                isCancelled = true
                return self.task
            }
            task?.cancel()
        }
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard rejection == nil else { return }
        if let response = downloadTask.response as? HTTPURLResponse {
            rejection = Self.rejection(of: response, range: range, identity: identity)
            if rejection != nil {
                downloadTask.cancel()
                return
            }
        }
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastReport >= 1 else { return }
        lastReport = now
        report(totalBytesWritten)
    }

    func urlSession(
        _ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL
    ) {
        lock.lock()
        defer { lock.unlock() }
        guard rejection == nil, !isCancelled else { return }
        do {
            guard let response = downloadTask.response else { throw DownloadFailure.response }
            try FileManager.default.moveItem(at: location, to: self.location)
            received = (self.location, response)
        } catch { receivingError = error }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        self.task = nil
        let failure: Error? = isCancelled ? CancellationError() : (rejection ?? error ?? receivingError)
        let received = self.received
        self.received = nil
        lock.unlock()
        if let failure {
            try? FileManager.default.removeItem(at: location)
            continuation?.resume(throwing: failure)
        } else if let received {
            continuation?.resume(returning: received)
        } else {
            continuation?.resume(throwing: DownloadFailure.response)
        }
    }
}
