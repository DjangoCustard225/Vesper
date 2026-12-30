import SwiftUI
import VesperCore

/// A title's downloads, finished or not: a film, or a show's episodes together.
struct DownloadedTitle: Identifiable {
    let media: MediaItem
    let records: [DownloadRecord]
    var id: String { media.key }
    var ids: Set<UUID> { Set(records.map(\.id)) }

    /// A film with one copy, which needs no page of its own to list it.
    var single: DownloadRecord? { media.type != "series" && records.count == 1 ? records[0] : nil }

    /// "Downloading 1 Episode", or "3 Episodes" once they are all here.
    var summary: String {
        let running = records.count { $0.phase == .queued || $0.phase.isActive }
        if running > 0 { return "Downloading " + named(running) }
        let stopped = records.count {
            $0.phase == .failed || $0.usenetNeedsPassword == true || $0.usenetFiles != nil
        }
        if stopped > 0 { return named(stopped) + (stopped == 1 ? " Needs Attention" : " Need Attention") }
        let paused = records.count { $0.phase == .paused }
        return paused > 0 ? named(paused) + " Paused" : named(records.count)
    }

    private func named(_ count: Int) -> String {
        let one = media.type == "series" ? "Episode" : "Download"
        return count == 1 ? "1 " + one : "\(count) \(one)s"
    }

    /// Those still on their way first, in the order they download.
    static func all(in records: [DownloadRecord]) -> [DownloadedTitle] {
        let ordered = records.filter { $0.phase != .completed } + records.filter { $0.phase == .completed }
        return MediaIdentity.unique(ordered.map(\.media)).map { media in
            DownloadedTitle(media: media, records: records.filter { $0.media.isSameTitle(as: media) })
        }
    }
}

/// A show, or a film with several copies, which opens a page of its own.
struct DownloadedTitleRow: View {
    let title: DownloadedTitle
    @Binding var selection: DownloadSelection
    let open: () -> Void

    private var unfinished: [DownloadRecord] { title.records.filter { $0.phase != .completed } }

    var body: some View {
        DownloadRow(
            record: title.records[0], picture: .poster, title: title.media.name, subtitle: title.summary,
            ids: title.ids, selection: $selection, open: open
        ) {
            Button(action: open) {
                HStack(spacing: 11) {
                    if !unfinished.isEmpty { DownloadMark(records: unfinished) }
                    Image(systemName: "chevron.right").font(.system(size: 16, weight: .semibold))
                }
                .frame(minHeight: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityHidden(true)
        }
    }
}
