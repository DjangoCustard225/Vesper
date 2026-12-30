import SwiftUI
import UniformTypeIdentifiers

/// Restoring a backup exported from another device: library, watch history, add-ons and keys.
struct SetupRestoreStep: View {
    let next: () -> Void
    @Environment(AppStore.self) private var store
    @State private var choosing = false
    @State private var restoring = false
    @State private var result: String?

    var body: some View {
        SetupPage(
            symbol: "arrow.down.doc", title: "Restore a backup",
            message: "Bring your library, watch history, add-ons and keys from another device.",
            button: result == nil ? "Choose Backup" : "Continue", busy: restoring,
            action: { if result == nil { choosing = true } else { next() } }
        ) {
            if let result {
                Section { Label(result, systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            } else {
                Section("On the other device") {
                    Label("Open Settings, then Backup & Storage", systemImage: "1.circle")
                    Label("Tap Export Backup", systemImage: "2.circle")
                    Label("Send it here with AirDrop or save it to iCloud Drive", systemImage: "3.circle")
                }
                Section { Button("Set Up Without a Backup", action: next).disabled(restoring) }
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { picked in
            guard case .success(let url) = picked else { return }
            restoring = true
            Task {
                defer { restoring = false }
                do {
                    let contents = try await Task.detached { try VesperBackup.read(url) }.value
                    result = try await VesperBackup.restore(contents, store: store)
                    Haptics.play(.success)
                } catch {
                    NoticePill.error(error.localizedDescription, title: "Couldn’t Restore")
                }
            }
        }
    }
}
