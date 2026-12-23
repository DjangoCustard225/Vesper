import SwiftUI
import UsenetEngine

/// A provider being typed in.
struct UsenetProviderDraft: Equatable {
    var host = ""
    var port = "563"
    var username = ""
    var password = ""
    var connections = UsenetProvider.defaultConnections

    init(_ provider: UsenetProvider?) {
        guard let provider else { return }
        host = provider.host
        port = String(provider.port)
        username = provider.username
        password = provider.password
        connections = provider.connections
    }

    /// Nil until it could work.
    var provider: UsenetProvider? {
        try? UsenetProvider(
            host: host.trimmingCharacters(in: .whitespacesAndNewlines), port: Int(port) ?? 0,
            username: username.trimmingCharacters(in: .whitespacesAndNewlines), password: password,
            connections: connections
        ).validated()
    }
}

/// A provider's fields together on one page, for the main provider and the backups.
struct UsenetProviderFields: View {
    @Binding var draft: UsenetProviderDraft
    private static let range =
        Double(UsenetProvider.connectionRange.lowerBound)...Double(UsenetProvider.connectionRange.upperBound)

    var body: some View {
        Section {
            field("Server") { TextField("news.example.com", text: $draft.host).keyboardType(.URL) }
            field("Username") { TextField("Required by most", text: $draft.username) }
            field("Password") { SecureField("Required by most", text: $draft.password) }
        } footer: {
            Text("Find these in your provider account or welcome email.")
        }
        .textInputAutocapitalization(.never).autocorrectionDisabled()
        Section {
            field("Port") { TextField("563", text: $draft.port).keyboardType(.numberPad) }
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Connections", value: String(draft.connections)).monospacedDigit()
                Slider(
                    value: Binding(
                        get: { Double(draft.connections) }, set: { draft.connections = Int($0.rounded()) }),
                    in: Self.range, step: 1
                )
                .accessibilityLabel("Connections").accessibilityValue(String(draft.connections))
            }
        } header: {
            Text("Advanced")
        } footer: {
            Text("Most people can leave these alone.")
        }
    }

    private func field(_ title: String, @ViewBuilder input: () -> some View) -> some View {
        LabeledContent(title) { input().multilineTextAlignment(.trailing).accessibilityLabel(title) }
    }
}
