import SwiftUI
import VesperCore

/// Downloads about to be removed, and how to ask about it.
struct DownloadRemoval {
    let ids: Set<UUID>
    let question: String
    let button: String

    static func one(_ record: DownloadRecord) -> DownloadRemoval {
        record.phase == .completed
            ? DownloadRemoval(ids: [record.id], question: "Remove this download?", button: "Remove Download")
            : cancelling(record)
    }

    static func cancelling(_ record: DownloadRecord) -> DownloadRemoval {
        DownloadRemoval(ids: [record.id], question: "Cancel this download?", button: "Cancel Download")
    }

    static func chosen(_ records: [DownloadRecord]) -> DownloadRemoval {
        guard records.count != 1 else { return one(records[0]) }
        return DownloadRemoval(
            ids: Set(records.map(\.id)), question: "Remove \(records.count) downloads?",
            button: "Remove Downloads")
    }

    static func removing(_ title: DownloadedTitle) -> DownloadRemoval {
        let several = title.records.count > 1
        return DownloadRemoval(
            ids: Set(title.records.map(\.id)),
            question: several
                ? "Remove \(title.records.count) downloads of \(title.media.name)?"
                : "Remove the download of \(title.media.name)?",
            button: several ? "Remove All" : "Remove Download")
    }
}

extension View {
    /// Asks before removing downloads. An iPad points the question at the view it is attached to, so a
    /// card there asks only about its own.
    func confirmsRemoval(_ removal: Binding<DownloadRemoval?>, of ids: Set<UUID>? = nil) -> some View {
        modifier(DownloadRemovalDialog(removal: removal, ids: ids))
    }
}

private struct DownloadRemovalDialog: ViewModifier {
    @Environment(AppStore.self) private var store
    @Binding var removal: DownloadRemoval?
    let ids: Set<UUID>?

    private var asked: DownloadRemoval? { ids == nil || removal?.ids == ids ? removal : nil }

    func body(content: Content) -> some View {
        content.confirmationDialog(
            asked?.question ?? "",
            isPresented: Binding(get: { asked != nil }, set: { if !$0 { removal = nil } }),
            titleVisibility: .visible
        ) {
            if let asked {
                Button(asked.button, role: .destructive) {
                    Haptics.play(.light)
                    store.downloads.requestRemove(asked.ids)
                }
            }
        }
    }
}
