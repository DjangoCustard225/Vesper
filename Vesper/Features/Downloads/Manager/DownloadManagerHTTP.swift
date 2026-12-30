import Foundation
import VesperCore

/// Downloading from a web link, in one of two ways:
///
/// - **In parts**, several at once (`HTTPParallelDownload`). Faster, but only while Vesper runs, and
///   only from servers that can send parts of a file.
/// - **Whole**, as one background transfer that iOS carries on by itself. The fallback for the first.
extension DownloadManager {
    func transferHTTP(
        _ record: DownloadRecord, key: DownloadTaskKey, source: StreamSource, cellular: Bool
    ) async throws {
        guard record.httpParallel == true else {
            let probe =
                record.resumeData == nil
                ? nil : try await DownloadProbe.inspect(source, allowsCellular: cellular)
            try Task.checkCancellation()
            try await schedule {
                await self.downloadWhole(record, key: key, source: source, probe: probe, cellular: cellular)
            }.value
            return
        }
        do {
            let probe = try await DownloadProbe.inspect(source, allowsCellular: cellular)
            try Task.checkCancellation()
            guard let identity = probe.rangeIdentity else { throw HTTPDownloadError.invalidRange }
            try await downloadInParts(
                record, key: key, source: source, probe: probe, identity: identity, cellular: cellular)
        } catch HTTPDownloadError.invalidRange, HTTPDownloadError.changed {
            try await startOverWhole(key, source: source, cellular: cellular)
        }
    }

    // MARK: - In parts

    private func downloadInParts(
        _ record: DownloadRecord, key: DownloadTaskKey, source: StreamSource, probe: DownloadProbe,
        identity: HTTPRangeIdentity, cellular: Bool
    ) async throws {
        try await schedule {
            try self.requireReady(key)
            // Room for the parts, and again for the file they are joined into.
            try await self.requireSpace(for: key, adding: [identity.total, identity.total])
            try await self.requireChange(key.id) {
                $0.phase = .downloading
                $0.source = source
                $0.fetchedAt = Date()
                $0.fileName = key.id.uuidString + "." + probe.ext
                $0.expectedBytes = identity.total
                $0.etag = identity.etag
                $0.lastModified = probe.modified
                $0.httpWasResuming = false
                $0.httpRefreshSource = false
                $0.resumeData = nil
            }
            self.progress(for: record).reset(bytes: record.receivedBytes, total: identity.total)
        }.value

        let transfer = HTTPParallelDownload(
            root: DownloadFiles.httpDirectory(key.id), source: try DownloadPolicy.url(for: source),
            identity: identity, cellular: cellular
        ) { written, total in
            await MainActor.run { self.receiveProgress(key, written: written, expected: total) }
        } finishing: { work in
            await MainActor.run {
                guard self.matching(key)?.phase == .downloading else { return }
                self.progress(for: record).work = work
                self.refreshBackground()
            }
        }
        let receipt = try await transfer.run(destination: DownloadFiles.stagingURL(key))
        try Task.checkCancellation()
        try await schedule {
            try self.requireDownloading(key)
            await self.finished(key, receipt: receipt)
        }.value
    }

    /// Drops the parts and downloads the file whole, once the server turns out not to send parts, or
    /// the file has changed on it.
    private func startOverWhole(_ key: DownloadTaskKey, source: StreamSource, cellular: Bool) async throws {
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: DownloadFiles.httpDirectory(key.id))
        try await schedule {
            guard let current = self.matching(key),
                current.phase == .preparing || current.phase == .downloading
            else { throw CancellationError() }
            try await self.requireChange(key.id) {
                $0.phase = .preparing
                $0.httpParallel = false
                $0.resumeData = nil
                $0.receivedBytes = 0
                $0.httpWasResuming = false
            }
            guard let updated = self.matching(key) else { throw DownloadFailure.unreadable }
            await self.downloadWhole(updated, key: key, source: source, probe: nil, cellular: cellular)
        }.value
    }

    // MARK: - Whole

    private func downloadWhole(
        _ record: DownloadRecord, key: DownloadTaskKey, source: StreamSource, probe: DownloadProbe?,
        cellular: Bool
    ) async {
        guard matching(key)?.phase == .preparing, canExecuteInProcess, !backgroundStopping else { return }
        do {
            let url = try DownloadPolicy.url(for: source)
            let canResume =
                probe.map {
                    DownloadPolicy.canResume(
                        record, source: source, allowsCellular: cellular,
                        etag: $0.etag, modified: $0.modified, total: $0.total)
                } ?? false
            let received = canResume ? record.receivedBytes : 0
            let total = probe?.total ?? source.behaviorHints?.videoSize.flatMap { $0 > 0 ? $0 : nil }
            try await requireSpace(for: key, adding: [max(0, (total ?? 0) - received)])

            let task = downloadTask(url, resumeData: canResume ? record.resumeData : nil, cellular: cellular)
            task.taskDescription = key.description
            let type =
                probe?.ext
                ?? DownloadPolicy.fileExtension(
                    url: url, filename: source.behaviorHints?.filename, mime: nil, prefix: Data())
            let isSaved = await change(key.id) {
                $0.phase = .downloading
                $0.source = source
                $0.fetchedAt = Date()
                $0.fileName = key.id.uuidString + "." + type
                $0.expectedBytes = total
                $0.etag = probe?.etag
                $0.lastModified = probe?.modified
                $0.resumeAllowsCellular = cellular
                $0.resumeData = nil
                $0.httpWasResuming = canResume
                $0.httpRefreshSource = false
                $0.receivedBytes = received
                $0.message =
                    !canResume && record.receivedBytes > 0
                    ? "Restarting because the saved transfer cannot be resumed" : nil
            }
            preparations[key.id] = nil
            guard isSaved else {
                task.cancel()
                return
            }
            progress(for: record).reset(bytes: received, total: total)
            httpActivity[key.id] = (received, ProcessInfo.processInfo.systemUptime)
            httpWaiting.remove(key.id)
            tasks[key.id] = task
            task.resume()
        } catch {
            preparations[key.id] = nil
            let failure = error as? DownloadFailure ?? .response
            await change(key.id) {
                $0.phase = .failed
                $0.message = failure.localizedDescription
            }
            await drive()
        }
    }

    private func downloadTask(_ url: URL, resumeData: Data?, cellular: Bool) -> URLSessionDownloadTask {
        if let resumeData { return session.downloadTask(withResumeData: resumeData) }
        var request = URLRequest(url: url)
        request.allowsCellularAccess = cellular
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        return session.downloadTask(with: request)
    }

    // MARK: - Stalled transfers

    /// Every 15 seconds, looks for whole downloads that say they are running but receive nothing.
    func startHTTPWatchdog() {
        guard httpWatchdog == nil else { return }
        httpWatchdog = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                guard let self else { return }
                self.submit { await self.checkHTTPStalls() }
            }
        }
    }

    private func checkHTTPStalls() async {
        guard canTransfer, canExecuteInProcess else { return }
        let now = ProcessInfo.processInfo.systemUptime
        for (id, task) in tasks {
            guard task.state == .running, !httpWaiting.contains(id), let activity = httpActivity[id],
                now - activity.time >= 90,
                let record = records.first(where: { $0.id == id }), record.phase == .downloading,
                !DownloadPolicy.supportsUsenet(record.source)
            else { continue }
            let key = DownloadTaskKey(id: id, attempt: record.attempt)
            let resume = await task.cancelByProducingResumeData()
            if let receipt = await storage.stagedReceipt(key) {
                await finished(key, receipt: receipt)
            } else {
                await failed(key, code: NSURLErrorTimedOut, resumeData: resume)
            }
        }
    }
}
