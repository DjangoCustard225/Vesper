import SwiftUI

struct SimklSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var signingIn = false

    var body: some View {
        @Bindable var simkl = store.simkl
        Form {
            SettingsIntro(
                title: "SIMKL", text: "Syncs what you’ve watched across your devices.",
                symbol: "checkmark", status: status,
                isConnected: simkl.isAuthorizing ? nil : simkl.isConnected && !simkl.needsReconnect)
            if simkl.state.accountName != nil || connectionIssue {
                Section {
                    if let name = simkl.state.accountName, simkl.isConnected {
                        LabeledContent("Account", value: name)
                    }
                    if connectionIssue {
                        Button(simkl.needsReconnect ? "Sign In Again" : "Connect SIMKL") { signingIn = true }
                            .disabled(simkl.isAuthorizing)
                        if let error = simkl.error {
                            TrackingIssueNotice(title: "Connection needs attention", message: error)
                        }
                    }
                }
            }
            if simkl.isConnected {
                if store.activeTrackingService != .simkl {
                    Section {
                        Button("Track With SIMKL") { store.activeTrackingService = .simkl }
                    } footer: {
                        Text("Connected, but not in use.")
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
                            Text(simkl.isSyncing ? "Syncing…" : "Sync Now")
                            Spacer()
                            if simkl.isSyncing { ProgressView().accessibilityHidden(true) }
                        }
                    }.disabled(
                        simkl.isSyncing || simkl.needsReconnect || !simkl.enabled || !simkl.syncWatched)
                    LabeledContent("Last Synced") {
                        if let date = simkl.state.lastSyncedAt {
                            Text(date, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                        } else {
                            Text(simkl.stateLoaded ? "Never" : "—").foregroundStyle(.secondary)
                        }
                    }
                    if !simkl.state.pending.isEmpty {
                        NavigationLink {
                            TrackingPendingChangesView(
                                service: "SIMKL", changes: { store.simkl.state.pending },
                                discard: store.simkl.discard)
                        } label: {
                            LabeledContent("Unsent Changes", value: String(simkl.state.pending.count))
                        }
                    }
                    if !connectionIssue, let error = simkl.error {
                        TrackingIssueNotice(title: "Sync needs attention", message: error)
                    }
                }
                Section {
                    SettingsToggle(
                        "Sync History", detail: "Keep watched titles up to date",
                        isOn: $simkl.syncWatched
                    ).onChange(of: simkl.syncWatched) {
                        _, enabled in if enabled { Task { await store.syncSimkl() } }
                    }
                    SettingsToggle(
                        "Update While Watching", detail: "Save your place as you watch",
                        isOn: $simkl.scrobbling)
                    if let error = simkl.scrobbleError {
                        TrackingIssueNotice(title: "Updates while watching need attention", message: error)
                    }
                } header: {
                    Text("Preferences")
                }
                TrackingAccountSection(
                    service: "SIMKL", website: URL(string: "https://simkl.com/settings/connected-apps/")!,
                    disconnect: {
                        await simkl.disconnect()
                        return !simkl.isConnected
                    }, signIn: { signingIn = true }
                )
                .disabled(simkl.isAuthorizing)
            }
        }
        .appScrollEdges()
        .navigationTitle("SIMKL").navigationBarTitleDisplayMode(.inline)
        .task {
            await simkl.loadState()
            await simkl.verify(force: true)
        }
        .sheet(isPresented: $signingIn) { signInSheet }
    }

    private var connectionIssue: Bool { !store.simkl.isConnected || store.simkl.needsReconnect }

    private var signInSheet: some View {
        let simkl = store.simkl
        return TrackingSignInSheet(
            service: "SIMKL",
            code: simkl.deviceCode.map { .init(text: $0.userCode, website: $0.approvalURL) },
            isAuthorizing: simkl.isAuthorizing, isApproved: simkl.isConnected,
            isFinished: simkl.isConnected && !simkl.needsReconnect, error: simkl.error,
            signOut: ("Open SIMKL’s Website", URL(string: "https://simkl.com")!),
            start: simkl.startAuthorization, cancel: simkl.cancelAuthorization
        ) {
            if !store.trakt.isConnected { store.activeTrackingService = .simkl }
            Task { await store.resumeTrakt() }
        }
    }

    private var status: String {
        if store.simkl.isAuthorizing { return "Connecting…" }
        if store.simkl.needsReconnect { return "Sign in again" }
        return store.simkl.isConnected ? "Connected" : "Not connected"
    }
}
