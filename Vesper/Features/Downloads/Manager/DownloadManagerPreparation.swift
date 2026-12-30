import Foundation
import UsenetEngine
import VesperCore

/// Getting a queued download going: finding its link, then handing it to the Usenet or HTTP transfer.
extension DownloadManager {
    func prepare(_ record: DownloadRecord) async {
        // Every start is a new attempt, so late news from an earlier one is told apart and ignored.
        let key = DownloadTaskKey(id: record.id, attempt: UUID())
        let isSaved = await change(record.id) {
            $0.phase = .preparing
            $0.attempt = key.attempt
            $0.message = nil
        }
        guard isSaved else { return }
        let cellular = allowsCellular
        preparations[record.id] = Task { [weak self] in
            guard let self else { return }
            do {
                let source = try await self.freshSource(for: record)
                if DownloadPolicy.supportsUsenet(source) {
                    try await self.transferUsenet(record, key: key, source: source)
                } else {
                    try await self.transferHTTP(record, key: key, source: source, cellular: cellular)
                }
            } catch {
                self.submit { await self.preparationEnded(key, with: error) }
            }
        }
    }

    /// The download's source, asked for again when its link has probably expired.
    private func freshSource(for record: DownloadRecord) async throws -> StreamSource {
        guard needsFreshSource(record) else { return record.source }
        guard let resolveSource else { throw DownloadFailure.response }
        return try await resolveSource(record)
    }

    private func needsFreshSource(_ record: DownloadRecord) -> Bool {
        if record.httpRefreshSource == true { return true }
        let source = record.source
        // NZB Finder links don't expire, and an NZB that was saved isn't fetched again.
        let isNZBFinder = URLComponents(string: source.nzbUrl ?? "")?.host?.lowercased() == "nzbfinder.ws"
        if isNZBFinder { return false }
        let isUsenet = DownloadPolicy.supportsUsenet(source)
        if isUsenet, UsenetDownloadTransfer.hasSavedNZB(record.id) { return false }
        return StreamPolicy.needsRefresh(source, fetchedAt: record.fetchedAt)
            || (isUsenet && record.providerID != nil && source.servers == nil)
    }

    // MARK: - When a transfer stops early

    private func preparationEnded(_ key: DownloadTaskKey, with error: Error) async {
        guard let phase = matching(key)?.phase else { return }
        preparations[key.id] = nil
        if phase == .pausing {
            await paused(key, data: nil)
            return
        }
        guard phase == .preparing || phase == .downloading else { return }

        switch error {
        // `failed` decides whether to try again by itself.
        case HTTPDownloadError.status(let status, let retryAfter):
            await failed(key, code: 0, resumeData: nil, status: status, retryAfter: retryAfter)
            return
        case is HTTPDownloadError:
            await failed(key, code: NSURLErrorBadServerResponse, resumeData: nil)
            return
        case let error as URLError:
            await failed(key, code: error.errorCode, resumeData: nil)
            return

        // The user has to answer these before the download can go on.
        case UsenetDownloadError.videoSelection(let files):
            await change(key.id) {
                $0.phase = .paused
                $0.usenetFiles = files
                $0.message = Self.message(for: error)
            }
        case UsenetDownloadError.passwordRequired:
            await change(key.id) {
                $0.phase = .paused
                $0.usenetNeedsPassword = true
                $0.message = Self.message(for: error)
            }

        default:
            await change(key.id) {
                $0.phase = .failed
                $0.message = Self.message(for: error)
            }
        }
        await drive()
    }

    private static func message(for error: Error) -> String {
        switch error {
        case is CancellationError:
            "Source preparation was interrupted. Try this download again."
        case is UsenetError, is UsenetDownloadError, is NZBFinderError, is DownloadFailure:
            error.localizedDescription
        default:
            "The source is unavailable. Check your connection and try again."
        }
    }

    // MARK: - Checks before a transfer starts

    /// Saves a change that a transfer can't go on without.
    func requireChange(_ id: UUID, _ edit: (inout DownloadRecord) -> Void) async throws {
        guard await change(id, edit) else { throw DownloadFailure.unreadable }
    }

    func requireDownloading(_ key: DownloadTaskKey) throws {
        guard matching(key)?.phase == .downloading else { throw CancellationError() }
    }

    /// Stops a transfer whose download was paused, removed or cut off while its source was looked up.
    func requireReady(_ key: DownloadTaskKey) throws {
        guard matching(key)?.phase == .preparing, canTransfer, canExecuteInProcess else {
            throw CancellationError()
        }
    }

    /// Checks there's room for `sizes` beside what the other running downloads have left to write.
    func requireSpace(
        for key: DownloadTaskKey, adding sizes: [Int64], usenet: Bool = false
    ) async throws {
        let available = await storage.availableBytes()
        let others = records.filter { $0.phase.isActive && $0.id != key.id }.map { record in
            let total = record.expectedBytes ?? 0
            let received = progress(for: record).bytes
            return usenet
                ? DownloadPolicy.usenetBytesRemaining(total: total, received: received)
                : max(0, total - received)
        }
        guard DownloadPolicy.hasSpace(available: available, remaining: others + sizes) else {
            throw DownloadFailure.storage
        }
    }
}
