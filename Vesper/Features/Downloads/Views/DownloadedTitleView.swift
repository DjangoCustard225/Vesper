import SwiftUI
import VesperCore

/// A show's downloaded episodes, season by season, or a film's copies.
struct DownloadedTitleView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let media: MediaItem
    var completedOnly = false
    /// Opens the title's own page, or one asked for from the player.
    let showPage: (AppPage) -> Void
    @State private var router = DownloadPlaybackRouter()
    @State private var selection = DownloadSelection()
    @State private var removing: DownloadRemoval?
    @State private var exportSession = DownloadExportSession()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        @Bindable var exportSession = exportSession
        let records = store.downloads.downloads(of: media, completedOnly: completedOnly)
        DownloadList(groups: groups(records)) { row($0) }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: records.map(\.id))
            .navigationTitle(media.name).navigationBarTitleDisplayMode(.large)
            .measuresScrolling("Downloads")
            .editsDownloads($selection, records: records, removing: $removing)
            .confirmsRemoval($removing)
            .onChange(of: records.isEmpty) { _, isEmpty in if isEmpty { dismiss() } }
            .downloadedPlayback(
                router, knownEpisodes: records.compactMap(\.episode), showPage: showPage
            )
            // Presenting the share sheet keeps the file in use; closing this page lets it go.
            .onRemoval { [exportSession] in exportSession.finish() }
            .sheet(item: $exportSession.item, onDismiss: exportSession.finish) { item in
                DownloadExportSheet(url: item.url, completion: exportSession.finish)
            }
    }

    private func groups(_ records: [DownloadRecord]) -> [DownloadGroup<DownloadRecord>] {
        let seasons = Dictionary(grouping: records) { $0.episode?.season }
        return seasons.sorted { ($0.key ?? 0) < ($1.key ?? 0) }.map { season, records in
            .init(title: season.map { $0 == 0 ? "Specials" : "Season \($0)" }, items: records)
        }
    }

    private func row(_ record: DownloadRecord) -> some View {
        let name = name(of: record)
        return DownloadRow(
            record: record, picture: .still, title: name,
            subtitle: DownloadTransferPresentation(
                record: record
            ).caption(store.downloads), ids: [record.id], selection: $selection,
            open: record.phase == .completed ? { play(record) } : nil
        ) {
            HStack(spacing: 0) {
                DownloadTransferAction(record: record)
                DownloadMenuButton(name: name) { menu(record) }
            }
        }
        .swipeActions(allowsFullSwipe: false) {
            Button(
                record.phase == .completed ? "Remove" : "Cancel",
                systemImage: record.phase == .completed ? "trash" : "xmark", role: .destructive
            ) { removing = .one(record) }
            .tint(.red)
        }
        .contextMenu { menu(record) }
    }

    private func menu(_ record: DownloadRecord) -> some View {
        DownloadMenu(
            record: record, showTitle: { showPage(.title($0)) },
            share: { exportSession.prepare(record, downloads: store.downloads) }, removing: $removing)
    }

    /// An episode's name, or for several copies of a film the file each one is.
    private func name(of record: DownloadRecord) -> String {
        record.episode?.displayTitle ?? DownloadTransferPresentation(record: record).filename
            ?? record.subtitle ?? media.name
    }

    private func play(_ record: DownloadRecord) {
        let episodes = store.downloads.downloads(of: media, completedOnly: completedOnly).compactMap(
            \.episode)
        router.play(record, store: store, knownEpisodes: episodes)
    }
}

extension DownloadManager {
    /// A title's downloads, in the order of its episodes.
    func downloads(of media: MediaItem, completedOnly: Bool = false) -> [DownloadRecord] {
        records.filter { $0.media.isSameTitle(as: media) && (!completedOnly || $0.phase == .completed) }
            .sorted { first, second in
                let one = (first.episode?.season ?? 0, first.episode?.episode ?? 0)
                let other = (second.episode?.season ?? 0, second.episode?.episode ?? 0)
                return one == other ? first.createdAt > second.createdAt : one < other
            }
    }
}
