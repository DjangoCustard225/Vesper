import SafariServices
import SwiftUI

struct SimklSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var signingIn = false
    @State private var disconnecting = false

    var body: some View {
        @Bindable var simkl = store.simkl
        Form {
            Section("Account") {
                LabeledContent("Status", value: status)
                if !simkl.isConnected || simkl.needsReconnect {
                    Button(simkl.needsReconnect ? "Sign In Again" : "Connect SIMKL") { signingIn = true }
                }
                if let error = simkl.error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            if simkl.isConnected {
                Section {
                    LabeledContent(
                        "Tracking", value: store.activeTrackingService == .simkl ? "Active" : "Paused")
                    if store.activeTrackingService != .simkl {
                        Button("Use SIMKL") { store.activeTrackingService = .simkl }
                    }
                }
                Section("Sync") {
                    Button {
                        Task {
                            await store.syncSimkl()
                            Haptics.play(simkl.error == nil ? .success : .error)
                        }
                    } label: {
                        HStack {
                            Text(simkl.isSyncing ? "Syncing…" : "Sync now")
                            Spacer()
                            if simkl.isSyncing { ProgressView().accessibilityHidden(true) }
                        }
                    }.disabled(
                        simkl.isSyncing || simkl.needsReconnect || !simkl.enabled || !simkl.syncWatched)
                    LabeledContent("Last synced") {
                        if let date = simkl.state.lastSyncedAt {
                            Text(date, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                        } else {
                            Text(simkl.stateLoaded ? "Never" : "—").foregroundStyle(.secondary)
                        }
                    }
                    if !simkl.state.pending.isEmpty {
                        LabeledContent("Unsent changes", value: String(simkl.state.pending.count))
                    }
                }
                Section {
                    Toggle("Sync watch history", isOn: $simkl.syncWatched).onChange(of: simkl.syncWatched) {
                        _, enabled in if enabled { Task { await store.syncSimkl() } }
                    }
                    Toggle("Scrobble playback", isOn: $simkl.scrobbling)
                } header: {
                    Text("Preferences")
                }
                Section {
                    Button("Switch account") {
                        Task {
                            await simkl.disconnect()
                            if !simkl.isConnected { signingIn = true }
                        }
                    }
                    Button("Disconnect SIMKL", role: .destructive) { disconnecting = true }
                }
            }
        }
        .appScrollEdges()
        .navigationTitle("SIMKL").navigationBarTitleDisplayMode(.inline)
        .task {
            await simkl.loadState()
            await simkl.verify(force: true)
        }
        .sheet(isPresented: $signingIn) { SimklSignInSheet() }
        .confirmationDialog("Disconnect SIMKL?", isPresented: $disconnecting, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await simkl.disconnect() } }
        } message: {
            Text("Your local watch history will be kept.")
        }
    }

    private var status: String {
        if store.simkl.needsReconnect { return "Sign in again" }
        return store.simkl.isConnected ? "Connected" : "Not connected"
    }
}

private struct SimklSignInSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var browserURL: URL?

    var body: some View {
        NavigationStack {
            Form {
                if let code = store.simkl.deviceCode {
                    Section {
                        Text(code.userCode).font(.largeTitle.monospaced().weight(.semibold))
                            .textSelection(.enabled).frame(maxWidth: .infinity)
                        Button("Open SIMKL") {
                            var components = URLComponents(
                                url: code.verificationURI, resolvingAgainstBaseURL: false)
                            components?.queryItems = [URLQueryItem(name: "user_code", value: code.userCode)]
                            browserURL = components?.url
                        }
                        ProgressView("Waiting for approval…")
                    } footer: {
                        Text("Sign in and approve Vesper on SIMKL. The code is filled in for you.")
                    }
                } else if store.simkl.isAuthorizing {
                    ProgressView("Connecting…")
                }
                if let error = store.simkl.error {
                    Text(error).foregroundStyle(.red)
                    Button("Try again") { store.simkl.startAuthorization() }
                }
            }
            .navigationTitle("Connect SIMKL").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(role: .close) { dismiss() } } }
        }
        .presentationDetents([.medium])
        .onAppear { store.simkl.startAuthorization() }
        .onDisappear { store.simkl.cancelAuthorization() }
        .sheet(isPresented: Binding(get: { browserURL != nil }, set: { if !$0 { browserURL = nil } })) {
            if let browserURL { SimklBrowser(url: browserURL).ignoresSafeArea() }
        }
        .onChange(of: store.simkl.isConnected) { _, connected in
            if connected {
                browserURL = nil
                if !store.trakt.isConnected { store.activeTrackingService = .simkl };
                Task { await store.resumeTrakt() }; dismiss()
            }
        }
    }
}

private struct SimklBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }
    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
