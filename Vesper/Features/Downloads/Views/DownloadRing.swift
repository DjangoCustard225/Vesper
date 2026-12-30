import SwiftUI
import VesperCore

/// A ring that fills as something downloads, with a mark in the middle once it has stopped.
struct ProgressRing: View {
    let fraction: Double?
    /// A symbol for the middle, and how much of the ring it takes up.
    var mark: String? = nil
    var diameter: CGFloat = 22
    var lineWidth: CGFloat = 2.5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().stroke(.primary.opacity(0.25), lineWidth: lineWidth)
            if let fraction {
                Circle().trim(from: 0, to: max(0.02, fraction))
                    .stroke(.primary, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .linear(duration: 0.4), value: fraction)
            }
            if let mark {
                Image(systemName: mark).font(.system(size: diameter * 0.38, weight: .bold))
            }
        }
        .frame(width: diameter, height: diameter)
    }
}

/// One download's ring, shared by the title page's download button and Library posters.
struct DownloadRing: View {
    @Environment(AppStore.self) private var store
    let record: DownloadRecord
    var diameter: CGFloat = 22
    var lineWidth: CGFloat = 2.5

    private var paused: Bool { record.phase == .paused || record.phase == .pausing }

    var body: some View {
        let progress = store.downloads.progress(for: record)
        let fraction = DownloadTransferPresentation(record: record).fraction(progress)
        ProgressRing(
            fraction: fraction,
            mark: record.phase == .failed ? "exclamationmark" : paused ? "pause.fill" : nil,
            diameter: diameter, lineWidth: lineWidth
        )
        .accessibilityValue(status(fraction))
    }

    private func status(_ fraction: Double?) -> String {
        if record.phase == .failed { return "Download failed" }
        if paused { return "Paused" }
        return fraction.map { "Downloading, \(Int(($0 * 100).rounded(.down))) percent" } ?? "Downloading"
    }
}

/// Several unfinished downloads as one small ring, or a symbol once they have all stopped. As small as the
/// TV app's, a mark inside the ring couldn't be read.
struct DownloadMark: View {
    @Environment(AppStore.self) private var store
    let records: [DownloadRecord]

    private var symbol: String? {
        if records.contains(where: { $0.phase == .queued || $0.phase.isActive }) { return nil }
        return records.contains { $0.phase == .failed } ? "exclamationmark.circle" : "pause.circle"
    }

    var body: some View {
        if let symbol {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(.secondary)
        } else {
            let known = records.compactMap {
                DownloadTransferPresentation(record: $0).fraction(store.downloads.progress(for: $0))
            }
            ProgressRing(
                fraction: known.isEmpty ? nil : known.reduce(0, +) / Double(records.count), diameter: 12,
                lineWidth: 2)
        }
    }
}

/// Every unfinished download as one ring, for the Library's way into Downloads. An arrow when there
/// are none.
struct DownloadsSymbol: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let active = store.downloads.records.filter { $0.phase != .completed }
        if active.isEmpty {
            Image(systemName: "arrow.down.circle")
        } else {
            let known = active.compactMap {
                DownloadTransferPresentation(record: $0).fraction(store.downloads.progress(for: $0))
            }
            ProgressRing(
                fraction: known.isEmpty ? nil : known.reduce(0, +) / Double(active.count), mark: mark(active),
                diameter: 20)
        }
    }

    /// Nothing while anything is still moving.
    private func mark(_ active: [DownloadRecord]) -> String? {
        if active.contains(where: { $0.phase == .queued || $0.phase.isActive }) { return nil }
        return active.contains { $0.phase == .failed } ? "exclamationmark" : "pause.fill"
    }
}

/// A Library poster's corner badge while its title downloads: the same circle as the downloaded and
/// watched badges, holding the progress ring. Posters stay fully visible.
struct DownloadProgressBadge: View {
    let record: DownloadRecord

    var body: some View {
        DownloadRing(record: record, diameter: 17, lineWidth: 2)
            .foregroundStyle(.white)
            .frame(width: 28, height: 28)
            // A plain disc, as on the other badges: a material blurs live on each scroll frame.
            .background(.black.opacity(0.55), in: Circle())
            .environment(\.colorScheme, .dark)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}
