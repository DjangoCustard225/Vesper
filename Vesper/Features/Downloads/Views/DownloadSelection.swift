import SwiftUI
import VesperCore

/// The downloads chosen to be removed together, after tapping Edit.
struct DownloadSelection {
    var isOn = false
    private(set) var ids: Set<UUID> = []

    func contains(_ row: Set<UUID>) -> Bool { !row.isEmpty && row.isSubset(of: ids) }

    mutating func toggle(_ row: Set<UUID>) {
        if contains(row) { ids.subtract(row) } else { ids.formUnion(row) }
    }

    /// Lets go of downloads that are no longer there, and ends once what was chosen has been removed.
    mutating func keep(_ present: Set<UUID>) {
        guard isOn else { return }
        let hadSome = !ids.isEmpty
        ids.formIntersection(present)
        if present.isEmpty || (hadSome && ids.isEmpty) { self = DownloadSelection() }
    }
}

extension View {
    /// The Edit button of a list of downloads, and what takes the bar's place once it is tapped.
    func editsDownloads(
        _ selection: Binding<DownloadSelection>, records: [DownloadRecord],
        removing: Binding<DownloadRemoval?>
    ) -> some View {
        modifier(DownloadEditing(selection: selection, records: records, removing: removing))
    }
}

private struct DownloadEditing: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: DownloadSelection
    let records: [DownloadRecord]
    @Binding var removing: DownloadRemoval?

    private var all: Set<UUID> { Set(records.map(\.id)) }

    func body(content: Content) -> some View {
        content
            .navigationBarBackButtonHidden(selection.isOn)
            .toolbar {
                if selection.isOn {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(selection.contains(all) ? "Deselect All" : "Select All") {
                            selection.toggle(all)
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Remove", systemImage: "trash") {
                            removing = .chosen(records.filter { selection.ids.contains($0.id) })
                        }
                        .disabled(selection.ids.isEmpty)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Done", systemImage: "checkmark") { edit(false) }
                    }
                } else if !records.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) { Button("Edit") { edit(true) } }
                }
            }
            .onChange(of: all) { _, all in selection.keep(all) }
    }

    private func edit(_ isOn: Bool) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) {
            selection = DownloadSelection()
            selection.isOn = isOn
        }
    }
}
