import SwiftUI
import VesperCore

/// Rows that belong together.
struct DownloadGroup<Item: Identifiable>: Identifiable {
    /// Such as "Season 1".
    var title: String? = nil
    let items: [Item]
    var id: String { title ?? "" }
}

/// Rows of downloads straight on the page's black: one under another on a phone, and side by side on a wide
/// window, where they would otherwise cross the whole screen.
struct DownloadList<Item: Identifiable, Row: View>: View {
    @Environment(AppStore.self) private var store
    @Environment(\.horizontalSizeClass) private var sizeClass
    let groups: [DownloadGroup<Item>]
    @ViewBuilder let row: (Item) -> Row

    private let columns = [GridItem(.adaptive(minimum: 340), spacing: 40, alignment: .top)]

    var body: some View {
        if sizeClass == .regular { grid } else { list }
    }

    private var list: some View {
        List {
            ForEach(groups) { group in
                heading(group).padding(.top, 4)
                ForEach(group.items) { row($0) }
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden)
            .listRowInsets(
                EdgeInsets(top: 8, leading: Design.pageMargin, bottom: 8, trailing: Design.pageMargin))
            note.listRowBackground(Color.clear).listRowSeparator(.hidden)
        }
        .listStyle(.plain).environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden).appBackground()
    }

    private var grid: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ForEach(groups) { group in
                    heading(group)
                    LazyVGrid(columns: columns, spacing: 16) { ForEach(group.items) { row($0) } }
                }
                note
            }
            .padding(Design.pageMargin).frame(maxWidth: .infinity, alignment: .leading)
        }
        .appBackground()
    }

    @ViewBuilder private func heading(_ group: DownloadGroup<Item>) -> some View {
        if let title = group.title {
            Text(title).font(.headline).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
        }
    }

    @ViewBuilder private var note: some View {
        if store.downloads.needsVesperOpen {
            Text("Keep Vesper open to finish downloading.").font(.footnote).foregroundStyle(.secondary)
        }
    }
}
