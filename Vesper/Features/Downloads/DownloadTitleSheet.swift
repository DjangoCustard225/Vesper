import SwiftUI
import VesperCore

/// A title's downloads. A single one gets the page to itself, with its actions spelled out; several,
/// such as a show's episodes, are a list to play and remove from.
struct DownloadTitleSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    let media: MediaItem
    var completedOnly = false
    @State private var router = DownloadPlaybackRouter()
    @State private var removing: DownloadRecord?
    @State private var exportSession = DownloadExportSession()

    private var records: [DownloadRecord] {
        store.downloads.records.filter {
            $0.media.isSameTitle(as: media) && (!completedOnly || $0.phase == .completed)
        }
        .sorted { lhs, rhs in
            if lhs.episode?.season != rhs.episode?.season {
                return (lhs.episode?.season ?? 0) < (rhs.episode?.season ?? 0)
            }
            if lhs.episode?.episode != rhs.episode?.episode {
                return (lhs.episode?.episode ?? 0) < (rhs.episode?.episode ?? 0)
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    var body: some View {
        @Bindable var exportSession = exportSession
        let records = records
        Group {
            if records.count > 1 {
                list(records)
            } else if let record = records.first {
                single(record)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appBackground()
        // One height at a time, on a solid background. A sheet that can be dragged between heights is
        // drawn smaller and on glass at half height, so its text changed size and brightness as it grew.
        .presentationDetents([records.count > 1 || dynamicType.isAccessibilitySize ? .large : .medium])
        .presentationBackground(Design.background).presentationDragIndicator(.visible)
        .onChange(of: records.isEmpty) { _, empty in if empty { dismiss() } }
        .downloadedPlayback(router, knownEpisodes: records.compactMap(\.episode))
        // Presenting the share sheet keeps the file in use; closing this page lets it go.
        .onRemoval { [exportSession] in exportSession.finish() }
        .sheet(item: $exportSession.item, onDismiss: exportSession.finish) { item in
            DownloadExportSheet(url: item.url, completion: exportSession.finish)
        }
        .confirmationDialog(
            removing?.phase == .completed ? "Remove this download?" : "Cancel this download?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible
        ) {
            if let removing {
                Button(removeTitle(removing), role: .destructive) {
                    Haptics.play(.light)
                    store.downloads.requestRemove([removing.id])
                }
            }
        }
    }

    private func play(_ record: DownloadRecord) {
        router.play(record, store: store, knownEpisodes: records.compactMap(\.episode))
    }

    private func removeTitle(_ record: DownloadRecord) -> String {
        record.phase == .completed ? "Remove Download" : "Cancel Download"
    }

    // MARK: - Several

    private func list(_ records: [DownloadRecord]) -> some View {
        let seasons = Dictionary(grouping: records) { $0.episode?.season }
            .sorted { ($0.key ?? 0) < ($1.key ?? 0) }
        return List {
            Section {
                header(records[0], detail: summary(records)).listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 12, leading: 4, bottom: 4, trailing: 4))
            }
            ForEach(seasons, id: \.key) { season, records in
                Section {
                    ForEach(records) { record in row(record) }
                } header: {
                    if seasons.count > 1, let season {
                        Text(season == 0 ? "Specials" : "Season \(season)")
                    }
                }
            }
        }
        .listStyle(.insetGrouped).scrollContentBackground(.hidden)
        .animation(.smooth(duration: 0.3), value: records.map(\.id))
    }

    private func row(_ record: DownloadRecord) -> some View {
        DownloadRow(
            record: record, picture: .still, title: name(of: record), subtitle: kicker(of: record),
            open: record.phase == .completed ? { play(record) } : nil, play: { play(record) }
        )
        .swipeActions(allowsFullSwipe: false) { removeButton(record).tint(.red) }
        .contextMenu {
            if record.phase == .completed {
                Button("Share", systemImage: "square.and.arrow.up") { share(record) }
            }
            removeButton(record)
        }
    }

    private func removeButton(_ record: DownloadRecord) -> some View {
        Button(
            record.phase == .completed ? "Remove" : "Cancel",
            systemImage: record.phase == .completed ? "trash" : "xmark", role: .destructive
        ) { removing = record }
    }

    /// An episode's name, or for several copies of a film the file each one is.
    private func name(of record: DownloadRecord) -> String {
        record.episode?.displayTitle ?? DownloadTransferPresentation(record: record).filename
            ?? record.subtitle ?? media.name
    }

    private func kicker(of record: DownloadRecord) -> String? {
        guard let episode = record.episode, episode.season != nil, episode.episode != nil else { return nil }
        return episode.label
    }

    private func summary(_ records: [DownloadRecord]) -> String {
        let ready = records.filter { $0.phase == .completed }
        let size = ready.reduce(0) { $0 + $1.receivedBytes }
        let waiting = records.count - ready.count
        return [
            ready.isEmpty ? nil : "\(ready.count) ready to watch",
            waiting == 0 ? nil : "\(waiting) on the way",
            size > 0 ? size.formatted(.byteCount(style: .file)) : nil,
        ].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: - One

    private func single(_ record: DownloadRecord) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header(record, detail: record.subtitle)
                DownloadProgressLine(record: record, height: 6)
                VStack(spacing: 12) {
                    DownloadTransferAction(record: record, prominent: true) { play(record) }.id(record.id)
                    HStack(spacing: 12) {
                        if record.phase == .completed {
                            secondary("Share", "square.and.arrow.up") { share(record) }
                                .disabled(exportSession.preparing || exportSession.item != nil)
                        }
                        secondary(removeTitle(record), "trash") { removing = record }
                    }
                }
                details(record)
            }
            .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 32)
            .frame(maxWidth: 680).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
    }

    private func secondary(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 24)
        }
        .buttonStyle(.glass).buttonBorderShape(.capsule).controlSize(.large)
    }

    private func share(_ record: DownloadRecord) {
        exportSession.prepare(record, downloads: store.downloads)
    }

    private func header(_ record: DownloadRecord, detail: String?) -> some View {
        HStack(spacing: 16) {
            DownloadPicture(record: record, height: dynamicType.isAccessibilitySize ? 84 : 108)
            VStack(alignment: .leading, spacing: 6) {
                Text(media.name).font(.title3.bold()).accessibilityAddTraits(.isHeader)
                if let detail, detail != media.name {
                    Text(detail).font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder private func details(_ record: DownloadRecord) -> some View {
        let filename = DownloadTransferPresentation(record: record).filename
        let status = record.phase == .completed ? nil : store.downloads.backgroundStatus
        if filename != nil || status != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let filename { Text(filename).textSelection(.enabled) }
                if let status { Text(status) }
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
