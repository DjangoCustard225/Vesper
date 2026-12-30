import SwiftUI
import VesperCore

/// Adding an add-on: paste, type or arrive with its link, see what it is, and install it.
struct InstallAddonView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var link: String
    @State private var found: InstalledAddon?
    @State private var checking = false
    @State private var error: String?
    /// Moves on to look at the same link again.
    @State private var attempt = 0
    /// Whether the one found takes the place of the copy already here.
    @State private var replaces = false

    init(initialURL: String) { _link = State(initialValue: initialURL) }

    private var trimmed: String { link.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isInstalled: Bool {
        found.map { addon in store.addons.contains { $0.id == addon.id } } ?? false
    }
    private var earlierCopy: InstalledAddon? {
        guard let found, !isInstalled else { return nil }
        return store.earlierCopy(of: found)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Copied its link?") { TextPasteButton { link = $0 } }
                    TextField("Or type it here", text: $link, axis: .vertical)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .privacySensitive()
                } header: {
                    Text("Add-on Link")
                } footer: {
                    if found == nil, error == nil {
                        Text(
                            "Copy the install link from the add-on’s website."
                        )
                    }
                }
                if checking {
                    Section { ProgressView("Looking it up…").frame(maxWidth: .infinity) }
                }
                if let error { problem(error) }
                if let found { summary(found) }
                if let earlierCopy { replacement(of: earlierCopy) }
            }
            .appScrollEdges().navigationTitle("Add an Add-on").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                if let found {
                    SetupButton(
                        title: isInstalled || (replaces && earlierCopy != nil) ? "Update" : "Install"
                    ) { install(found) }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: found)
            .task(id: "\(attempt)|\(trimmed)") { await lookUp() }
            // The link from an add-on's website can arrive with this page already open.
            .onChange(of: store.incomingAddon) { _, incoming in
                if let incoming, !incoming.isEmpty { link = incoming }
            }
        }
    }

    private func problem(_ message: String) -> some View {
        Section {
            Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.red)
            if let manifest = try? AddonURL.manifest(trimmed), let page = AddonURL.configure(manifest) {
                WebsiteLink(title: "Set It Up on Its Website", url: page)
            }
            Button("Try Again", systemImage: "arrow.clockwise") { attempt += 1 }
        }
    }

    private func summary(_ addon: InstalledAddon) -> some View {
        Section {
            HStack(alignment: .top, spacing: 14) {
                AddonLogo(addon: addon, size: 56)
                VStack(alignment: .leading, spacing: 4) {
                    Text(addon.manifest.name).font(.headline)
                    Text(addon.manifest.provides).font(.subheadline).foregroundStyle(.secondary)
                    if let description = addon.manifest.description {
                        Text(description).font(.footnote).foregroundStyle(.secondary).lineLimit(4)
                    }
                }
            }
            .padding(.vertical, 4)
            LabeledContent("Website", value: addon.manifestURL.host ?? "")
        } footer: {
            if AddonURL.isUnencryptedRemote(addon.manifestURL) {
                Label(
                    "This link isn’t encrypted, so others on the network can read it, including any account key in it. Use its HTTPS link if it has one.",
                    systemImage: "exclamationmark.triangle.fill"
                )
                .foregroundStyle(.orange)
            }
        }
    }

    private func replacement(of earlier: InstalledAddon) -> some View {
        Section {
            Toggle("Replace \(earlier.manifest.name)", isOn: $replaces)
                // The app's white accent would hide the switch's own knob.
                .toggleStyle(SwitchToggleStyle(tint: Color(white: 0.42)))
        } footer: {
            Text("You already have this add-on with other options. Turn this off to keep both.")
        }
    }

    private func lookUp() async {
        found = nil
        error = nil
        checking = false
        guard !trimmed.isEmpty else { return }
        // A short pause, so a link being typed isn't looked up letter by letter.
        try? await Task.sleep(for: .milliseconds(600))
        guard !Task.isCancelled else { return }
        checking = true
        do {
            let addon = try await store.client.install(trimmed)
            guard !Task.isCancelled else { return }
            // Copies on two servers are more likely both wanted.
            let earlier = store.earlierCopy(of: addon)
            replaces =
                earlier.map {
                    $0.id == store.changingAddon || $0.manifestURL.host == addon.manifestURL.host
                } ?? false
            found = addon
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
        checking = false
    }

    private func install(_ addon: InstalledAddon) {
        do {
            // Exactly what was shown, not whatever the link gives now.
            try store.installReviewed(addon, replacing: replaces ? earlierCopy : nil)
            Haptics.play(.success)
            dismiss()
        } catch {
            NoticePill.error(error.localizedDescription, title: "Couldn’t Install")
        }
    }
}
