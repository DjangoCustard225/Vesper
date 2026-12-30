import SwiftUI
import UniformTypeIdentifiers
import VesperCore

struct DataSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var document = ExportDocument(data: Data())
    @State private var filename = AppIdentity.filePrefix + "-backup"
    @State private var choosingParts = false
    /// What the backup sheet chose; saved once the sheet has closed.
    @State private var chosenParts: VesperBackup.Parts?
    @State private var exporting = false
    @State private var importing = false
    @State private var working = false
    @State private var cacheSize: Int?

    var body: some View {
        Form {
            Section {
                Button("Export Backup", systemImage: "square.and.arrow.up") { choosingParts = true }
                Button("Import Backup", systemImage: "square.and.arrow.down") { importing = true }
            } header: {
                Text("Backup")
            } footer: {
                Text(
                    "Move your library, watch history, add-ons and keys to another device. Importing keeps what’s already here."
                )
            }
            Section {
                LabeledContent("Cache") {
                    Text(cacheSize?.formatted(.byteCount(style: .file)) ?? "…")
                }
                Button(action: clearCache) {
                    HStack {
                        Label("Clear Cache", systemImage: "trash")
                        Spacer()
                        if store.isClearingCache { ProgressView().controlSize(.small) }
                    }
                }
            } header: {
                Text("Storage")
            } footer: {
                Text(
                    "Your library, history and downloads won’t be deleted."
                )
            }
            Section {
                Button("Export Diagnostics", systemImage: "doc.text", action: exportDiagnostics)
            } header: {
                Text("Help")
            } footer: {
                Text("For reporting a problem. Contains no titles, links or keys.")
            }
        }.disabled(working || store.isClearingCache).appScrollEdges().navigationTitle("Backup & Storage")
            .navigationBarTitleDisplayMode(.inline)
            .task { await measureCache() }
            .fileExporter(
                isPresented: $exporting, document: document, contentType: .json, defaultFilename: filename
            ) { result in
                switch result {
                case .success: Haptics.play(.success)
                case .failure(let error):
                    NoticePill.error(error.localizedDescription)
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url): restore(url)
                case .failure(let error): NoticePill.error(error.localizedDescription)
                }
            }
            .sheet(isPresented: $choosingParts, onDismiss: exportChosenParts) {
                BackupPartsSheet { chosenParts = $0 }
            }
    }

    private func measureCache() async {
        cacheSize = await Task.detached(priority: .utility) {
            CacheSweep.size(of: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0])
        }.value
    }

    /// Runs something that must finish before anything else here is tapped, and says so if it fails.
    private func work(_ operation: @escaping @MainActor () async throws -> Void) {
        working = true
        Task {
            defer { working = false }
            do {
                try await operation()
            } catch {
                NoticePill.error(error.localizedDescription)
            }
        }
    }

    private func clearCache() {
        work {
            try await store.clearCache()
            await measureCache()
            NoticePill.success("Cache cleared")
        }
    }

    private func restore(_ url: URL) {
        work {
            let contents = try await Task.detached { try VesperBackup.read(url) }.value
            NoticePill.success(try await VesperBackup.restore(contents, store: store))
        }
    }

    private func exportDiagnostics() {
        Task {
            await ScrollMeter.shared.report()
            do {
                document = ExportDocument(data: try await DiagnosticRecorder.shared.export())
                filename = AppIdentity.filePrefix + "-diagnostics"
                exporting = true
            } catch { NoticePill.error(error.localizedDescription) }
        }
    }

    private func exportChosenParts() {
        guard let parts = chosenParts else { return }
        chosenParts = nil
        do {
            document = ExportDocument(data: try VesperBackup.export(parts, store: store))
            filename = AppIdentity.filePrefix + "-backup"
            exporting = true
        } catch { NoticePill.error(error.localizedDescription) }
    }
}

/// Chooses what goes into a backup before it's saved.
private struct BackupPartsSheet: View {
    let export: (VesperBackup.Parts) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var library = true
    @State private var history = true
    @State private var addons = true
    @State private var keys = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Library", isOn: $library)
                    Toggle("Watch History", isOn: $history)
                    Toggle("Add-ons", isOn: $addons)
                    Toggle("API Keys", isOn: $keys)
                } footer: {
                    if keys || addons {
                        Text(
                            "Keep this file private. Keys, passwords and add-on links in it aren’t encrypted. Trakt and SIMKL aren’t included."
                        )
                    }
                }
            }
            .navigationTitle("Export Backup").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Export", systemImage: "checkmark") {
                        var parts: VesperBackup.Parts = []
                        if library { parts.insert(.library) }
                        if history { parts.insert(.history) }
                        if addons { parts.insert(.addons) }
                        if keys { parts.insert(.keys) }
                        export(parts)
                        dismiss()
                    }
                    .disabled(!library && !history && !addons && !keys)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

private struct ExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw LibraryError.invalidBackup }
        self.data = data
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
