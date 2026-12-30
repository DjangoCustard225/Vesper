import SwiftUI
import VesperCore

/// Where to watch from. The one step that decides whether anything will play, so it comes first and
/// says so if it's skipped.
struct SetupSourcesStep: View {
    let progress: Int
    let next: () -> Void
    @Environment(AppStore.self) private var store
    @State private var addingUsenet = false
    @State private var skipping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var usenetHost: String? { UsenetService.shared.provider?.host }
    private var connected: Bool { store.hasStreamingAddon || usenetHost != nil }

    var body: some View {
        SetupPage(
            symbol: "play.tv", title: "Where do you watch from?",
            message: "Vesper finds the titles. Your add-ons or Usenet provider supply the video.",
            progress: progress, button: connected ? "Continue" : "Skip for Now",
            action: { if connected { next() } else { skipping = true } }
        ) {
            Section {
                ForEach(store.addons) { addon in
                    SetupRow(
                        title: addon.manifest.name, detail: addon.manifestURL.host ?? "",
                        symbol: "puzzlepiece.extension", done: addon.isEnabled)
                }
                LabeledContent("Copied an add-on link?") { AddonPasteButton() }
                Button("Type a Link", systemImage: "keyboard") { install("") }
            } header: {
                Text("Add-ons")
            } footer: {
                Text(
                    "Stremio-compatible add-ons work here, including ones linked to a debrid account. On the add-on’s website, finish its setup and copy or open its install link."
                )
            }
            Section {
                Button {
                    addingUsenet = true
                } label: {
                    SetupRow(
                        title: "Usenet Provider", detail: usenetHost ?? "Server, username and password",
                        symbol: "network", done: usenetHost != nil)
                }
            } header: {
                Text("Usenet")
            } footer: {
                Text("Only if you have a Usenet subscription.")
            }
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: store.addons)
        .sheet(isPresented: $addingUsenet) { SetupUsenetSheet() }
        .confirmationDialog("Nothing will play yet", isPresented: $skipping, titleVisibility: .visible) {
            Button("Skip for Now", action: next)
            Button("Add a Source", role: .cancel) {}
        } message: {
            Text("You can browse and save titles, and add a source later in Settings.")
        }
    }

    private func install(_ link: String) {
        store.incomingAddon = link
        store.showInstall = true
    }
}
