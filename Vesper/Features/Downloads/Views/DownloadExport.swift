import SwiftUI
import UIKit
import VesperCore

/// Holds the source lease until copying finishes and the export lease until sharing ends.
@MainActor @Observable
final class DownloadExportSession {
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
                if revision == current {
                    preparing = false
                    task = nil
                }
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
        task?.cancel()
        task = nil
        preparing = false
        if let (downloads, id) = lease {
            if let exportURL { downloads.finishExport(exportURL) }
            downloads.unprotect([id])
        }
        lease = nil
        exportURL = nil
        item = nil
    }
}

struct DownloadExportItem: Identifiable {
    let id = UUID()
    let url: URL
}

struct DownloadExportSheet: UIViewControllerRepresentable {
    let url: URL
    let completion: () -> Void
    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, _, _, _ in Task { @MainActor in completion() } }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = controller.view
            popover.sourceRect = CGRect(x: 1, y: 1, width: 1, height: 1)
        }
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
