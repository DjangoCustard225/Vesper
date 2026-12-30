import SwiftUI
import UIKit
import UniformTypeIdentifiers
import UsenetEngine

struct UsenetSettingsView: View {
    @State private var importing = false
    @State private var playback = UsenetPlaybackCoordinator()
    private var service: UsenetService { .shared }
    private var indexer: NZBFinderService { .shared }

    var body: some View {
        Form {
            SettingsIntro(
                title: "Usenet", text: "Watch and download with your Usenet subscription.",
                symbol: "network", status: service.provider == nil ? "Not set up" : "Ready",
                isConnected: service.provider != nil)
            Section {
                NavigationLink {
                    UsenetProviderSettingsView()
                } label: {
                    SettingsRow(
                        title: "Provider", symbol: "network", value: service.provider?.host ?? "Not set up")
                }
                NavigationLink {
                    UsenetBackupProvidersView()
                } label: {
                    SettingsRow(
                        title: "Backup Providers", symbol: "server.rack",
                        value: service.backupProviders.isEmpty
                            ? "None" : String(service.backupProviders.count))
                }
            } footer: {
                Text("Backups fill in anything your main provider is missing.")
            }
            Section {
                NavigationLink {
                    NZBFinderSettingsView()
                } label: {
                    SettingsRow(
                        title: "NZBFinder", symbol: "magnifyingglass",
                        value: indexer.apiKey != nil && indexer.enabled ? "On" : "Off")
                }
            } header: {
                Text("Search")
            } footer: {
                Text("Finds Usenet videos without an add-on.")
            }
            Section {
                Button("Open an NZB File", systemImage: "doc.badge.plus") { importing = true }
                    .disabled(playback.preparing)
                if let name = playback.importedName {
                    Text(name).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                }
                if playback.preparing {
                    HStack {
                        ProgressView(playback.readingFile ? "Reading NZB…" : "Preparing video…")
                        Spacer()
                        Button("Cancel") { playback.cancel() }
                    }
                }
            } header: {
                Text("Play a File")
            }
        }
        .navigationTitle("Usenet").navigationBarTitleDisplayMode(.inline).appScrollEdges()
        .sheet(isPresented: $importing) {
            NZBImportPicker { url in
                importing = false
                if let url {
                    playback.importFile(url) { url, video in
                        PlaybackRequest(
                            url: url, title: video.name, subtitle: nil,
                            introSkippingEnabled: { false })
                    }
                }
            }
        }
        .usenetPlayback(playback)
        .noticePill("Unable to Play", error: $playback.error)
    }
}

/// Import a sandbox copy so file-provider access is not needed during playback preparation.
private struct NZBImportPicker: UIViewControllerRepresentable {
    let completion: (URL?) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(completion: completion) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(
            forOpeningContentTypes: [UTType(importedAs: "app.vesper.nzb", conformingTo: .xml), .xml],
            asCopy: true)
        picker.allowsMultipleSelection = false
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}
    @MainActor final class Coordinator: NSObject, UIDocumentPickerDelegate {
        private let completion: (URL?) -> Void
        init(completion: @escaping (URL?) -> Void) { self.completion = completion }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            completion(urls.first)
        }

        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { completion(nil) }
    }
}
