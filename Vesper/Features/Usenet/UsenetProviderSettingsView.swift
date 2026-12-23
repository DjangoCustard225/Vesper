import SwiftUI
import UsenetEngine

/// The main Usenet provider. Saving signs in first, so a mistake shows here and not at playback.
struct UsenetProviderSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var draft = UsenetProviderDraft(UsenetService.shared.provider)
    @State private var verifier = CredentialVerifier()
    @State private var removing = false

    var body: some View {
        Form {
            UsenetProviderFields(draft: $draft)
            if verifier.failed {
                Section { Button("Save Without Checking") { save(checking: false) } }
            }
            if UsenetService.shared.provider != nil {
                Section { Button("Remove Provider", role: .destructive) { removing = true } }
            }
        }
        .disabled(verifier.verifying)
        .appScrollEdges().navigationTitle("Provider").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            if draft != UsenetProviderDraft(UsenetService.shared.provider) {
                SetupButton(title: "Connect", busy: verifier.verifying) { save(checking: true) }
                    .disabled(verifier.verifying || draft.provider == nil)
            }
        }
        .onChange(of: draft) { _, _ in verifier.reset() }
        .onAppear {
            if let error = UsenetService.shared.storageError { NoticePill.error(error) }
        }
        .onDisappear { verifier.cancel() }
        .confirmationDialog("Remove this provider?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove Provider", role: .destructive) {
                verifier.run({ try UsenetService.shared.removeProvider() }, done: { dismiss() })
            }
        }
    }

    private func save(checking: Bool) {
        guard let provider = draft.provider else { return }
        verifier.run(
            {
                if checking { try await UsenetService.shared.test(provider) }
                try Task.checkCancellation()
                try UsenetService.shared.save(provider)
            }, done: { dismiss() })
    }
}
