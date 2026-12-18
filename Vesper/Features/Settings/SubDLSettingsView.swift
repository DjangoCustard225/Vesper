import SwiftUI
import VesperCore

struct SubDLSettingsView: View {
    @AppStorage("subdlLanguage") private var language =
        Locale.current.language.languageCode?.identifier ?? "en"
    @Environment(\.dismiss) private var dismiss
    @Environment(AppStore.self) private var store
    @State private var key = ""
    @State private var verifier = CredentialVerifier()
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                CredentialRow(title: "API Key", text: $key, commit: commit).disabled(!loaded)
                Link("SubDL Account", destination: URL(string: "https://subdl.com/panel/api")!)
            } header: {
                Text("Subtitles")
            } footer: {
                Text("SubDL supplies subtitles you can search for from the player.")
            }
            .disabled(verifier.verifying)
            Section {
                SubDLLanguagePicker("Subtitle language", selection: $language)
            }
            CredentialErrorSection(error: verifier.error)
            if store.subdlConfigured {
                Section {
                    Button("Remove API Key", role: .destructive) {
                        verifier.cancel()
                        do {
                            try store.removeSubDLKey()
                            dismiss()
                        } catch { verifier.error = error.localizedDescription }
                    }
                    .disabled(verifier.verifying)
                }
            }
        }
        .appScrollEdges().navigationTitle("SubDL").navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                SaveVerifyButton(busy: verifier.verifying, disabled: !canSave, action: commit)
            }
        }
        .task {
            // Load once; returning from the key sheet must not undo an edit.
            guard !loaded else { return }
            do {
                key = try SecureStorage.load(.subdlAPIKey) ?? ""
                loaded = true
            } catch {
                verifier.error = error.localizedDescription
            }
        }
        .onChange(of: key) { _, _ in verifier.reset() }
        .onDisappear { verifier.cancel() }
    }

    private var canSave: Bool { loaded && !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Saves and verifies; run by the checkmark here and in the key sheet.
    private func commit() {
        guard canSave else { return }
        let input = key
        verifier.run({ try await store.saveSubDLKey(input) }, done: { dismiss() })
    }
}
