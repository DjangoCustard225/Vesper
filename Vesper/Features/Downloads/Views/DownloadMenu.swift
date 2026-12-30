import SwiftUI
import VesperCore

/// The ⋯ at the end of a download's row.
struct DownloadMenuButton<Items: View>: View {
    let name: String
    @ViewBuilder let items: Items

    var body: some View {
        Menu {
            items
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 19, weight: .semibold))
                .foregroundStyle(.secondary).frame(width: 26, height: 44, alignment: .trailing)
                .contentShape(Rectangle().inset(by: -8))
        }
        .buttonStyle(.plain).accessibilityLabel("Options for \(name)")
    }
}

/// What can be done with one download, also offered by touching and holding its row.
struct DownloadMenu: View {
    @Environment(AppStore.self) private var store
    let record: DownloadRecord
    /// Opens the title's own page, where that isn't where this is.
    var showTitle: ((MediaItem) -> Void)? = nil
    var showDetails: (() -> Void)? = nil
    let share: () -> Void
    @Binding var removing: DownloadRemoval?

    private var waiting: [DownloadRecord] { store.downloads.records.filter { $0.phase != .completed } }

    var body: some View {
        if record.phase == .completed {
            Button("Share", systemImage: "square.and.arrow.up", action: share)
        } else {
            // The size, speed and time left, which the row leaves out.
            Section(progress) { transfer }
        }
        if let showDetails { Button("Download Details", systemImage: "info", action: showDetails) }
        if let showTitle { DownloadTitleButton(media: record.media, show: showTitle) }
        Button(
            record.phase == .completed ? "Remove Download" : "Cancel Download",
            systemImage: record.phase == .completed ? "trash" : "xmark", role: .destructive
        ) { removing = .one(record) }
    }

    private var progress: String {
        DownloadTransferPresentation(record: record).summary(
            store.downloads.progress(for: record), networkAvailable: store.downloads.networkAvailable,
            canTransfer: store.downloads.canTransfer)
    }

    @ViewBuilder private var transfer: some View {
        let waiting = waiting
        switch DownloadTransferPresentation(record: record).action {
        case .pause:
            Button("Pause", systemImage: "pause") { store.downloads.requestPause(record.id) }
        case .resume, .retry:
            Button(record.phase == .failed ? "Try Again" : "Resume", systemImage: "arrow.clockwise") {
                store.downloads.requestResume(record.id)
            }
        // Asked for by tapping the symbol on the row.
        case .play, .chooseVideo, .enterPassword: EmptyView()
        }
        if waiting.count > 1 {
            if record.id != waiting.first?.id {
                Button("Download First", systemImage: "arrow.up.to.line") {
                    store.downloads.reorder([record.id] + waiting.map(\.id).filter { $0 != record.id })
                }
            }
            DownloadPauseAllButton(records: waiting)
        }
    }
}

struct DownloadTitleButton: View {
    let media: MediaItem
    let show: (MediaItem) -> Void

    var body: some View {
        Button(media.type == "series" ? "Go to Show" : "Go to Movie", systemImage: "info.circle") {
            show(media)
        }
    }
}

/// Pauses everything that is moving, or resumes everything once nothing is.
struct DownloadPauseAllButton: View {
    @Environment(AppStore.self) private var store
    let records: [DownloadRecord]

    var body: some View {
        if records.contains(where: { $0.phase == .queued || $0.phase.isActive }) {
            Button("Pause All", systemImage: "pause.circle") {
                Haptics.play(.light)
                store.downloads.pauseAll()
            }
        } else if records.contains(where: {
            $0.phase == .paused && $0.usenetNeedsPassword != true && $0.usenetFiles == nil
        }) {
            Button("Resume All", systemImage: "play.circle") {
                Haptics.play(.light)
                store.downloads.resumeAll()
            }
        }
    }
}
