import DownloadEngine
import Foundation
import PAR2Kit
import VesperCore

/// Turns a release's downloaded files into videos: checks them against the release's recovery files,
/// rebuilds what is missing, and unpacks any archives.
struct UsenetDownloadFinisher: Sendable {
    /// The downloaded files.
    let payload: URL
    /// The download's own folder, which `payload` is in.
    let folder: URL
    let missingArticles: Int
    /// Whether the user lets damaged releases be repaired.
    let repairs: Bool
    /// Archive passwords to try, best first.
    let passwords: [String]
    let stage: @MainActor @Sendable (DownloadWorkProgress) async throws -> Void
    let reporting: DownloadWorkReporter

    private static let videoTypes = ["mkv", "mp4", "m4v", "mov", "webm", "avi", "ts", "m2ts"]

    private static func isVideo(_ name: String) -> Bool {
        videoTypes.contains((name as NSString).pathExtension.lowercased())
    }

    func run() async throws -> [URL] {
        try Task.checkCancellation()
        let recoveryFiles = try recoveryFiles()
        if !recoveryFiles.isEmpty {
            try await checkAndRepair(with: recoveryFiles)
        } else if missingArticles > 0 {
            throw UsenetDownloadError.damaged
        }
        try Task.checkCancellation()

        let extracted = folder.appending(path: "Extracted", directoryHint: .isDirectory)
        if !UsenetArchiveExtractor.firstVolumeArchives(in: payload).isEmpty {
            try await extractArchives(to: extracted)
        }
        let hasExtracted = FileManager.default.fileExists(atPath: extracted.path)
        return videos(in: hasExtracted ? extracted : payload)
    }

    // MARK: - Checking and repairing

    /// PAR2 files, told by their contents as their names are often scrambled.
    private func recoveryFiles() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil).filter {
            guard let file = try? FileHandle(forReadingFrom: $0) else { return false }
            defer { try? file.close() }
            return (try? file.read(upToCount: 8)) == Data("PAR2\0PKT".utf8)
        }
    }

    private func checkAndRepair(with recoveryFiles: [URL]) async throws {
        let job = PAR2Job(par2URLs: recoveryFiles, directory: payload)
        var checkpoint = loadCheckpoint()
        try followRenames(job.restoreNames(), in: &checkpoint)

        var result = try job.verify { fraction in
            try Task.checkCancellation()
            reporting.update(DownloadWorkProgress(.verifying, fraction: fraction))
        }
        try Task.checkCancellation()
        if !result.hasPar2 {
            if missingArticles > 0 { throw UsenetDownloadError.damaged }
        } else if !result.isComplete {
            guard repairs, result.isRepairable else { throw UsenetDownloadError.damaged }
            result = try await repair(job)
        }
        try noteRepairs(result, in: &checkpoint)
    }

    private func repair(_ job: PAR2Job) async throws -> PAR2VerifyResult {
        try Task.checkCancellation()
        try await stage(DownloadWorkProgress(.repairing))
        let outcome = try job.repair { fraction in
            try Task.checkCancellation()
            reporting.update(DownloadWorkProgress(.repairing, fraction: fraction))
        }
        switch outcome {
        case .notNeeded, .repaired: break
        default: throw UsenetDownloadError.damaged
        }
        let result = try job.verify { _ in try Task.checkCancellation() }
        guard result.isComplete else { throw UsenetDownloadError.damaged }
        return result
    }

    // MARK: - The engine's checkpoint

    // The engine would download renamed or repaired files again if its checkpoint didn't follow.

    private var checkpointURL: URL { payload.appending(path: "checkpoint.json") }

    private func loadCheckpoint() -> Checkpoint? {
        try? JSONDecoder().decode(Checkpoint.self, from: Data(contentsOf: checkpointURL))
    }

    private func save(_ checkpoint: Checkpoint) throws {
        try JSONEncoder().encode(checkpoint).write(to: checkpointURL, options: .atomic)
    }

    private func followRenames(
        _ renames: [(from: String, to: String)], in checkpoint: inout Checkpoint?
    ) throws {
        guard !renames.isEmpty, var updated = checkpoint else { return }
        let names = Dictionary(renames.map { ($0.from, $0.to) }, uniquingKeysWith: { _, new in new })
        updated.finalizedFilenames = updated.finalizedFilenames.mapValues { names[$0] ?? $0 }
        try save(updated)
        checkpoint = updated
    }

    /// Counts the articles of repaired files as fetched. Then every video must be whole, even one the
    /// recovery files don't cover.
    private func noteRepairs(_ result: PAR2VerifyResult, in checkpoint: inout Checkpoint?) throws {
        guard var updated = checkpoint else { return }
        let intact = Set(result.files.filter(\.intact).map(\.name))
        for (id, name) in updated.finalizedFilenames where intact.contains(name) {
            let repaired = updated.missingSegmentIDs.filter { $0.hasPrefix(id + ":") }
            updated.completedSegmentIDs.formUnion(repaired)
            updated.missingSegmentIDs.subtract(repaired)
        }
        try save(updated)
        checkpoint = updated

        let hasBrokenVideo = updated.finalizedFilenames.contains { id, name in
            Self.isVideo(name) && updated.missingSegmentIDs.contains { $0.hasPrefix(id + ":") }
        }
        if hasBrokenVideo { throw UsenetDownloadError.damaged }
    }

    // MARK: - Archives

    private func extractArchives(to folder: URL) async throws {
        try await stage(DownloadWorkProgress(.extracting))
        for password in passwords.map(Optional.some) + [nil] {
            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: folder)
            let outcome = UsenetArchiveExtractor.extract(in: payload, to: folder, password: password) {
                reporting.update(DownloadWorkProgress(.extracting, fraction: $0))
            }
            switch outcome {
            case .extracted(let count) where count > 0:
                try Task.checkCancellation()
                return
            case .insufficientStorage:
                throw DownloadFailure.storage
            default:
                continue  // Perhaps the next password fits.
            }
        }
        try Task.checkCancellation()
        throw UsenetDownloadError.passwordRequired
    }

    private func videos(in directory: URL) -> [URL] {
        let everything = FileManager.default.enumerator(
            at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        return (everything?.compactMap { $0 as? URL } ?? []).filter {
            let isFile = (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
            return isFile && Self.isVideo($0.lastPathComponent)
        }
        .sorted { $0.path < $1.path }
    }
}
