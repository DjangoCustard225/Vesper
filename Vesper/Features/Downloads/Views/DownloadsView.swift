import SwiftUI
import VesperCore

/// Every download, title by title, as in Apple's TV app: what is on its way, then what is ready to watch.
struct DownloadsView: View {
    @Environment(AppStore.self) private var store
    @State private var router = DownloadPlaybackRouter()
    /// A show, whose episodes are on a page of their own.
    @State private var opened: MediaItem?
    /// A film's download, shown by itself.
    @State private var inspected: MediaItem?
    @State private var page: AppPage?
    @State private var selection = DownloadSelection()
    @State private var removing: DownloadRemoval?
    @State private var exportSession = DownloadExportSession()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var exportSession = exportSession
        let records = store.downloads.records
        let titles = DownloadedTitle.all(in: records)
        DownloadList(groups: [.init(items: titles)]) { row($0) }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: titles.map(\.id))
            .overlay {
                if titles.isEmpty {
                    ContentUnavailableView(
                        "No Downloads", systemImage: "arrow.down.circle",
                        description: Text(
                            "Open a movie or show and tap the arrow at the top to watch it offline."))
                }
            }
            .measuresScrolling("Downloads")
            .navigationTitle("Downloaded").navigationBarTitleDisplayMode(.large)
            .editsDownloads($selection, records: records, removing: $removing)
            .confirmsRemoval($removing)
            .navigationDestination(item: $opened) { DownloadedTitleView(media: $0) { page = $0 } }
            .navigationDestination(item: $page) { $0.view }
            .sheet(item: $inspected) { DownloadTitleSheet(media: $0) { page = $0 } }
            .downloadedPlayback(router, showPage: { page = $0 })
            .onRemoval { [exportSession] in exportSession.finish() }
            .sheet(item: $exportSession.item, onDismiss: exportSession.finish) { item in
                DownloadExportSheet(url: item.url, completion: exportSession.finish)
            }
    }

    @ViewBuilder private func row(_ title: DownloadedTitle) -> some View {
        if let record = title.single {
            DownloadRow(
                record: record, picture: .poster, title: title.media.name,
                subtitle: DownloadTransferPresentation(record: record).caption(store.downloads),
                ids: [record.id], selection: $selection,
                open: {
                    if record.phase == .completed {
                        router.play(record, store: store)
                    } else {
                        inspected = title.media
                    }
                }
            ) {
                HStack(spacing: 0) {
                    DownloadTransferAction(record: record)
                    DownloadMenuButton(name: title.media.name) { menu(record) }
                }
            }
            .swipeActions(allowsFullSwipe: false) { removeButton(.one(record), record.phase == .completed) }
            .contextMenu { menu(record) }
        } else {
            DownloadedTitleRow(title: title, selection: $selection) { opened = title.media }
                .swipeActions(allowsFullSwipe: false) { removeButton(.removing(title), true) }
                .contextMenu {
                    DownloadTitleButton(media: title.media) { page = .title($0) }
                    Button("Remove", systemImage: "trash", role: .destructive) { removing = .removing(title) }
                }
        }
    }

    private func menu(_ record: DownloadRecord) -> some View {
        DownloadMenu(
            record: record, showTitle: { page = .title($0) }, showDetails: { inspected = record.media },
            share: { exportSession.prepare(record, downloads: store.downloads) }, removing: $removing)
    }

    private func removeButton(_ removal: DownloadRemoval, _ isFinished: Bool) -> some View {
        Button(
            isFinished ? "Remove" : "Cancel", systemImage: isFinished ? "trash" : "xmark", role: .destructive
        ) { removing = removal }
        .tint(.red)
    }
}
