import DownloadEngine
import Foundation
import UsenetEngine
import VesperCore

struct UsenetDownloadResult: Sendable {
    let receipt: DownloadReceipt
    let filename: String
}

enum UsenetDownloadError: LocalizedError {
    case videoSelection([String]), passwordRequired, damaged, engine(String)
    var errorDescription: String? {
        switch self {
        case .videoSelection: "Choose the video to save from this release."
        case .passwordRequired: "Enter the archive password to finish this download."
        case .damaged:
            "This release is incomplete or damaged and could not be repaired. Try another provider or release."
        case .engine(let message): message
        }
    }
}

/// How a download tells the download manager what it is doing.
struct UsenetDownloadCallbacks {
    /// The download's size is known, and it is about to start. Throws when it doesn't fit.
    let begin: @MainActor (Int64) async throws -> Void
    /// Bytes fetched so far, out of how many.
    let progress: @MainActor @Sendable (Int64, Int64) -> Void
    /// The connection was lost. The download goes on by itself once it is back.
    let waiting: @MainActor () -> Void
    /// A new stage of the work after downloading, such as repairing.
    let stage: @MainActor @Sendable (DownloadWorkProgress) async throws -> Void
    /// How far the current stage has got.
    let finishing: @MainActor @Sendable (DownloadWorkProgress) -> Void
}

/// Downloads a video from Usenet: fetches the release's articles, then `UsenetDownloadFinisher` turns
/// them into video files, then the right one is saved.
///
/// Every download keeps its files in a folder of its own, apart from playback, so it can go on after
/// being paused, tried again, or the app restarting. Start reading at `run`.
@MainActor struct UsenetDownloadTransfer {
    let record: DownloadRecord
    let source: StreamSource
    let callbacks: UsenetDownloadCallbacks

    private var folder: URL { Self.directory(record.id) }
    /// Where the release's own files are put together.
    private var payload: URL { folder.appending(path: "Payload", directoryHint: .isDirectory) }
    private var manifestURL: URL { folder.appending(path: "manifest.nzb") }
    private var stateURL: URL { folder.appending(path: "state.json") }

    static var jobs: URL { DownloadFiles.root.appending(path: "UsenetJobs", directoryHint: .isDirectory) }

    static func directory(_ id: UUID) -> URL {
        jobs.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    static func hasSavedNZB(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: directory(id).appending(path: "manifest.nzb").path)
    }

    func run(key: DownloadTaskKey) async throws -> UsenetDownloadResult {
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
        try DownloadFiles.protect(folder)
        try DownloadFiles.protect(payload)

        var state = loadState()
        let manifest = try await manifest(state: &state)
        let missing = try await fetchArticles(of: manifest, state: &state)

        try await callbacks.stage(DownloadWorkProgress(.verifying))
        let finishing = callbacks.finishing
        let reporting = DownloadWorkReporter { value in Task { @MainActor in finishing(value) } }
        let videos = try await finish(missing: missing, passwords: manifest.passwords, reporting: reporting)
        let video = try UsenetVideoChoice(record: record, source: source).choose(from: videos, in: folder)
        return try await save(video, key: key, reporting: reporting)
    }

    // MARK: - State

    /// What is remembered between runs of the same download.
    private struct State: Codable, Sendable {
        var passwords: [String] = []
        /// The names files turned out to have, by file ID.
        var filenames: [String: String] = [:]
    }

    private func loadState() -> State {
        (try? JSONDecoder().decode(State.self, from: Data(contentsOf: stateURL))) ?? State()
    }

    private func saveState(_ state: State) throws {
        try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
    }

    // MARK: - The NZB

    /// The release's list of articles, from an earlier run or fetched and kept for the next.
    private func manifest(state: inout State) async throws -> NZBManifest {
        let data: Data
        if FileManager.default.fileExists(atPath: manifestURL.path) {
            guard DownloadFiles.size(manifestURL) <= 16 * 1024 * 1024 else { throw UsenetError.invalidNZB }
            data = try Data(contentsOf: manifestURL)
        } else {
            let download = try await fetchNZB()
            try Task.checkCancellation()
            data = download.data
            state.passwords = download.password.map { [$0] } ?? []
            try saveState(state)
            try data.write(to: manifestURL, options: .atomic)
        }
        let passwords = state.passwords, title = source.title
        return try await Task.detached {
            try NZBManifest.parse(data, name: title, passwords: passwords)
        }.value
    }

    private func fetchNZB() async throws -> NZBDownload {
        guard let link = source.nzbUrl else { throw UsenetError.invalidNZB }
        let url = try AddonURL.http(link)
        if let id = Self.nzbFinderID(in: url) {
            return try await NZBFinderService.shared.nzb(NZBRelease(id: id, title: source.title ?? ""))
        }
        return try await UsenetService.fetch(url)
    }

    /// The release an NZB Finder download link is for, so that it goes through the user's account.
    private static func nzbFinderID(in url: URL) -> String? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
            parts.host?.lowercased() == "nzbfinder.ws", parts.path == "/api",
            parts.queryItems?.contains(where: { $0.name == "t" && $0.value == "get" }) == true
        else { return nil }
        return parts.queryItems?.first { $0.name == "id" }?.value
    }

    // MARK: - Articles

    /// Downloads the release into `payload`. Returns how many articles no server had.
    private func fetchArticles(of manifest: NZBManifest, state: inout State) async throws -> Int {
        let providers = try UsenetProvider.selection(
            servers: Array((source.servers ?? []).prefix(16)), saved: UsenetService.shared.provider,
            backups: UsenetService.shared.backupProviders)
        let servers = providers.map(Self.server)
        let files = files(in: manifest, names: state.filenames)
        let total = files.reduce(Int64(0)) { $0 + Int64($1.totalBytes) }
        try await callbacks.begin(total)

        let engine = NZBDownloadEngine()
        let job = JobSpec(id: record.id.uuidString, files: files, workingDirectory: payload)
        var outcome: EngineResult?
        var isWaiting = false
        await withTaskCancellationHandler {
            let events = await engine.run(
                job: job, server: servers[0], fallbackServers: Array(servers.dropFirst()))
            for await event in events {
                switch event {
                case .progress(let bytes, _, _):
                    // Progress would clear the message that it is waiting.
                    if !isWaiting { callbacks.progress(Int64(bytes), total) }
                case .waitingForConnection(let waiting):
                    isWaiting = waiting
                    if waiting { callbacks.waiting() }
                case .fileCompleted(let id, let url, _):
                    if !url.hasDirectoryPath {
                        state.filenames[id] = url.lastPathComponent
                        try? saveState(state)
                    }
                case .finished(let result):
                    outcome = result
                default:
                    break
                }
            }
            await engine.cancelAndWait()
        } onCancel: {
            Task { await engine.cancel() }
        }
        try Task.checkCancellation()

        switch outcome {
        case .completed(_, let missing): return missing
        case .cancelled: throw CancellationError()
        case .failed(let reason): throw UsenetDownloadError.engine(reason)
        case nil: throw UsenetDownloadError.engine("Download stopped before it finished. Resume to continue.")
        }
    }

    private static func server(_ provider: UsenetProvider) -> ServerConfig {
        let limit = min(1_000_000, max(0, UsenetDownloadOptions.shared.bandwidthKBps)) * 1024
        return ServerConfig(
            host: provider.host, port: provider.port, useSSL: true, username: provider.username,
            password: provider.password, maxConnections: provider.connections, bytesPerSecondLimit: limit)
    }

    /// The files to download: from a season pack only the episode's, when that can be told.
    private func files(in manifest: NZBManifest, names: [String: String]) -> [FileSpec] {
        let wanted = UsenetEpisodeTarget(record.episode).map(manifest.filesForEpisode) ?? manifest.files
        return wanted.map { file in
            let id = "f\(file.id)"
            let segments = file.segments.map {
                SegmentSpec(
                    id: id + ":" + String($0.number), messageID: $0.messageID, byteCount: $0.encodedBytes,
                    number: $0.number)
            }
            return FileSpec(id: id, filename: names[id] ?? file.name, segments: segments)
        }
    }

    // MARK: - Finishing

    private func finish(
        missing: Int, passwords: [String], reporting: DownloadWorkReporter
    ) async throws -> [URL] {
        // The password typed in for this download first, then the release's own, each once.
        let typed = try SecureStorage.load(.archivePassword(record.id))
        var tried = Set<String>()
        let candidates = ([typed].compactMap { $0 } + passwords).filter { tried.insert($0).inserted }

        let finisher = UsenetDownloadFinisher(
            payload: payload, folder: folder, missingArticles: missing,
            repairs: UsenetDownloadOptions.shared.repair, passwords: candidates, stage: callbacks.stage,
            reporting: reporting)
        let work = Task.detached { try await finisher.run() }
        let videos = try await withTaskCancellationHandler {
            try await work.value
        } onCancel: {
            work.cancel()
        }
        try Task.checkCancellation()
        return videos
    }

    /// Copies the video to where the download manager picks finished files up.
    private func save(
        _ video: URL, key: DownloadTaskKey, reporting: DownloadWorkReporter
    ) async throws -> UsenetDownloadResult {
        let available = await DownloadStorage(root: DownloadFiles.root).availableBytes()
        guard DownloadPolicy.hasSpace(available: available, remaining: [DownloadFiles.size(video)]) else {
            throw DownloadFailure.storage
        }
        try await callbacks.stage(DownloadWorkProgress(.saving))
        let staged = DownloadFiles.stagingURL(key)
        try FileManager.default.createDirectory(at: DownloadFiles.incoming, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: staged)

        let partial = folder.appending(path: "saving.partial")
        let copy = Task.detached { try Self.copy(video, to: partial, reporting: reporting) }
        try await withTaskCancellationHandler {
            try await copy.value
        } onCancel: {
            copy.cancel()
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: partial, to: staged)
        try DownloadFiles.protect(staged)
        return UsenetDownloadResult(
            receipt: DownloadReceipt(
                location: staged, status: 200, mime: nil, total: DownloadFiles.size(staged)),
            filename: video.lastPathComponent)
    }

    private nonisolated static func copy(_ source: URL, to destination: URL, reporting: DownloadWorkReporter)
        throws
    {
        guard FileManager.default.createFile(atPath: destination.path, contents: nil) else {
            throw DownloadFailure.storage
        }
        let input = try FileHandle(forReadingFrom: source)
        let output: FileHandle
        do { output = try FileHandle(forWritingTo: destination) } catch {
            try? input.close()
            throw error
        }
        let total = DownloadFiles.size(source)
        var written: Int64 = 0
        do {
            while true {
                try Task.checkCancellation()
                let bytes = try DownloadFileIO.copyChunk(from: input, to: output)
                guard bytes > 0 else { break }
                written += bytes
                reporting.update(
                    DownloadWorkProgress(.saving, fraction: Double(written) / Double(max(1, total))))
            }
            try output.synchronize()
            try output.close()
            try input.close()
            guard written == total else { throw DownloadFailure.incomplete }
        } catch {
            try? input.close()
            try? output.close()
            try? FileManager.default.removeItem(at: destination)
            if DownloadPolicy.isOutOfSpace(error) { throw DownloadFailure.storage }
            throw error
        }
    }
}
