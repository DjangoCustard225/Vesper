import SwiftUI
import VesperCore

/// Every download in one place: what is on its way, what is ready to watch, and the space it takes.
struct DownloadsView: View {
    @Environment(AppStore.self) private var store
    /// Offered from the Library. Settings leads here itself.
    var showsSettings = false
    @State private var router = DownloadPlaybackRouter()
    @State private var opened: MediaItem?
    @State private var detail: MediaItem?
    @State private var removing: Removal?

    private struct Removal {
        let ids: Set<UUID>
        let question: String
        let button: String
    }

    /// A title's finished downloads: a film, or a show's episodes together.
    private struct Title: Identifiable {
        let media: MediaItem
        let records: [DownloadRecord]
        var id: String { media.key }

        var summary: String {
            let size = records.reduce(0) { $0 + $1.receivedBytes }.formatted(.byteCount(style: .file))
            guard media.type == "series" else { return size }
            return (records.count == 1 ? "1 episode" : "\(records.count) episodes") + " · " + size
        }
    }

    private var titles: [Title] {
        let completed = store.downloads.completed
        return MediaIdentity.unique(completed.map(\.media)).map { media in
            Title(media: media, records: completed.filter { $0.media.isSameTitle(as: media) })
        }
    }

    var body: some View {
        let active = store.downloads.records.filter { $0.phase != .completed }
        let titles = titles
        List {
            if !active.isEmpty { downloading(active) }
            if !titles.isEmpty { ready(titles) }
            if !active.isEmpty || !titles.isEmpty { DownloadStorageSection() }
        }
        .listStyle(.insetGrouped).appScrollEdges()
        .animation(.smooth(duration: 0.3), value: store.downloads.records.map(\.phase))
        .overlay {
            if active.isEmpty, titles.isEmpty {
                ContentUnavailableView(
                    "No Downloads", systemImage: "arrow.down.circle",
                    description: Text(
                        "Open a movie or show and tap the arrow at the top to watch it offline."))
            }
        }
        .navigationTitle("Downloads").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsSettings {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        DownloadsSettingsView(linksToDownloads: false)
                    } label: {
                        Label("Download Settings", systemImage: "gearshape")
                    }
                }
            }
        }
        .navigationDestination(item: $detail) { DetailView(item: $0) }
        .sheet(item: $opened) { DownloadTitleSheet(media: $0) }
        .downloadedPlayback(router)
        .confirmationDialog(
            removing?.question ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            if let removing {
                Button(removing.button, role: .destructive) {
                    Haptics.play(.light)
                    store.downloads.requestRemove(removing.ids)
                }
            }
        }
    }

    private func downloading(_ records: [DownloadRecord]) -> some View {
        Section {
            ForEach(records) { record in
                DownloadRow(
                    record: record, picture: .poster, title: record.media.name, subtitle: record.subtitle,
                    open: { opened = record.media }, play: {}
                )
                .swipeActions(allowsFullSwipe: false) {
                    Button("Cancel", systemImage: "xmark", role: .destructive) { cancel(record) }.tint(.red)
                }
                .contextMenu {
                    titleButton(record.media)
                    Button("Cancel", systemImage: "xmark", role: .destructive) { cancel(record) }
                }
            }
            .onMove { offsets, destination in
                var ids = records.map(\.id)
                ids.move(fromOffsets: offsets, toOffset: destination)
                store.downloads.reorder(ids)
            }
        } header: {
            HStack {
                Text("Downloading")
                Spacer()
                DownloadPauseAllButton(records: records)
            }
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if records.count > DownloadPolicy.parallelLimit {
                    Text("Touch and hold a download, then drag it to change the order.")
                }
                if let status = store.downloads.backgroundStatus { Text(status) }
            }
        }
    }

    private func ready(_ titles: [Title]) -> some View {
        Section("Ready to Watch") {
            ForEach(titles) { title in
                HStack(spacing: 14) {
                    Button {
                        opened = title.media
                    } label: {
                        HStack(spacing: 14) {
                            DownloadPicture(record: title.records[0])
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title.media.name).font(.headline).lineLimit(2)
                                Text(title.summary).font(.subheadline).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if title.records.count == 1 {
                        DownloadTransferAction(record: title.records[0]) {
                            router.play(title.records[0], store: store)
                        }
                    } else {
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary).accessibilityHidden(true)
                    }
                }
                .padding(.vertical, 4)
                .swipeActions(allowsFullSwipe: false) {
                    Button("Remove", systemImage: "trash", role: .destructive) { remove(title) }.tint(.red)
                }
                .contextMenu {
                    titleButton(title.media)
                    Button("Remove", systemImage: "trash", role: .destructive) { remove(title) }
                }
            }
        }
    }

    private func titleButton(_ media: MediaItem) -> some View {
        Button(media.type == "series" ? "Go to Show" : "Go to Movie", systemImage: "info.circle") {
            detail = media
        }
    }

    private func cancel(_ record: DownloadRecord) {
        removing = Removal(ids: [record.id], question: "Cancel this download?", button: "Cancel Download")
    }

    private func remove(_ title: Title) {
        let several = title.records.count > 1
        removing = Removal(
            ids: Set(title.records.map(\.id)),
            question: several
                ? "Remove \(title.records.count) downloads of \(title.media.name)?"
                : "Remove the download of \(title.media.name)?",
            button: several ? "Remove All" : "Remove Download")
    }
}

/// Pauses everything that is moving, or resumes everything once nothing is.
private struct DownloadPauseAllButton: View {
    @Environment(AppStore.self) private var store
    let records: [DownloadRecord]

    var body: some View {
        if records.contains(where: { $0.phase == .queued || $0.phase.isActive }) {
            Button("Pause All") {
                Haptics.play(.light)
                store.downloads.pauseAll()
            }
            .font(.subheadline.weight(.semibold)).textCase(nil)
        } else if records.contains(where: {
            $0.phase == .paused && $0.usenetNeedsPassword != true && $0.usenetFiles == nil
        }) {
            Button("Resume All") {
                Haptics.play(.light)
                store.downloads.resumeAll()
            }
            .font(.subheadline.weight(.semibold)).textCase(nil)
        }
    }
}
