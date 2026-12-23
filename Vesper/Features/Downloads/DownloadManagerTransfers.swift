import Foundation
import UsenetEngine
import VesperCore

/// Starting transfers and carrying them through, over HTTP and from Usenet.
extension DownloadManager {
    func prepare(_ record: DownloadRecord) async {
        let key = DownloadTaskKey(id: record.id, attempt: UUID())
        guard
            await change(
                record.id,
                {
                    $0.phase = .preparing
                    $0.attempt = key.attempt
                    $0.message = nil
                })
        else { return }
        let cellular = allowsCellular
        preparations[record.id] = Task { [weak self] in
            guard let self else { return }
            do {
                var source = record.source
                let usenet = DownloadPolicy.supportsUsenet(source)
                let indexer = URLComponents(string: source.nzbUrl ?? "")?.host?.lowercased() == "nzbfinder.ws"
                let savedNZB = FileManager.default.fileExists(
                    atPath: UsenetDownloadTransfer.directory(record.id).appending(path: "manifest.nzb")
                        .path)
                if record.httpRefreshSource == true
                    || (!indexer && !(usenet && savedNZB)
                        && (StreamPolicy.needsRefresh(source, fetchedAt: record.fetchedAt)
                            || (usenet && record.providerID != nil && source.servers == nil)))
                {
                    guard let resolveSource else { throw DownloadFailure.response }
                    source = try await resolveSource(record)
                }
                if DownloadPolicy.supportsUsenet(source) {
                    try await self.transferUsenet(record, key: key, source: source)
                    return
                }
                try await self.prepareHTTP(record, key: key, source: source, cellular: cellular)
            } catch is CancellationError {
                self.submit {
                    guard let phase = self.matching(key)?.phase else { return }
                    self.preparations[key.id] = nil
                    if phase == .pausing {
                        await self.paused(key, data: nil)
                        return
                    }
                    guard phase == .preparing || phase == .downloading else { return }
                    _ = await self.change(key.id) {
                        $0.phase = .failed
                        $0.message = "Source preparation was interrupted. Retry this download."
                    }
                    await self.drive()
                }
            } catch {
                let code = (error as? URLError)?.errorCode
                let message =
                    (error as? UsenetError)?.localizedDescription
                    ?? (error as? UsenetDownloadError)?.localizedDescription
                    ?? (error as? NZBFinderError)?.localizedDescription
                    ?? (error as? DownloadFailure)?.localizedDescription
                    ?? "The source is unavailable. Check your connection and retry."
                self.submit {
                    guard let phase = self.matching(key)?.phase else { return }
                    self.preparations[key.id] = nil
                    if phase == .pausing {
                        await self.paused(key, data: nil)
                        return
                    }
                    guard phase == .preparing || phase == .downloading else { return }
                    if case .videoSelection(let files)? = error as? UsenetDownloadError {
                        _ = await self.change(key.id) {
                            $0.phase = .paused
                            $0.usenetFiles = files
                            $0.message = message
                        }
                        await self.drive()
                        return
                    }
                    if case .passwordRequired? = error as? UsenetDownloadError {
                        _ = await self.change(key.id) {
                            $0.phase = .paused
                            $0.usenetNeedsPassword = true
                            $0.message = message
                        }
                        await self.drive()
                        return
                    }
                    if let failure = error as? HTTPDownloadError {
                        switch failure {
                        case .status(let status, let after):
                            await self.failed(
                                key, code: 0, resumeData: nil, status: status, retryAfter: after)
                        default: await self.failed(key, code: NSURLErrorBadServerResponse, resumeData: nil)
                        }
                    } else if let code {
                        await self.failed(key, code: code, resumeData: nil)
                    } else {
                        _ = await self.change(key.id) {
                            $0.phase = .failed
                            $0.message = message
                        }
                        await self.drive()
                    }
                }
            }
        }
    }

    private func prepareHTTP(
        _ record: DownloadRecord, key: DownloadTaskKey, source: StreamSource, cellular: Bool
    ) async throws {
        let parallel = record.httpParallel == true
        let probe: DownloadProbe?
        do {
            probe =
                parallel || record.resumeData != nil
                ? try await DownloadProbe.inspect(source, allowsCellular: cellular) : nil
        } catch HTTPDownloadError.invalidRange where parallel {
            try await fallbackHTTP(record, key: key, source: source, cellular: cellular)
            return
        }
        try Task.checkCancellation()
        if parallel, let identity = probe?.rangeIdentity {
            try await schedule {
                try self.requireReady(key)
                try await self.requireSpace(for: key, adding: [identity.total, identity.total])
                guard
                    await self.change(
                        key.id,
                        {
                            $0.phase = .downloading
                            $0.source = source
                            $0.fetchedAt = Date()
                            $0.fileName = key.id.uuidString + "." + (probe?.ext ?? "media")
                            $0.expectedBytes = identity.total
                            $0.etag = identity.etag
                            $0.lastModified = probe?.modified
                            $0.httpWasResuming = false
                            $0.httpRefreshSource = false
                            $0.resumeData = nil
                        })
                else { throw DownloadFailure.unreadable }
                self.progress(for: record).reset(bytes: record.receivedBytes, total: identity.total)
            }.value
            do {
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
                    guard self.matching(key)?.phase == .downloading else { throw CancellationError() }
                    await self.finished(key, receipt: receipt)
                }.value
            } catch HTTPDownloadError.invalidRange {
                try await fallbackHTTP(record, key: key, source: source, cellular: cellular)
            } catch HTTPDownloadError.changed {
                try await fallbackHTTP(record, key: key, source: source, cellular: cellular)
            }
        } else if parallel {
            try await fallbackHTTP(record, key: key, source: source, cellular: cellular)
        } else {
            try await schedule {
                await self.begin(record, key: key, source: source, probe: probe, cellular: cellular)
            }.value
        }
    }

    private func fallbackHTTP(
        _ record: DownloadRecord, key: DownloadTaskKey, source: StreamSource, cellular: Bool
    ) async throws {
        try Task.checkCancellation()
        try? FileManager.default.removeItem(at: DownloadFiles.httpDirectory(key.id))
        try await schedule {
            guard let current = self.matching(key),
                current.phase == .preparing || current.phase == .downloading
            else { throw CancellationError() }
            guard
                await self.change(
                    key.id,
                    {
                        $0.phase = .preparing
                        $0.httpParallel = false
                        $0.resumeData = nil
                        $0.receivedBytes = 0
                        $0.httpWasResuming = false
                    }), let updated = self.matching(key)
            else { throw DownloadFailure.unreadable }
            await self.begin(updated, key: key, source: source, probe: nil, cellular: cellular)
        }.value
    }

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

    private func transferUsenet(_ record: DownloadRecord, key: DownloadTaskKey, source: StreamSource)
        async throws
    {
        let output = try await UsenetDownloadTransfer.run(record: record, source: source, key: key) { total in
            try Task.checkCancellation()
            try await self.schedule {
                try self.requireReady(key)
                let left = DownloadPolicy.usenetBytesRemaining(total: total, received: record.receivedBytes)
                try await self.requireSpace(for: key, adding: [left], usenet: true)
                guard
                    await self.change(
                        key.id,
                        {
                            $0.phase = .downloading
                            $0.source = source
                            $0.fetchedAt = Date()
                            $0.fileName = key.id.uuidString + ".mkv"
                            $0.expectedBytes = total
                            $0.resumeData = nil
                            $0.message = nil
                            $0.usenetFinishing = false
                        })
                else { throw DownloadFailure.unreadable }
                self.progress(for: record).reset(bytes: record.receivedBytes, total: total)
            }.value
        } progress: { written, total in
            self.receiveProgress(key, written: written, expected: total)
        } stage: { work in
            try await self.schedule {
                guard self.matching(key)?.phase == .downloading else { throw CancellationError() }
                self.progress(for: record).work = work
                guard
                    await self.change(
                        key.id,
                        {
                            $0.message = work.stage.title
                            $0.usenetFinishing = true
                        })
                else {
                    throw DownloadFailure.unreadable
                }
            }.value
        } finishing: { work in
            guard self.matching(key)?.phase == .downloading else { return }
            self.progress(for: record).work = work
            self.refreshBackground()
        }
        try Task.checkCancellation()
        try await schedule {
            guard self.matching(key)?.phase == .downloading else { throw CancellationError() }
            let ext = (output.filename as NSString).pathExtension.lowercased()
            guard
                await self.change(
                    key.id,
                    {
                        $0.fileName = key.id.uuidString + "." + ext
                        $0.expectedBytes = output.receipt.total
                        $0.usenetNeedsPassword = nil
                        $0.usenetFiles = nil
                        $0.usenetFinishing = nil
                    })
            else { throw DownloadFailure.unreadable }
            await self.finished(key, receipt: output.receipt)
        }.value
    }

    private func begin(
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
            let total = probe?.total ?? source.behaviorHints?.videoSize.flatMap { $0 > 0 ? $0 : nil }
            try await requireSpace(
                for: key, adding: [max(0, (total ?? 0) - (canResume ? record.receivedBytes : 0))])
            let task: URLSessionDownloadTask
            if canResume, let data = record.resumeData {
                task = session.downloadTask(withResumeData: data)
            } else {
                var request = URLRequest(url: url)
                request.allowsCellularAccess = cellular
                request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
                task = session.downloadTask(with: request)
            }
            task.taskDescription = key.description
            let ext =
                probe?.ext
                ?? DownloadPolicy.fileExtension(
                    url: url, filename: source.behaviorHints?.filename, mime: nil, prefix: Data())
            guard
                await change(
                    key.id,
                    {
                        $0.phase = .downloading
                        $0.source = source
                        $0.fetchedAt = Date()
                        $0.fileName = key.id.uuidString + "." + ext
                        $0.expectedBytes = total
                        $0.etag = probe?.etag
                        $0.lastModified = probe?.modified
                        $0.resumeAllowsCellular = cellular
                        $0.resumeData = nil
                        $0.httpWasResuming = canResume
                        $0.httpRefreshSource = false
                        $0.receivedBytes = canResume ? record.receivedBytes : 0
                        $0.message =
                            !canResume && record.receivedBytes > 0
                            ? "Restarting because the saved transfer cannot be resumed" : nil
                    })
            else {
                task.cancel()
                preparations[key.id] = nil
                return
            }
            progress(for: record).reset(bytes: canResume ? record.receivedBytes : 0, total: total)
            httpActivity[key.id] = (
                canResume ? record.receivedBytes : 0, ProcessInfo.processInfo.systemUptime
            )
            httpWaiting.remove(key.id)
            tasks[key.id] = task
            preparations[key.id] = nil
            task.resume()
        } catch {
            preparations[key.id] = nil
            _ = await change(key.id) {
                $0.phase = .failed
                $0.message =
                    (error as? DownloadFailure)?.localizedDescription
                    ?? DownloadFailure.response.localizedDescription
            }
            await drive()
        }
    }

    /// Stops a transfer whose download was paused, removed or cut off while its source was looked up.
    private func requireReady(_ key: DownloadTaskKey) throws {
        guard matching(key)?.phase == .preparing, canTransfer, canExecuteInProcess else {
            throw CancellationError()
        }
    }

    /// Checks there's room for `sizes` beside what the other running downloads have left to write.
    private func requireSpace(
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
