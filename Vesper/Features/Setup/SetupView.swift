import SwiftUI
import VesperCore
import UniformTypeIdentifiers

/// The first thing a new install shows: a welcome page, then restoring a backup from another
/// device, then any required key the backup didn't bring. TMDB and fanart.tv must be connected
/// before the rest of the app opens.
struct SetupView: View {
    fileprivate enum Step: Hashable { case restore, tmdb, fanart, services }
    @Environment(AppStore.self) private var store
    @State private var path: [Step] = []
    @State private var started = false

    var body: some View {
        NavigationStack(path: $path) {
            SetupWelcome { path = [.restore] }
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .restore: SetupRestoreStep { advance(from: .restore) }
                    case .tmdb:
                        SetupKeyStep(
                            service: .tmdb, connected: store.tmdbCredential != nil,
                            save: { try await store.saveTMDBCredential($0) }, next: { advance(from: .tmdb) })
                    case .fanart:
                        SetupKeyStep(
                            service: .fanart, connected: store.fanartKey != nil,
                            save: { try await store.saveFanartKey($0) }, next: { advance(from: .fanart) })
                    case .services: SetupServicesStep { store.finishSetup() }
                    }
                }
        }
        .onAppear {
            // Someone who finished setup before and later disconnected a required service goes
            // straight to the step that needs them.
            guard !started else { return }
            started = true
            if store.setupFinished { path = [nextStep(after: .restore)] }
        }
    }

    /// The step after `step`, skipping keys that are already connected, such as ones a backup
    /// brought.
    private func nextStep(after step: Step) -> Step {
        switch step {
        case .restore where store.tmdbCredential == nil: .tmdb
        case .restore, .tmdb: store.fanartKey == nil ? .fanart : .services
        case .fanart, .services: .services
        }
    }

    private func advance(from step: Step) { path.append(nextStep(after: step)) }
}

/// The welcome page: the app's name, what it does, and Continue.
private struct SetupWelcome: View {
    let start: () -> Void

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "sparkles.tv").font(.system(size: 64, weight: .light))
                .accessibilityHidden(true)
            Text("Vesper").font(.largeTitle.bold())
            Text(
                "Stream content using debrid or Usenet, track progress with Trakt or Simkl, and download for offline access."
            )
            .foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: 560)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            Button(action: start) {
                // The prominent button is white, and its label would otherwise be white too.
                Text("Continue").font(.headline).foregroundStyle(.black).frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent).tint(.white).controlSize(.large)
            .padding(.horizontal, 32).padding(.bottom, 16)
            .frame(maxWidth: 560)
        }
        .toolbar(.hidden, for: .navigationBar)
        .appBackground()
    }
}

/// Restoring a backup exported from another device: library, add-ons and keys.
private struct SetupRestoreStep: View {
    let next: () -> Void
    @Environment(AppStore.self) private var store
    @State private var choosing = false
    @State private var restoring = false
    @State private var result: String?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                Text(
                    "Moving from another device? In Vesper on that device, go to Settings, then Data, then Export Backup, and choose the file here."
                )
                .foregroundStyle(.secondary)
            }
            Section {
                Button("Choose Backup", systemImage: "doc.badge.arrow.up") { choosing = true }
                    .disabled(restoring)
                if restoring {
                    LabeledContent("Restoring") { ProgressView() }
                }
            } footer: {
                if let error {
                    Text(error).foregroundStyle(.red)
                } else if let result {
                    Text(result)
                }
            }
        }
        .appScrollEdges()
        .navigationTitle("Restore")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button(result == nil ? "Skip" : "Next", action: next).disabled(restoring)
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { picked in
            guard case .success(let url) = picked else { return }
            restoring = true
            error = nil
            Task {
                defer { restoring = false }
                do {
                    let contents = try await Task.detached { try VesperBackup.read(url) }.value
                    result = try await VesperBackup.restore(contents, store: store)
                    Haptics.play(.success)
                } catch {
                    self.error = error.localizedDescription
                    Haptics.play(.error)
                }
            }
        }
    }
}

/// A required service's name, what it's for and where its key is made.
private struct SetupService {
    let name: String
    let purpose: String
    let keyPage: URL
    let prompt: String

    static let tmdb = SetupService(
        name: "TMDB", purpose: "Vesper uses TMDB for titles, details and catalogs. A key is free.",
        keyPage: URL(string: "https://www.themoviedb.org/settings/api")!,
        prompt: "API key or read access token")

    static let fanart = SetupService(
        name: "fanart.tv", purpose: "Vesper uses fanart.tv for posters and artwork. A key is free.",
        keyPage: URL(string: "https://fanart.tv/get-an-api-key/")!, prompt: "API key")
}

/// One required key: where to get it, a field, and Next, which saves and verifies it.
private struct SetupKeyStep: View {
    let service: SetupService
    let connected: Bool
    let save: @MainActor (String) async throws -> Void
    let next: () -> Void
    @State private var key = ""
    @State private var verifier = CredentialVerifier()

    var body: some View {
        Form {
            Section {
                Text(service.purpose).foregroundStyle(.secondary)
            }
            Section {
                CredentialTextField(
                    prompt: connected ? "Paste a new key to replace it" : service.prompt,
                    text: $key, accessibilityLabel: "\(service.name) API key", onReturn: commit
                )
                .frame(maxWidth: .infinity, minHeight: 22)
                .disabled(verifier.verifying)
            } header: {
                Text("API Key")
            } footer: {
                if let error = verifier.error {
                    Text(error).foregroundStyle(.red)
                } else if connected && key.isEmpty {
                    Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
            }
            Section {
                Link(destination: service.keyPage) {
                    Label("Get a Free API Key", systemImage: "arrow.up.right.square")
                }
            }
        }
        .appScrollEdges()
        .navigationTitle(service.name)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                if verifier.verifying {
                    ProgressView()
                } else {
                    Button("Next", action: commit).disabled(!canContinue)
                }
            }
        }
        .onChange(of: key) { _, _ in verifier.reset() }
        .onDisappear { verifier.cancel() }
    }

    private var trimmed: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canContinue: Bool { !trimmed.isEmpty || connected }

    private func commit() {
        guard !trimmed.isEmpty else {
            if connected { next() }
            return
        }
        let input = trimmed
        verifier.run({ try await save(input) }, done: next)
    }
}

/// Everything else, each opening its usual settings page. All of it can be skipped.
private struct SetupServicesStep: View {
    @Environment(AppStore.self) private var store
    let finish: () -> Void

    var body: some View {
        Form {
            Section {
                Text("Connect these now or later in Settings.").foregroundStyle(.secondary)
            }
            Section {
                NavigationLink {
                    AddonsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "Add-ons", systemImage: "puzzlepiece.extension",
                        status: "\(store.enabledAddons.count) enabled")
                }
                NavigationLink {
                    TrackingSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "Tracking", systemImage: "checkmark.circle",
                        status: store.activeTrackingService.title)
                }
                NavigationLink {
                    SubDLSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "SubDL", systemImage: "captions.bubble",
                        status: store.subdlConfigured ? "Connected" : "Not connected")
                }
                NavigationLink {
                    UsenetSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "Usenet", systemImage: "network",
                        status: UsenetService.shared.provider == nil ? "Not connected" : "Connected")
                }
                NavigationLink {
                    TVDBSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "TVDB", systemImage: "tv",
                        status: store.tvdbCredentials == nil ? "Not connected" : "Connected")
                }
                NavigationLink {
                    MDBListSettingsView()
                } label: {
                    SettingsConnectionLabel(
                        title: "MDBList", systemImage: "star.leadinghalf.filled",
                        status: store.mdblistKey == nil ? "Not connected" : "Connected")
                }
            }
        }
        .appScrollEdges()
        .navigationTitle("Optional Services")
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done", action: finish)
            }
        }
    }
}
