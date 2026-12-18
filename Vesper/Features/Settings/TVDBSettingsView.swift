import SwiftUI
import VesperCore

struct TVDBSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var apiKey = ""
    @State private var pin = ""
    @State private var verifier = CredentialVerifier()
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                CredentialRow(title: "API Key", text: $apiKey, commit: commit)
                CredentialRow(title: "Subscriber PIN", text: $pin, prompt: "Optional", commit: commit)
                Link(
                    "TVDB Account", destination: URL(string: "https://thetvdb.com/dashboard/account/apikeys")!
                )
                Link("TVDB Subscriptions", destination: URL(string: "https://thetvdb.com/subscribe")!)
            } header: {
                Text("Metadata")
            } footer: {
                Text("When connected, TVDB is preferred for shows. Some API keys require a subscriber PIN.")
            }
            .disabled(verifier.verifying)
            CredentialErrorSection(error: verifier.error)
            if store.tvdbCredentials != nil {
                Section {
                    Button("Remove Credentials", role: .destructive) {
                        verifier.reset()
                        do {
                            try store.removeTVDBCredentials()
                            dismiss()
                        } catch { verifier.error = error.localizedDescription }
                    }
                    .disabled(verifier.verifying)
                }
            }
        }
        .appScrollEdges().navigationTitle("TVDB").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SaveVerifyButton(busy: verifier.verifying, disabled: !canSave, action: commit)
            }
        }
        .onChange(of: apiKey) { _, _ in verifier.reset() }
        .onChange(of: pin) { _, _ in verifier.reset() }
        .onAppear {
            // Load once; returning from a field page must not undo an edit.
            guard !loaded else { return }
            loaded = true
            apiKey = store.tvdbCredentials?.apiKey ?? ""
            pin = store.tvdbCredentials?.pin ?? ""
        }
        .onDisappear { verifier.cancel() }
    }

    /// The PIN is optional; the API key isn't.
    private var canSave: Bool { !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Saves and verifies; run by the checkmark here and in the field sheets.
    private func commit() {
        guard canSave else { return }
        let key = apiKey, subscriber = pin
        verifier.run(
            { try await store.saveTVDBCredentials(apiKey: key, pin: subscriber) }, done: { dismiss() })
    }
}
