import SwiftUI

/// The TMDB key, for a build without one of its own.
struct SetupKeyStep: View {
    let next: @MainActor () -> Void
    @Environment(AppStore.self) private var store
    @State private var key = ""
    @State private var verifier = CredentialVerifier()

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var connected: Bool { store.tmdbCredential != nil }

    var body: some View {
        SetupPage(
            symbol: "film", title: "Connect TMDB",
            message: "TMDB supplies the titles, artwork and details. A key is free.", button: "Continue",
            busy: verifier.verifying, disabled: trimmed.isEmpty && !connected, action: commit
        ) {
            Section {
                WebsiteLink(
                    title: "Get Your API Key", url: URL(string: "https://www.themoviedb.org/settings/api")!,
                    showsSite: true)
                APIKeyEntryRow(
                    title: "TMDB API key", prompt: "Paste or type your key", text: $key, submit: commit
                ) { key = $0 }
                .disabled(verifier.verifying)
            } footer: {
                Text("Copy your key from the website, then come back and tap Paste.")
            }
        }
        .onChange(of: key) { _, _ in verifier.reset() }
        .onDisappear { verifier.cancel() }
    }

    private func commit() {
        guard !trimmed.isEmpty else {
            if connected { next() }
            return
        }
        let input = trimmed
        verifier.run({ [store] in try await store.saveTMDBCredential(input) }, done: next)
    }
}
