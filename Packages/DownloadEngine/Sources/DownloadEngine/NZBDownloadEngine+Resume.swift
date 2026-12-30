//
//  NZBDownloadEngine+Resume.swift
//  DownloadEngine
//
//  Picks a job up where an earlier run left it.
//

import Foundation

extension NZBDownloadEngine {
    /// Takes over what an earlier run saved, except for files that have since gone from disk.
    func restore(from saved: Checkpoint?, job: JobSpec) {
        guard let saved, saved.jobID == job.id else { return }
        run.finalizedNames = saved.finalizedFilenames
        run.decodedSizes = saved.decodedSizes
        run.completed = saved.completedSegmentIDs
        run.missing = saved.missingSegmentIDs

        for file in job.files {
            let isFinal = exists(finalURL(of: file, in: job))
            let isPartial = exists(partialURL(of: file, in: job))
            if !isFinal, !isPartial {
                let ids = Set(file.segments.map(\.id))
                run.completed.subtract(ids)
                run.missing.subtract(ids)
                run.finalizedNames[file.id] = nil
            } else if isPartial, run.decodedSizes[file.id] == nil, let first = file.segments.first {
                // Checkpoints from older versions don't hold the file's true size. Fetching its first
                // article again gives it, rather than finishing the file at a padded guess.
                run.completed.remove(first.id)
                run.missing.remove(first.id)
            }
        }
    }

    /// Turns finished files with missing articles back into partial ones, so this run can fill them
    /// in, perhaps from a server added since.
    func reopenFilesWithHoles(in job: JobSpec) throws {
        for file in job.files where file.segments.contains(where: { run.missing.contains($0.id) }) {
            let final = finalURL(of: file, in: job)
            let partial = partialURL(of: file, in: job)
            guard exists(final), !exists(partial) else { continue }
            do {
                try FileManager.default.moveItem(at: final, to: partial)
            } catch {
                throw JobFailure(reason: "The partial file could not be reopened. Free storage and resume.")
            }
        }
        run.missing.removeAll()
    }

    /// Counts what each file already has, and makes the files on disk that articles are written into.
    func prepareFiles(of job: JobSpec, assembler: FileAssembler) async throws {
        for file in job.files {
            let done = file.segments.filter { run.completed.contains($0.id) }
            run.segmentCounts[file.id] = file.segments.count
            run.resolvedCounts[file.id] = done.count
            run.downloadedBytes += done.reduce(0) { $0 + $1.byteCount }
            do {
                let alreadyComplete = try await assembler.prepare(
                    fileID: file.id, filename: run.finalizedNames[file.id] ?? file.filename,
                    totalBytes: file.totalBytes, decodedSize: run.decodedSizes[file.id])
                // Finishing it again would overwrite good output with zeros.
                if alreadyComplete { run.finalizedFiles.insert(file.id) }
            } catch {
                throw JobFailure(
                    reason: "Couldn't create the scratch file: \(error.localizedDescription)")
            }
        }
        run.bytesAtLastTick = run.downloadedBytes
    }

    /// At most once a second: every save copies the list of finished articles, which adds up over the
    /// thousands in a large job. The end of a run always saves everything.
    func scheduleCheckpoint() async {
        if let last = run.lastCheckpoint, ContinuousClock.now - last < .seconds(1) { return }
        run.lastCheckpoint = .now
        await run.checkpoints?.scheduleSave(run.checkpoint)
    }

    private func finalURL(of file: FileSpec, in job: JobSpec) -> URL {
        let name = run.finalizedNames[file.id] ?? file.filename
        return job.workingDirectory.appending(path: FileAssembler.sanitized(name))
    }

    private func partialURL(of file: FileSpec, in job: JobSpec) -> URL {
        job.workingDirectory.appending(path: FileAssembler.sanitized(file.id) + ".part")
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }
}
