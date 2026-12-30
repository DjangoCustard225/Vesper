import SwiftUI

/// Something a service asks for, such as its API key.
struct APIKeyField {
    var title = "API Key"
    var prompt = "Paste or type your key"
    var optional = false
    /// Where to get it.
    let website: URL
}

/// A settings page for one service's key. Without a key: where to get one and a field that connects as
/// soon as a key is pasted. With one: the key's last characters, and ways to change or remove it. A new
/// key replaces the saved one only once the service has accepted it.
struct APIKeySettingsView<Extra: View>: View {
    let title: String
    let about: String
    let symbol: String
    /// What the page says in place of "Connected" or "Not connected".
    var status: String? = nil
    let isConnected: Bool
    let fields: [APIKeyField]
    /// The saved values, one for each field, or empty if nothing is saved.
    let saved: @MainActor () throws -> [String]
    let save: @MainActor ([String]) async throws -> Void
    var remove: (@MainActor @Sendable () async throws -> Void)? = nil
    /// Sections shown under the key, such as a service's own options.
    @ViewBuilder var extra: Extra
    @State private var current: [String] = []
    @State private var typed: [String] = []
    /// What was last sent to the service, so that filling in the field isn't taken for a later edit.
    @State private var submitted: [String] = []
    @State private var changing = false
    @State private var removing = false
    @State private var verifier = CredentialVerifier()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var entering: Bool { current.isEmpty || changing }

    var body: some View {
        Form {
            SettingsIntro(
                title: title, text: about, symbol: symbol,
                status: status ?? (isConnected ? "Connected" : "Not connected"), isConnected: isConnected)
            if entering { entry } else { summary }
            extra
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: entering)
        .appScrollEdges().navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom) {
            if entering, canConnect {
                SetupButton(title: "Connect", busy: verifier.verifying, action: connect)
                    .disabled(verifier.verifying)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: canConnect)
        // Coming back from another page must not clear a key being typed.
        .onAppear { if typed.allSatisfy(\.isEmpty) { load() } }
        .onChange(of: typed) { _, new in if new != submitted { verifier.reset() } }
        .onDisappear { verifier.cancel() }
        .confirmationDialog("Remove your \(title) key?", isPresented: $removing, titleVisibility: .visible) {
            if let remove {
                Button("Remove Key", role: .destructive) {
                    verifier.cancel()
                    verifier.run({ try await remove() }, done: load)
                }
            }
        }
    }

    @ViewBuilder private var entry: some View {
        ForEach(fields.indices, id: \.self) { index in
            let field = fields[index]
            Section {
                WebsiteLink(title: "Get Your \(field.title)", url: field.website, showsSite: true)
                APIKeyEntryRow(
                    title: field.title, prompt: field.prompt, text: value(index), submit: connect
                ) { pasted in
                    value(index).wrappedValue = pasted
                    // With nothing else to fill in, a pasted key is ready to go.
                    if fields.count == 1 { connect() }
                }
                .disabled(verifier.verifying)
            } header: {
                Text(field.optional ? field.title + " (Optional)" : field.title)
            } footer: {
                if !field.optional { Text("Copy your key from the website, then come back and tap Paste.") }
            }
        }
        if changing {
            Section {
                Button("Keep Current Key") {
                    verifier.reset()
                    load()
                }
            }
        }
    }

    private var summary: some View {
        Section {
            ForEach(fields.indices, id: \.self) { index in
                if current.indices.contains(index), !current[index].isEmpty {
                    LabeledContent(fields[index].title, value: "•••• " + current[index].suffix(4))
                        .accessibilityValue("Ends in " + current[index].suffix(4))
                }
            }
            Button("Change Key") {
                // Anything optional stays as it was unless it is edited too.
                typed = zip(fields, current).map { $0.optional ? $1 : "" }
                changing = true
            }
            if remove != nil {
                Button("Remove Key", role: .destructive) { removing = true }
            }
        }
        .disabled(verifier.verifying)
    }

    private func value(_ index: Int) -> Binding<String> {
        Binding(
            get: { typed.indices.contains(index) ? typed[index] : "" },
            set: { if typed.indices.contains(index) { typed[index] = $0 } })
    }

    private var trimmed: [String] { typed.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }

    private var canConnect: Bool {
        typed.count == fields.count && zip(fields, trimmed).allSatisfy { $0.optional || !$1.isEmpty }
    }

    /// Shows what is saved now, with the fields empty.
    private func load() {
        typed = fields.map { _ in "" }
        changing = false
        do { current = try saved() } catch { NoticePill.error(error.localizedDescription) }
    }

    private func connect() {
        guard canConnect else { return }
        submitted = typed
        let values = trimmed
        verifier.run({ try await save(values) }, done: load)
    }
}

extension APIKeySettingsView where Extra == EmptyView {
    init(
        title: String, about: String, symbol: String, status: String? = nil, isConnected: Bool,
        fields: [APIKeyField], saved: @escaping @MainActor () throws -> [String],
        save: @escaping @MainActor ([String]) async throws -> Void,
        remove: (@MainActor @Sendable () async throws -> Void)? = nil
    ) {
        self.init(
            title: title, about: about, symbol: symbol, status: status, isConnected: isConnected,
            fields: fields, saved: saved, save: save, remove: remove, extra: { EmptyView() })
    }
}

/// A key's field, with a paste button until there is something in it.
struct APIKeyEntryRow: View {
    let title: String
    let prompt: String
    @Binding var text: String
    let submit: () -> Void
    let paste: @MainActor (String) -> Void

    var body: some View {
        HStack(spacing: 12) {
            CredentialTextField(prompt: prompt, text: $text, accessibilityLabel: title, onReturn: submit)
                .frame(maxWidth: .infinity, minHeight: 34).privacySensitive()
            if text.isEmpty { TextPasteButton(paste: paste) }
        }
    }
}
