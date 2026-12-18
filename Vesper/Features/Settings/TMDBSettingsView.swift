import SwiftUI
import VesperCore

struct TMDBSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var verifier = CredentialVerifier()
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                CredentialRow(
                    title: "API Key", text: $key, prompt: "API key or read access token", commit: commit)
                Link("TMDB Account", destination: URL(string: "https://www.themoviedb.org/settings/api")!)
            } header: {
                Text("Metadata")
            } footer: {
                Text(
                    "TMDB supplies artwork, descriptions, cast, related titles and Discover catalogs. Vesper needs it, so a new key replaces this one only once it's verified."
                )
            }
            .disabled(verifier.verifying)
            CredentialErrorSection(error: verifier.error)
        }
        .appScrollEdges().navigationTitle("TMDB").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SaveVerifyButton(busy: verifier.verifying, disabled: !canSave, action: commit)
            }
        }
        .onAppear {
            // Load once; returning from the key page must not undo an edit.
            guard !loaded else { return }
            loaded = true
            key = store.tmdbCredential ?? ""
        }
        .onChange(of: key) { _, _ in verifier.reset() }
        .onDisappear { verifier.cancel() }
    }

    private var canSave: Bool { !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Saves and verifies; run by the checkmark here and in the key sheet.
    private func commit() {
        guard canSave else { return }
        let input = key
        verifier.run({ try await store.saveTMDBCredential(input) }, done: { dismiss() })
    }
}
