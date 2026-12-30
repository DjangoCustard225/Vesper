import SwiftUI
import VesperCore

/// Everything that supplies video, in one place: add-ons and Usenet.
struct SourcesSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var removing: InstalledAddon?

    var body: some View {
        List {
            Section {
                ForEach(store.addons) { addon in
                    NavigationLink {
                        AddonDetailView(id: addon.id)
                    } label: {
                        AddonRow(addon: addon)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("Remove", systemImage: "trash", role: .destructive) { removing = addon }
                            .tint(.red)
                        Button(
                            addon.isEnabled ? "Turn Off" : "Turn On",
                            systemImage: addon.isEnabled ? "pause.fill" : "play.fill"
                        ) { store.setEnabled(addon, !addon.isEnabled) }
                        .tint(.gray)
                    }
                }
                Button("Add an Add-on", systemImage: "plus") {
                    store.incomingAddon = nil
                    store.showInstall = true
                }
            } header: {
                Text("Add-ons")
            } footer: {
                Text(
                    "Works with Stremio add-ons, including debrid."
                )
            }
            Section {
                NavigationLink {
                    UsenetSettingsView()
                } label: {
                    SettingsRow(
                        title: "Usenet", symbol: "network",
                        value: UsenetService.shared.provider == nil ? "Off" : "On")
                }
            } footer: {
                Text("Needs a Usenet subscription.")
            }
        }
        .appScrollEdges().navigationTitle("Sources").navigationBarTitleDisplayMode(.inline)
        .addonRemoval($removing)
    }
}

private struct AddonRow: View {
    let addon: InstalledAddon

    var body: some View {
        HStack(spacing: 14) {
            AddonLogo(addon: addon, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(addon.manifest.name)
                Text(addon.isEnabled ? addon.manifest.provides : "Off").font(.subheadline)
                    .foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .opacity(addon.isEnabled ? 1 : 0.5).padding(.vertical, 2).accessibilityElement(children: .combine)
    }
}

struct AddonLogo: View {
    let addon: InstalledAddon
    let size: CGFloat
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Group {
            if let logo = addon.manifest.logo {
                Artwork(
                    url: logo, decodeSize: ArtworkDecodeSize(width: size, height: size, scale: displayScale)
                )
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: size * 0.24, style: .continuous))
            } else {
                SettingsIcon(symbol: "puzzlepiece.extension.fill", size: size)
            }
        }
        .accessibilityHidden(true)
    }
}

extension AddonManifest {
    /// What an add-on is good for, in plain words: "Video, Subtitles".
    var provides: String {
        let names = ["stream": "Video", "subtitles": "Subtitles", "catalog": "Catalogs", "meta": "Details"]
        let found = ["stream", "subtitles", "catalog", "meta"].filter { kind in
            resources.contains { $0.name == kind }
        }
        return found.isEmpty ? "Add-on" : found.compactMap { names[$0] }.joined(separator: ", ")
    }
}

extension View {
    /// Asks before removing an add-on.
    func addonRemoval(_ addon: Binding<InstalledAddon?>) -> some View {
        modifier(AddonRemoval(addon: addon))
    }
}

private struct AddonRemoval: ViewModifier {
    @Environment(AppStore.self) private var store
    @Binding var addon: InstalledAddon?

    func body(content: Content) -> some View {
        content.confirmationDialog(
            "Remove \(addon?.manifest.name ?? "add-on")?",
            isPresented: Binding(get: { addon != nil }, set: { if !$0 { addon = nil } }),
            titleVisibility: .visible
        ) {
            Button("Remove Add-on", role: .destructive) {
                guard let addon else { return }
                Haptics.play(.light)
                store.remove(addon)
                self.addon = nil
            }
        }
    }
}
