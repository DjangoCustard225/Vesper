//
//  ArchiveExtractor.swift
//  SwiftNZB
//
//  Extracts downloaded RAR archives using the Unrar library, streaming each entry to disk so
//  large files never sit fully in memory. Picks the first volume of multi-volume sets; the
//  underlying UnRAR engine follows subsequent volumes (.partNN.rar / .rNN) in the same folder.
//

import Foundation
import Unrar
import VesperCore

enum UsenetArchiveExtractor {
    enum Outcome: Sendable, Equatable {
        case extracted(fileCount: Int)
        case noArchives
        case passwordRequired
        case insufficientStorage
        case failed(String)
    }

    /// Extracts every RAR set in `sourceDirectory` into `destinationDirectory`.
    static func extract(
        in sourceDirectory: URL, to destinationDirectory: URL, password: String? = nil,
        progress: @escaping (Double) -> Void = { _ in }
    ) -> Outcome {
        let archives = firstVolumeArchives(in: sourceDirectory)
        guard !archives.isEmpty else { return .noArchives }

        try? FileManager.default.createDirectory(at: destinationDirectory, withIntermediateDirectories: true)
        let root = destinationDirectory.standardizedFileURL
        var fileCount = 0
        for (index, url) in archives.enumerated() {
            do {
                fileCount += try extractArchive(url, password: password, to: root) { fraction in
                    progress((Double(index) + fraction) / Double(archives.count))
                }
            } catch let stop as Stop {
                return stop.outcome
            } catch UnrarError.missingPassword where password == nil {
                // Here the list of files is encrypted too, so it can't even be read.
                return .passwordRequired
            } catch {
                return outcome(of: error, or: "Extraction failed: \(reason(error, password: password))")
            }
        }
        progress(1)
        return .extracted(fileCount: fileCount)
    }

    /// Ends the extraction with a known outcome.
    private struct Stop: Error {
        let outcome: Outcome
    }

    private static func outcome(of error: Error, or message: String) -> Outcome {
        DownloadPolicy.isOutOfSpace(error) ? .insufficientStorage : .failed(message)
    }

    /// Extracts one RAR set. Returns how many files were in it.
    private static func extractArchive(
        _ url: URL, password: String?, to root: URL, progress: @escaping (Double) -> Void
    ) throws -> Int {
        let archive = try Archive(fileURL: url, password: password)
        let entries = try archive.entries().filter { !$0.directory }
        // Check the declared size against free space first, so a crafted archive can't fill the device.
        // Each file is also held to its declared size while it's written.
        let declared = entries.reduce(UInt64(0)) {
            $0.addingReportingOverflow($1.knownSize ?? 0).partialValue
        }
        if let available = availableCapacity(at: root), declared > available {
            throw Stop(outcome: .insufficientStorage)
        }
        for (index, entry) in entries.enumerated() {
            if Task.isCancelled { throw Stop(outcome: .failed("Extraction paused")) }
            if entry.encrypted, password == nil { throw Stop(outcome: .passwordRequired) }
            // A name like "../../evil" would otherwise be written outside the destination.
            guard let destination = safeDestination(for: entry.fileName, under: root) else {
                throw Stop(outcome: .failed("Archive contains an unsafe path: \(entry.fileName)"))
            }
            try extractFile(entry, of: archive, password: password, to: destination) { fraction in
                progress((Double(index) + fraction) / Double(max(1, entries.count)))
            }
        }
        return entries.count
    }

    private static func extractFile(
        _ entry: Entry, of archive: Archive, password: String?, to destination: URL,
        progress: @escaping (Double) -> Void
    ) throws {
        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let file: FileHandle
        do {
            file = try FileHandle(forWritingTo: destination)
        } catch {
            throw Stop(outcome: outcome(of: error, or: "Couldn't write \(entry.fileName)"))
        }
        defer { try? file.close() }

        // Kept and reported, as a full disk would otherwise leave a cut off file that looks finished.
        var writeError: Error?
        var written: UInt64 = 0
        do {
            try archive.extract(entry) { data, extraction in
                guard writeError == nil else { return }
                do {
                    try Task.checkCancellation()
                    written += UInt64(data.count)
                    if let limit = entry.knownSize, written > limit {
                        throw ExtractionError.largerThanDeclared
                    }
                    progress(extraction.fractionCompleted)
                    try file.write(contentsOf: data)
                } catch {
                    writeError = error
                    extraction.cancel()
                }
            }
        } catch {
            let message = "Extraction failed: \(reason(error, password: password))"
            throw Stop(outcome: outcome(of: writeError ?? error, or: message))
        }
        if let writeError {
            let message = "Couldn't write \(entry.fileName): \(writeError.localizedDescription)"
            throw Stop(outcome: outcome(of: writeError, or: message))
        }
    }

    private enum ExtractionError: LocalizedError {
        case largerThanDeclared
        var errorDescription: String? { "The archive holds more data than it declares." }
    }

    /// Free space for a destination, or nil when the system can't say.
    private static func availableCapacity(at url: URL) -> UInt64? {
        let values = try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage.map { UInt64(max(0, $0)) }
    }

    /// UnRAR errors carry no message of their own — `localizedDescription` renders them as
    /// "Unrar.UnrarError error 5", which tells the user nothing. Map them to real reasons.
    private static func reason(_ error: Error, password: String?) -> String {
        guard let error = error as? UnrarError else { return error.localizedDescription }
        switch error {
        case .badData:
            return password == nil
                ? "the archive data is damaged or incomplete"
                : "the password is wrong, or the data is damaged"
        case .badArchive: return "the archive is damaged or a volume is missing"
        case .unknownFormat: return "the archive format is not supported"
        case .eopen: return "a volume of the archive set is missing"
        case .missingPassword, .badPassword: return "the password is wrong"
        case .largeDictionary: return "it needs more memory to unpack than UnRAR allows"
        case .noMemory: return "the device ran out of memory"
        case .unknown: return "UnRAR failed without saying why"
        }
    }

    /// Resolve an archive entry name to a URL guaranteed to live inside `root`, or nil if the entry
    /// tries to escape (absolute path, `..` traversal, etc.).
    static func safeDestination(for entryName: String, under root: URL) -> URL? {
        // Drop any leading slashes / drive-style prefix; take only the relative path components,
        // skipping "" and "." and rejecting ".." outright.
        let components = entryName.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        var safe: [String] = []
        for component in components {
            if component == "." { continue }
            if component == ".." { return nil }
            safe.append(component)
        }
        guard !safe.isEmpty else { return nil }
        var url = root
        for component in safe { url.appendPathComponent(component) }
        // Belt-and-suspenders: the resolved path must still be within root.
        let resolved = url.standardizedFileURL.path
        let rootPath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard resolved == root.path || resolved.hasPrefix(rootPath) else { return nil }
        return url
    }

    /// The first volume of each RAR set in a directory (skips `.partNN.rar` continuation volumes).
    static func firstVolumeArchives(in directory: URL) -> [URL] {
        guard
            let items = try? FileManager.default.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: nil)
        else { return [] }

        return
            items
            .filter { $0.pathExtension.lowercased() == "rar" }
            .filter { isFirstVolume($0.lastPathComponent) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// True for a single-volume `.rar`, the new-style first volume `…part01.rar`, or an old-style
    /// `name.rar` (whose continuations are `.r00`, `.r01`, … and aren't `.rar` files).
    static func isFirstVolume(_ name: String) -> Bool {
        let lower = name.lowercased()
        guard lower.hasSuffix(".rar") else { return false }
        // New-style multi-volume: name.partNN.rar — only NN == 1 is the first volume.
        if let range = lower.range(of: #"\.part(\d+)\.rar$"#, options: .regularExpression) {
            let digits = lower[range].dropFirst(5).dropLast(4)  // strip ".part" and ".rar"
            return Int(digits) == 1
        }
        return true
    }
}

extension Entry {
    /// The declared unpacked size, or nil when the archive records it as unknown.
    fileprivate var knownSize: UInt64? {
        // UnRAR marks an unknown size with INT64NDF.
        uncompressedSize >= 0x7fff_ffff_7fff_ffff ? nil : uncompressedSize
    }
}
