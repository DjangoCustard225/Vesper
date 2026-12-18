import SwiftUI
import UIKit
import VesperCore

/// A title's downloads: the chosen one's poster, progress and actions, and every download of the
/// title as a card below when there is more than one.
struct DownloadTitleSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let media: MediaItem
    var completedOnly = false
    var initialSelectedID: UUID? = nil
    @Environment(\.dynamicTypeSize) private var dynamicType
    @Environment(\.displayScale) private var displayScale
    @State private var selectedID: UUID?
    @State private var router = DownloadPlaybackRouter()
    @State private var removalTarget: DownloadRecord?
    @State private var confirmingRemoval = false
    @State private var closingAfterRemoval = false
    @State private var removingDownload = false
    @State private var exportSession = DownloadExportSession()
    private var downloads: DownloadManager { store.downloads }
    private var records: [DownloadRecord] {
        downloads.records.filter {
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
    private var featured: DownloadRecord? {
        let id = DownloadTransferPresentation.preferredID(
            in: records, keeping: selectedID ?? initialSelectedID)
        return records.first { $0.id == id }
    }
    /// One height at a time, on a solid background. A sheet that can be dragged between heights is
    /// drawn smaller and on glass at half height, so its text changed size and brightness as it grew.
    private var detent: PresentationDetent {
        records.count > 1 || dynamicType.isAccessibilitySize ? .large : .medium
    }

    var body: some View {
        @Bindable var exportSession = exportSession
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let record = featured {
                    featuredContent(record)
                    if records.count > 1 { downloadCards(selected: record) }
                    details(record)
                }
            }
            .padding(.horizontal, 20).padding(.top, 28).padding(.bottom, 32)
            .frame(maxWidth: 680).frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .appBackground()
        .overlay {
            if records.isEmpty {
                ContentUnavailableView("No downloads", systemImage: "arrow.down.circle")
            }
        }
        .presentationDetents([detent])
        .presentationBackground(Design.background)
        .presentationDragIndicator(.visible)
        .onChange(of: records.map(\.id), initial: true) { _, _ in
            selectedID = DownloadTransferPresentation.preferredID(
                in: records, keeping: selectedID ?? initialSelectedID)
        }
        .downloadedPlayback(router, knownEpisodes: records.compactMap(\.episode))
        .background { DownloadExportLifetime(session: exportSession).frame(width: 0, height: 0) }
        .sheet(item: $exportSession.item, onDismiss: exportSession.finish) { item in
            DownloadExportSheet(url: item.url, completion: exportSession.finish)
        }
        .confirmationDialog(
            removalTarget?.phase == .completed ? "Remove this download?" : "Cancel this download?",
            isPresented: $confirmingRemoval,
            titleVisibility: .visible
        ) {
            Button(
                removalTarget?.phase == .completed ? "Remove Download" : "Cancel Download", role: .destructive
            ) {
                guard let target = removalTarget, !removingDownload else { return }
                removingDownload = true
                Task {
                    defer { removingDownload = false }
                    let removed = await downloads.removeDownloads([target.id])
                    Haptics.play(removed ? .light : .error)
                    if removed {
                        closingAfterRemoval = target.phase != .completed
                    }
                }
            }
        }
        .onChange(of: confirmingRemoval) { _, presented in
            if !presented {
                removalTarget = nil
                if closingAfterRemoval { dismiss() }
            }
        }
        .onChange(of: closingAfterRemoval) { _, closing in
            if closing, !confirmingRemoval { dismiss() }
        }
    }

    private func title(of record: DownloadRecord) -> String {
        record.episode?.displayTitle ?? record.subtitle ?? media.name
    }

    private func featuredContent(_ record: DownloadRecord) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            if dynamicType.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    poster(record)
                    heading(record)
                }
            } else {
                HStack(spacing: 16) {
                    poster(record)
                    heading(record)
                }
            }
            DownloadTransferProgress(record: record)
            if let message = DownloadTransferPresentation(record: record).supportingMessage {
                if record.phase == .failed {
                    ErrorNotice(message: message)
                } else {
                    // Same card as an error, for a choice the download is waiting on.
                    Label(message, systemImage: "info.circle")
                        .font(.subheadline).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Design.surface, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            HStack(spacing: 12) {
                DownloadTransferAction(record: record, prominent: true) {
                    router.play(record, store: store, knownEpisodes: records.compactMap(\.episode))
                }.id(record.id)
                Menu {
                    if record.phase == .completed {
                        Button("Share / Export", systemImage: "square.and.arrow.up") {
                            exportSession.prepare(record, downloads: downloads)
                        }.disabled(exportSession.preparing || exportSession.item != nil)
                    }
                    Button(
                        record.phase == .completed ? "Remove Download" : "Cancel Download",
                        systemImage: "trash", role: .destructive
                    ) {
                        removalTarget = record; confirmingRemoval = true
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 24, height: 24)
                }.buttonStyle(.glass).buttonBorderShape(.circle).controlSize(.large)
                    .disabled(removingDownload)
                    .frame(minWidth: Design.minimumHitTarget, minHeight: Design.minimumHitTarget)
                    .accessibilityLabel("Download options")
            }
        }
    }

    /// The title's poster, drawn like posters elsewhere, at full quality for its size.
    private func poster(_ record: DownloadRecord) -> some View {
        let height: CGFloat = dynamicType.isAccessibilitySize ? 84 : 108
        return Artwork(
            url: DownloadArtwork.url(record.media.poster, record: record, downloads: downloads),
            decodeSize: ArtworkDecodeSize(width: height * 2 / 3, height: height, scale: displayScale)
        )
        .frame(width: height * 2 / 3, height: height)
        .clipShape(RoundedRectangle(cornerRadius: Design.posterCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Design.posterCornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }

    private func heading(_ record: DownloadRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(media.name).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if let subtitle = record.subtitle, subtitle != media.name {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Every download of the title, such as each episode, with its own progress and action.
    private func downloadCards(selected record: DownloadRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Downloads").font(.title2.bold()).accessibilityAddTraits(.isHeader)
            ForEach(records) { candidate in
                DownloadCard(
                    record: candidate, title: title(of: candidate), selected: candidate.id == record.id,
                    select: { withAnimation(.smooth(duration: 0.3)) { selectedID = candidate.id } },
                    play: {
                        router.play(candidate, store: store, knownEpisodes: records.compactMap(\.episode))
                    })
            }
        }
    }

    @ViewBuilder private func details(_ record: DownloadRecord) -> some View {
        let filename = DownloadTransferPresentation(record: record).filename
        let connections = downloads.progress(for: record).connections
        let status = record.phase == .completed ? nil : downloads.backgroundStatus
        if filename != nil || connections > 0 || status != nil {
            DisclosureGroup {
                VStack(alignment: .leading, spacing: 12) {
                    if let filename {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Source filename").font(.caption).foregroundStyle(.secondary)
                            Text(filename).font(.subheadline).textSelection(.enabled)
                        }
                    }
                    if connections > 0 {
                        LabeledContent("Connections", value: String(connections)).font(.subheadline)
                    }
                    if let status {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
            } label: {
                Text("Details").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            }
            .tint(.secondary)
            .padding(18)
            .background(Design.surface, in: RoundedRectangle(cornerRadius: 16))
        }
    }
}

/// One download as a card: its still, episode, status and progress, and its own action. Tapping the
/// card shows it at the top of the page.
private struct DownloadCard: View {
    @Environment(AppStore.self) private var store
    @Environment(\.displayScale) private var displayScale
    let record: DownloadRecord
    let title: String
    let selected: Bool
    let select: () -> Void
    let play: () -> Void

    private var thumbnail: String? {
        DownloadArtwork.url(
            record.episode?.thumbnail ?? record.detailArtwork?.backdropURL ?? record.media.background
                ?? record.media.poster,
            record: record, downloads: store.downloads)
    }

    private var episodeLabel: String? {
        guard let episode = record.episode, episode.season != nil, episode.episode != nil else { return nil }
        return episode.label
    }

    var body: some View {
        let progress = store.downloads.progress(for: record)
        let presentation = DownloadTransferPresentation(record: record)
        let fraction = presentation.fraction(
            bytes: progress.bytes, total: progress.total, work: progress.work)
        let status = presentation.status(
            networkAvailable: store.downloads.networkAvailable, canTransfer: store.downloads.canTransfer,
            work: progress.work)
        HStack(spacing: 12) {
            Button(action: select) {
                HStack(spacing: 12) {
                    Artwork(
                        url: thumbnail,
                        decodeSize: ArtworkDecodeSize(width: 112, height: 63, scale: displayScale)
                    )
                    .frame(width: 112, height: 63)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 4) {
                        if let episodeLabel {
                            Text(episodeLabel).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        }
                        Text(title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                        Text([status, size(progress)].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        if let fraction, record.phase != .completed {
                            CapsuleProgress(value: fraction, height: 4).padding(.top, 2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityValue(fraction.map { "\(Int(($0 * 100).rounded(.down))) percent" } ?? "")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityHint("Shows this download at the top")
            DownloadTransferAction(record: record, circular: true, play: play)
        }
        .padding(12)
        .background(Color(white: 0.08), in: RoundedRectangle(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(.white.opacity(selected ? 0.55 : 0.22), lineWidth: selected ? 1.5 : 1)
        }
    }

    private func size(_ progress: DownloadProgress) -> String? {
        let bytes = record.phase == .completed ? record.receivedBytes : progress.bytes
        guard bytes > 0 else { return nil }
        let written = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
        guard record.phase != .completed, let total = progress.total else { return written }
        return written + " of " + ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }
}

/// Holds the source lease until copying finishes and the export lease until sharing ends.
@MainActor @Observable
private final class DownloadExportSession {
    var item: DownloadExportItem?
    private(set) var preparing = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var revision = UUID()
    @ObservationIgnored private var lease: (DownloadManager, UUID)?
    @ObservationIgnored private var exportURL: URL?

    func prepare(_ record: DownloadRecord, downloads: DownloadManager) {
        guard task == nil, lease == nil, downloads.acquire(record.id) else { return }
        preparing = true
        let current = revision
        task = Task {
            var transferredLease = false
            defer {
                if !transferredLease { downloads.unprotect([record.id]) }
                if revision == current { preparing = false; task = nil }
            }
            do {
                let url = try await downloads.export(record)
                guard !Task.isCancelled, revision == current else {
                    downloads.finishExport(url)
                    return
                }
                lease = (downloads, record.id)
                transferredLease = true
                exportURL = url
                item = DownloadExportItem(url: url)
            } catch is CancellationError {} catch {
                if revision == current, !Task.isCancelled { downloads.error = error.localizedDescription }
            }
        }
    }

    func finish() {
        revision = UUID()
        task?.cancel(); task = nil
        preparing = false
        if let (downloads, id) = lease {
            if let exportURL { downloads.finishExport(exportURL) }
            downloads.unprotect([id])
        }
        lease = nil; exportURL = nil; item = nil
    }
}

/// Presenting the share sheet must retain the lease. Removing its owner must release it.
private struct DownloadExportLifetime: UIViewRepresentable {
    let session: DownloadExportSession
    func makeCoordinator() -> DownloadExportSession { session }
    func makeUIView(context: Context) -> UIView { UIView() }
    func updateUIView(_ view: UIView, context: Context) {}
    static func dismantleUIView(_ view: UIView, coordinator: DownloadExportSession) {
        coordinator.finish()
    }
}
private struct DownloadExportItem: Identifiable { let id = UUID(); let url: URL }
private struct DownloadExportSheet: UIViewControllerRepresentable {
    let url: URL
    let completion: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in Task { @MainActor in completion() } }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = controller.view; popover.sourceRect = CGRect(x: 1, y: 1, width: 1, height: 1)
        }
        return controller
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// Where the download page loads a picture from. Online it asks the host for its largest copy; offline
/// it uses the copy saved with the download.
private enum DownloadArtwork {
    @MainActor static func url(_ raw: String?, record: DownloadRecord, downloads: DownloadManager)
        -> String?
    {
        guard let raw else { return nil }
        guard downloads.networkAvailable else {
            return downloads.localArtwork(raw, record: record)?.absoluteString ?? raw
        }
        return largest(raw)
    }

    /// TMDB serves each image at several widths under `/t/p/<size>/`, and Metahub under
    /// `/<kind>/<small|medium|large>/`. Other hosts are left as they are.
    static func largest(_ raw: String) -> String {
        guard var components = URLComponents(string: raw), let host = components.host?.lowercased() else {
            return raw
        }
        var parts = components.path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        if host == "image.tmdb.org", parts.count >= 5, parts[1] == "t", parts[2] == "p",
            parts[3].hasPrefix("w")
        {
            parts[3] = "original"
        } else if host == "images.metahub.space", parts.count >= 4, ["small", "medium"].contains(parts[2]) {
            parts[2] = "large"
        } else {
            return raw
        }
        components.path = parts.joined(separator: "/")
        return components.string ?? raw
    }
}
