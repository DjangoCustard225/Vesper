import Foundation
import VesperCore

/// How a download is described, the same in its row, on its page and on posters.
struct DownloadTransferPresentation {
    enum Action {
        case pause, resume, retry, play, chooseVideo, enterPassword
        var title: String {
            switch self {
            case .pause: "Pause"
            case .resume: "Resume"
            case .retry: "Try Again"
            case .play: "Play"
            case .chooseVideo: "Choose Video"
            case .enterPassword: "Enter Password"
            }
        }

        var symbol: String {
            switch self {
            case .pause: "pause.fill"
            case .resume, .play: "play.fill"
            case .retry: "arrow.clockwise"
            case .chooseVideo: "film.stack"
            case .enterPassword: "lock"
            }
        }
    }
    let record: DownloadRecord
    var action: Action {
        if record.usenetFiles?.isEmpty == false { return .chooseVideo }
        if record.usenetNeedsPassword == true { return .enterPassword }
        switch record.phase {
        case .completed: return .play
        case .failed: return .retry
        case .paused: return .resume
        default: return .pause
        }
    }

    var supportingMessage: String? {
        record.phase == .failed || action == .chooseVideo || action == .enterPassword ? record.message : nil
    }

    var filename: String? {
        [record.source.behaviorHints?.filename, record.source.title, record.source.description]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    }

    func status(networkAvailable: Bool, canTransfer: Bool, work: DownloadWorkProgress?) -> String {
        switch record.phase {
        case .completed: return "Downloaded"
        case .failed: return "Needs attention"
        case .paused: return "Paused"
        case .pausing: return "Pausing…"
        case .preparing: return "Preparing…"
        case .queued:
            if !networkAvailable { return "Waiting for connection" }
            if !canTransfer { return "Waiting for Wi-Fi" }
            return record.message ?? "Queued"
        case .downloading: return work?.stage.title ?? record.message ?? "Downloading"
        }
    }

    /// A row's second line, as in the TV app: "Episode 7 • 53m" for an episode and "2024 • 4.5 GB" for a
    /// film, or why it has stopped.
    @MainActor func caption(_ downloads: DownloadManager) -> String {
        if let supportingMessage { return supportingMessage }
        let isWaiting = record.phase == .queued && !downloads.canTransfer
        if isWaiting || record.phase == .paused || record.phase == .failed {
            return status(
                networkAvailable: downloads.networkAvailable, canTransfer: downloads.canTransfer, work: nil)
        }
        var facts: [String?]
        if let episode = record.episode {
            let minutes = episode.runtimeMinutes.flatMap { $0 > 0 ? "\($0)m" : nil }
            facts = [episode.episode.map { "Episode \($0)" }, minutes]
        } else {
            let bytes = record.phase == .completed ? record.receivedBytes : record.expectedBytes ?? 0
            facts = [
                record.media.releaseInfo.map { String($0.prefix { $0.isNumber }) },
                bytes > 0 ? bytes.formatted(.byteCount(style: .file)) : nil,
            ]
        }
        facts = facts.filter { $0?.isEmpty == false }
        let plain = record.phase == .completed ? "Downloaded" : "Downloading"
        return facts.isEmpty ? plain : facts.compactMap { $0 }.joined(separator: " • ")
    }

    /// Everything worth knowing in one line: "1.2 GB of 4.5 GB · 12 MB/s · 5 min left".
    @MainActor func summary(_ progress: DownloadProgress, networkAvailable: Bool, canTransfer: Bool) -> String
    {
        func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
        if record.phase == .completed { return size(record.receivedBytes) }
        let moving = record.phase == .downloading && progress.work == nil && record.message == nil
        var parts: [String] = []
        if !moving || progress.bytes == 0 {
            parts.append(
                status(networkAvailable: networkAvailable, canTransfer: canTransfer, work: progress.work))
        }
        if progress.bytes > 0, progress.work == nil {
            parts.append(size(progress.bytes) + (progress.total.map { " of " + size($0) } ?? ""))
        }
        if moving, progress.currentSpeed > 0 {
            parts.append(size(Int64(min(progress.currentSpeed, 1e15))) + "/s")
            if let seconds = progress.remaining, seconds.isFinite { parts.append(Self.timeLeft(seconds)) }
        }
        return parts.joined(separator: " · ")
    }

    private static func timeLeft(_ seconds: Double) -> String {
        let minutes = Int(min(seconds / 60, 99_999).rounded(.up))
        if minutes <= 1 { return "1 min left" }
        return minutes < 60 ? "\(minutes) min left" : "\(minutes / 60)h \(minutes % 60)m left"
    }

    @MainActor func fraction(_ progress: DownloadProgress) -> Double? {
        if record.phase == .completed { return 1 }
        if let work = progress.work { return Double(work.units) / 1_000_000 }
        guard let total = progress.total, total > 0 else { return nil }
        let received = min(1, max(0, Double(progress.bytes) / Double(total)))
        // What Vesper downloads itself still has to be unpacked or joined, which gets the end of the bar.
        return record.runsInApp ? received * 0.9 : received
    }

    static func preferredID(in records: [DownloadRecord], keeping selection: UUID?) -> UUID? {
        if let selection, records.contains(where: { $0.id == selection }) { return selection }
        let order: [DownloadPhase] = [
            .downloading, .preparing, .queued, .failed, .paused, .pausing, .completed,
        ]
        for phase in order {
            if let record = records.first(where: { $0.phase == phase }) { return record.id }
        }
        return nil
    }
}
