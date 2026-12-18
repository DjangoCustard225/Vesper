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
    @State private var message: String?
    @State private var working = false

    var body: some View {
        Form {
            Section {
                Button("Export Backup", systemImage: "square.and.arrow.up") { choosingParts = true }
                Button("Import Backup", systemImage: "square.and.arrow.down") { importing = true }
            } footer: {
                Text("Move your library, add-ons and API keys to another device.")
            }
            Section {
                Button {
                    working = true
                    Task {
                        defer { working = false }
                        do {
                            try await store.clearCache()
                            Haptics.play(.success)
                            message = "Cache cleared."
                        } catch {
                            Haptics.play(.error)
                            message = error.localizedDescription
                        }
                    }
                } label: {
                    HStack {
                        Label("Clear Cache", systemImage: "trash")
                        Spacer()
                        if store.isClearingCache { ProgressView().controlSize(.small) }
                    }
                }
            }
            Section {
                Button("Export Diagnostics", systemImage: "doc.text") {
                    Task {
                        do {
                            document = ExportDocument(data: try await DiagnosticRecorder.shared.export())
                            filename = AppIdentity.filePrefix + "-diagnostics"
                            exporting = true
                        } catch { message = error.localizedDescription }
                    }
                }
            }
        }.disabled(working || store.isClearingCache).appScrollEdges().navigationTitle("Data")
            .navigationBarTitleDisplayMode(.inline)
            .fileExporter(
                isPresented: $exporting, document: document, contentType: .json, defaultFilename: filename
            ) { result in
                switch result {
                case .success: Haptics.play(.success)
                case .failure(let error):
                    Haptics.play(.error)
                    message = error.localizedDescription
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                guard case .success(let url) = result else {
                    if case .failure(let error) = result { message = error.localizedDescription }
                    return
                }
                working = true
                Task {
                    defer { working = false }
                    do {
                        let contents = try await Task.detached { try VesperBackup.read(url) }.value
                        message = try await VesperBackup.restore(contents, store: store)
                        Haptics.play(.success)
                    } catch {
                        Haptics.play(.error)
                        message = error.localizedDescription
                    }
                }
            }
            .sheet(isPresented: $choosingParts, onDismiss: exportChosenParts) {
                BackupPartsSheet { chosenParts = $0 }
            }
            .alert("Data", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            } message: {
                Text(message ?? "")
            }
    }

    private func exportChosenParts() {
        guard let parts = chosenParts else { return }
        chosenParts = nil
        do {
            document = ExportDocument(data: try VesperBackup.export(parts, store: store))
            filename = AppIdentity.filePrefix + "-backup"
            exporting = true
        } catch { message = error.localizedDescription }
    }
}

/// Chooses what goes into a backup before it's saved.
private struct BackupPartsSheet: View {
    let export: (VesperBackup.Parts) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var library = true
    @State private var addons = true
    @State private var keys = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Library", isOn: $library)
                    Toggle("Add-ons", isOn: $addons)
                    Toggle("API Keys", isOn: $keys)
                } footer: {
                    if keys || addons {
                        Text(
                            "API keys, Usenet passwords and add-on links are saved as plain text. Keep the file private. Trakt and Simkl sign in on each device."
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
                        if addons { parts.insert(.addons) }
                        if keys { parts.insert(.keys) }
                        export(parts)
                        dismiss()
                    }
                    .disabled(!library && !addons && !keys)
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
