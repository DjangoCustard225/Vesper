import SwiftUI

struct DownloadStorageSection: View {
    var body: some View {
        Section { DownloadStorageSummary().padding(.vertical, 6) }
    }
}

/// How much of the device downloads take up.
struct DownloadStorageSummary: View {
    @Environment(AppStore.self) private var store
    @State private var free: Int64 = 0

    var body: some View {
        let saved = store.downloads.usedBytes, partial = store.downloads.partialBytes
        let total = Double(max(1, saved + partial + free))
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text((saved + partial).formatted(.byteCount(style: .file))).font(.title2.bold())
                    .contentTransition(.numericText())
                Spacer()
                if free > 0 {
                    Text(free.formatted(.byteCount(style: .file)) + " free").font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    Rectangle().fill(.white).frame(width: geometry.size.width * Double(saved) / total)
                    Rectangle().fill(.white.opacity(0.45))
                        .frame(width: geometry.size.width * Double(partial) / total)
                    Rectangle().fill(.white.opacity(0.12))
                }
            }
            .frame(height: 10).clipShape(.capsule).accessibilityHidden(true)
            if partial > 0, saved > 0 {
                Text(partial.formatted(.byteCount(style: .file)) + " still downloading")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .task(id: saved) {
            free = await Task.detached {
                let home = URL(filePath: NSHomeDirectory())
                let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
                return values?.volumeAvailableCapacityForImportantUsage ?? 0
            }.value
        }
    }
}
