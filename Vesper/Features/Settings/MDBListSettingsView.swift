import SwiftUI
import VesperCore

struct MDBListSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var verifier = CredentialVerifier()
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                CredentialRow(title: "API Key", text: $key, commit: commit)
                Link("MDBList Account", destination: URL(string: "https://mdblist.com/preferences/")!)
            } header: {
                Text("Ratings")
            } footer: {
                Text(
                    "MDBList supplies the IMDb, Rotten Tomatoes and Letterboxd scores shown under a title's description."
                )
            }
            .disabled(verifier.verifying)
            CredentialErrorSection(error: verifier.error)
            if store.mdblistKey != nil {
                Section {
                    Button("Remove API Key", role: .destructive) {
                        verifier.cancel()
                        do {
                            try store.removeMDBListKey()
                            dismiss()
                        } catch { verifier.error = error.localizedDescription }
                    }
                    .disabled(verifier.verifying)
                }
            }
        }
        .appScrollEdges().navigationTitle("MDBList").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SaveVerifyButton(busy: verifier.verifying, disabled: !canSave, action: commit)
            }
        }
        .onAppear {
            // Load once; returning from the key page must not undo an edit.
            guard !loaded else { return }
            loaded = true
            key = store.mdblistKey ?? ""
        }
        .onChange(of: key) { _, _ in verifier.reset() }
        .onDisappear { verifier.cancel() }
    }

    private var canSave: Bool { !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Saves and verifies; run by the checkmark here and in the key sheet.
    private func commit() {
        guard canSave else { return }
        let input = key
        verifier.run({ try await store.saveMDBListKey(input) }, done: { dismiss() })
    }
}
