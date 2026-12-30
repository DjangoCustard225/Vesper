import SwiftUI
import VesperCore

struct AddonDetailView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let id: InstalledAddon.ID
    @State private var removing: InstalledAddon?

    private var addon: InstalledAddon? { store.addons.first { $0.id == id } }

    var body: some View {
        Form {
            if let addon {
                Section {
                    VStack(spacing: 10) {
                        AddonLogo(addon: addon, size: 72)
                        Text(addon.manifest.name).font(.title2.bold()).multilineTextAlignment(.center)
                        if let description = addon.manifest.description {
                            Text(description).font(.subheadline).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section {
                    Toggle(
                        "Use This Add-on",
                        isOn: Binding(get: { addon.isEnabled }, set: { store.setEnabled(addon, $0) }))
                    if addon.manifest.behaviorHints?.configurable == true,
                        let url = AddonURL.configure(addon.manifestURL)
                    {
                        WebsiteLink(title: "Change Its Options", url: url)
                            .environment(
                                \.openURL,
                                OpenURLAction { _ in
                                    store.changingAddon = id
                                    return .systemAction
                                })
                    }
                }
                Section {
                    LabeledContent("Provides", value: addon.manifest.provides)
                    LabeledContent("Website", value: addon.manifestURL.host ?? "")
                    LabeledContent("Version", value: addon.manifest.version)
                }
                Section { Button("Remove Add-on", role: .destructive) { removing = addon } }
            }
        }
        .appScrollEdges().navigationBarTitleDisplayMode(.inline)
        .addonRemoval($removing)
        // Removed, or replaced by itself with other options.
        .onChange(of: addon == nil) { _, isGone in if isGone { dismiss() } }
    }
}
