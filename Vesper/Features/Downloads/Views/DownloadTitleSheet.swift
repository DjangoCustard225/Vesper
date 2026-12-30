import SwiftUI
import VesperCore

/// A title's downloads over the page it was opened from. A single one is shown by itself, with its actions
/// spelled out; several, such as a show's episodes, are the same list as in Downloads.
struct DownloadTitleSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let media: MediaItem
    var completedOnly = false
    /// Opens the title's own page under this sheet, or one asked for from the player.
    let showPage: (AppPage) -> Void
    @State private var router = DownloadPlaybackRouter()
    @State private var removing: DownloadRemoval?
    @State private var exportSession = DownloadExportSession()

    /// More than one when it was opened. It stays a list while they are removed one by one.
    @State private var isList: Bool?

    private var records: [DownloadRecord] {
        store.downloads.downloads(of: media, completedOnly: completedOnly)
    }

    var body: some View {
        @Bindable var exportSession = exportSession
        let records = records
        let isList = isList ?? (records.count > 1)
        Group {
            if isList {
                NavigationStack {
                    DownloadedTitleView(media: media, completedOnly: completedOnly) {
                        dismiss()
                        showPage($0)
                    }
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
                    }
                }
            } else if let record = records.first {
                single(record)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .appBackground()
        // One height at a time, on a solid background. A sheet that can be dragged between heights is
        // drawn smaller and on glass at half height, so its text changed size and brightness as it grew.
        .presentationDetents([isList || dynamicType.isAccessibilitySize ? .large : .medium])
        .presentationBackground(Design.background).presentationDragIndicator(.visible)
        .onAppear { self.isList = isList }
        .onChange(of: records.isEmpty) { _, empty in if empty { dismiss() } }
        .downloadedPlayback(
            router, knownEpisodes: records.compactMap(\.episode),
            showPage: {
                dismiss()
                showPage($0)
            }
        )
        // Presenting the share sheet keeps the file in use; closing this page lets it go.
        .onRemoval { [exportSession] in exportSession.finish() }
        .sheet(item: $exportSession.item, onDismiss: exportSession.finish) { item in
            DownloadExportSheet(url: item.url, completion: exportSession.finish)
        }
    }

    private func play(_ record: DownloadRecord) {
        router.play(record, store: store, knownEpisodes: records.compactMap(\.episode))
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
                        secondary(DownloadRemoval.one(record).button, "trash") { removing = .one(record) }
                            .confirmsRemoval($removing)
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
        let needsVesperOpen = record.phase != .completed && store.downloads.needsVesperOpen
        if filename != nil || needsVesperOpen {
            VStack(alignment: .leading, spacing: 6) {
                if let filename { Text(filename).textSelection(.enabled) }
                if needsVesperOpen { Text("Keep Vesper open to finish downloading.") }
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
    }
}
