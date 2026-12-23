import SwiftUI
import UsenetEngine

/// The three things a Usenet provider gives its customers, on one page, checked before they are saved.
/// The port and connection count keep their usual values; Settings has both.
struct SetupUsenetSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var host = UsenetService.shared.provider?.host ?? ""
    @State private var username = UsenetService.shared.provider?.username ?? ""
    @State private var password = UsenetService.shared.provider?.password ?? ""
    @State private var indexerKey = NZBFinderService.shared.apiKey ?? ""
    @State private var verifier = CredentialVerifier()

    private var provider: UsenetProvider {
        var provider =
            UsenetService.shared.provider ?? UsenetProvider(host: "", username: "", password: "")
        provider.host = host.trimmingCharacters(in: .whitespacesAndNewlines)
        provider.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        provider.password = password
        return provider
    }
    private var trimmedKey: String { indexerKey.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Server, such as news.example.com", text: $host)
                        .keyboardType(.URL).textContentType(.URL)
                    TextField("Username", text: $username).textContentType(.username)
                    SecureField("Password", text: $password).textContentType(.password)
                } header: {
                    Text("Provider")
                } footer: {
                    Text("Find these in your provider account or welcome email.")
                }
                Section {
                    WebsiteLink(
                        title: "Get Your API Key", url: URL(string: "https://nzbfinder.ws")!, showsSite: true)
                    APIKeyEntryRow(
                        title: "NZBFinder API key", prompt: "Paste or type your key", text: $indexerKey,
                        submit: {}
                    ) { indexerKey = $0 }
                } header: {
                    Text("NZBFinder (Optional)")
                } footer: {
                    Text("Finds Usenet videos without an add-on.")
                }
            }
            .disabled(verifier.verifying)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .appScrollEdges().navigationTitle("Usenet").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                SetupButton(title: "Connect", busy: verifier.verifying, action: connect)
                    .disabled(verifier.verifying || (try? provider.validated()) == nil)
            }
            .onChange(of: [host, username, password, indexerKey]) { _, _ in verifier.reset() }
            .onDisappear { verifier.cancel() }
        }
    }

    private func connect() {
        let provider = provider, key = trimmedKey
        verifier.run(
            {
                try await UsenetService.shared.test(provider)
                try Task.checkCancellation()
                try UsenetService.shared.save(provider)
                if !key.isEmpty, key != NZBFinderService.shared.apiKey {
                    try await NZBFinderService.shared.save(key)
                }
            }, done: { dismiss() })
    }
}
