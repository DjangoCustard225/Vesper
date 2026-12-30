//
//  NZBDownloadEngine+Progress.swift
//  DownloadEngine
//
//  Records how each article ended, finishes files once all of theirs have, and reports progress.
//

import Foundation
import UsenetWire

extension NZBDownloadEngine {
    // MARK: - Articles

    func markCompleted(_ item: SegmentScheduler.WorkItem, bytes: Int) async {
        guard run.completed.insert(item.segment.id).inserted else { return }
        run.transientlyFailed.remove(item.segment.id)
        run.downloadedBytes += bytes
        noteSignOfLife()
        run.resolvedCounts[item.fileID, default: 0] += 1
        run.emit?(.segmentCompleted(fileID: item.fileID, segmentID: item.segment.id, decodedBytes: bytes))
        await scheduleCheckpoint()
        await finalizeIfResolved(item.fileID)
    }

    func markMissing(_ item: SegmentScheduler.WorkItem, reason: String) async {
        guard run.missing.insert(item.segment.id).inserted else { return }
        noteSignOfLife()
        run.resolvedCounts[item.fileID, default: 0] += 1
        run.missingCounts[item.fileID, default: 0] += 1
        run.emit?(.segmentMissing(fileID: item.fileID, segmentID: item.segment.id, reason: reason))
        await scheduleCheckpoint()
        await finalizeIfResolved(item.fileID)
    }

    /// Puts an article back in the queue. One that keeps coming back is given up on for this run only,
    /// so the job ends as retryable.
    func handBack(_ item: SegmentScheduler.WorkItem, scheduler: SegmentScheduler) async {
        if await scheduler.requeue(item) { return }
        run.transientlyFailed.insert(item.segment.id)
    }

    /// Keeps the file's true size and name, which only its articles know.
    func rememberHeader(fileID: String, size: Int?, name: String?) throws {
        guard let size else { return }
        if let previous = run.decodedSizes[fileID], previous != size { throw YEncError.emptyBody }
        run.decodedSizes[fileID] = size
        if let name, !name.isEmpty { run.finalizedNames[fileID] = FileAssembler.sanitized(name) }
    }

    // MARK: - Files

    /// Finishes files that were already whole when the job started.
    func finalizeResolvedFiles(of job: JobSpec) async {
        for file in job.files { await finalizeIfResolved(file.id) }
    }

    private func finalizeIfResolved(_ fileID: String) async {
        guard let assembler = run.assembler, !run.finalizedFiles.contains(fileID),
            let total = run.segmentCounts[fileID], run.resolvedCounts[fileID, default: 0] >= total
        else { return }
        do {
            guard let url = try await assembler.finalize(fileID: fileID) else { throw YEncError.emptyBody }
            run.finalizedFiles.insert(fileID)
            run.finalizedNames[fileID] = url.lastPathComponent
            run.emit?(
                .fileCompleted(
                    fileID: fileID, url: url, missingSegments: run.missingCounts[fileID, default: 0]))
        } catch {
            run.storageFailureReason = "The downloaded file could not be saved. Free storage and resume."
        }
    }

    // MARK: - Connections

    func connectionOpened() {
        run.activeConnections += 1
        run.hasSignedIn = true
        noteSignOfLife()
    }

    func connectionClosed() {
        run.activeConnections = max(0, run.activeConnections - 1)
    }

    /// The server answered, so the connection works.
    private func noteSignOfLife() {
        run.signsOfLife += 1
        run.lastSignOfLife = .now
        run.isOffline = false
    }

    /// Notes that a worker lost its connection. Returns whether the whole job looks offline, because
    /// nothing else has reached the server since. A job that never got through isn't offline: its server
    /// address may be wrong, and waiting won't fix that.
    func noteLostConnection(since signsOfLife: Int) -> Bool {
        guard run.hasSignedIn, run.signsOfLife == signsOfLife else { return false }
        run.isOffline = true
        return true
    }

    /// Whether the server refused only because it already has as many connections as it allows.
    func isOverConnectionLimit(_ error: NNTPError) -> Bool {
        run.hasSignedIn && (error == .authenticationFailed(502) || error == .badGreeting(502))
    }

    /// Stops the whole job, as trying again can't fix a refused sign-in.
    func recordAuthFailure(code: Int) {
        guard run.authFailureReason == nil else { return }
        run.authFailureReason =
            code == 502
            ? "The provider refused access (502). Check your connection limit, active sessions and account access, then retry."
            : "The server rejected the login (code \(code)). Check the username and password in Settings."
        currentTask?.cancel()
    }

    // MARK: - Progress

    func reportProgressEverySecond() -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                await self?.reportProgress()
            }
        }
    }

    private func reportProgress() {
        let bytesThisSecond = Double(max(0, run.downloadedBytes - run.bytesAtLastTick))
        run.bytesAtLastTick = run.downloadedBytes
        // A moving average, so the speed shown doesn't jump about on a mobile connection.
        let weight = 0.4
        run.smoothedBytesPerSecond =
            run.smoothedBytesPerSecond == 0
            ? bytesThisSecond
            : weight * bytesThisSecond + (1 - weight) * run.smoothedBytesPerSecond
        run.emit?(
            .progress(
                downloadedBytes: run.downloadedBytes,
                bytesPerSecond: Int(run.smoothedBytesPerSecond.rounded()),
                activeConnections: run.activeConnections))

        // Short drops are common and clear up by themselves, so they aren't worth mentioning.
        let isWaiting = run.isOffline && ContinuousClock.now - run.lastSignOfLife > .seconds(10)
        if isWaiting != run.reportedWaiting {
            run.reportedWaiting = isWaiting
            run.emit?(.waitingForConnection(isWaiting))
        }
    }
}
