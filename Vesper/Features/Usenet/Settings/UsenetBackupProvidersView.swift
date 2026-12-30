import SwiftUI
import UsenetEngine

struct UsenetBackupProvidersView: View {
    private var service: UsenetService { .shared }
    @State private var selection: Selection?
    private struct Selection: Identifiable {
        let id = UUID()
        let index: Int?
    }

    var body: some View {
        List {
            Section {
                ForEach(Array(service.backupProviders.enumerated()), id: \.offset) { index, provider in
                    Button {
                        selection = Selection(index: index)
                    } label: {
                        LabeledContent(
                            provider.host,
                            value: provider.connections == 1
                                ? "1 connection" : "\(provider.connections) connections")
                    }
                    // Its own button, as the app's white tint would hide the icon of the standard one.
                    .swipeActions {
                        Button("Remove", systemImage: "trash", role: .destructive) { remove([index]) }
                            .tint(.red)
                    }
                }
                .onDelete(perform: remove)
                .onMove { indices, offset in
                    var values = service.backupProviders
                    values.move(fromOffsets: indices, toOffset: offset)
                    do { try service.saveBackupProviders(values) } catch {
                        NoticePill.error(error.localizedDescription)
                    }
                }
                Button("Add Provider", systemImage: "plus") { selection = Selection(index: nil) }
            } footer: {
                Text(
                    "Tried in this order when your main provider is missing something."
                )
            }
        }
        .appScrollEdges().navigationTitle("Backup Providers").navigationBarTitleDisplayMode(.inline)
        .toolbar { if !service.backupProviders.isEmpty { EditButton() } }
        .sheet(item: $selection) { selection in
            NavigationStack {
                UsenetBackupProviderEditor(index: selection.index)
            }.presentationDetents([.large])
        }
    }

    private func remove(_ indices: IndexSet) {
        var values = service.backupProviders
        guard indices.allSatisfy(values.indices.contains) else { return }
        values.remove(atOffsets: indices)
        do { try service.saveBackupProviders(values) } catch {
            NoticePill.error(error.localizedDescription)
        }
    }
}

/// Saving signs in first, as for the main provider.
private struct UsenetBackupProviderEditor: View {
    @Environment(\.dismiss) private var dismiss
    let index: Int?
    @State private var draft: UsenetProviderDraft
    @State private var verifier = CredentialVerifier()

    init(index: Int?) {
        self.index = index
        let saved = UsenetService.shared.backupProviders
        _draft = State(
            initialValue: UsenetProviderDraft(index.flatMap { saved.indices.contains($0) ? saved[$0] : nil }))
    }

    var body: some View {
        Form {
            UsenetProviderFields(draft: $draft)
            if verifier.failed {
                Section { Button("Save Without Checking") { save(checking: false) } }
            }
        }
        .disabled(verifier.verifying)
        .navigationTitle("Backup Provider").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                if verifier.verifying {
                    ProgressView().accessibilityLabel("Checking")
                } else {
                    Button("Save") { save(checking: true) }.disabled(draft.provider == nil)
                }
            }
        }
        .onChange(of: draft) { _, _ in verifier.reset() }
        .onDisappear { verifier.cancel() }
    }

    private func save(checking: Bool) {
        guard let provider = draft.provider else { return }
        verifier.run(
            {
                if checking { try await UsenetService.shared.test(provider) }
                try Task.checkCancellation()
                var providers = UsenetService.shared.backupProviders
                if let index, providers.indices.contains(index) {
                    providers[index] = provider
                } else {
                    providers.append(provider)
                }
                try UsenetService.shared.saveBackupProviders(providers)
            }, done: { dismiss() })
    }
}
