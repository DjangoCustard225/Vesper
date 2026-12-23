import SwiftUI

struct TraktSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var signingIn = false

    private var connectionIssue: Bool {
        !store.trakt.isConnected || store.trakt.needsReconnect || store.trakt.state.account == nil
    }

    private var connectionStatus: String {
        if store.trakt.isAuthorizing { return "Connecting…" }
        if store.trakt.needsReconnect { return "Sign in again" }
        if !store.trakt.isConnected { return "Not connected" }
        if store.trakt.state.account == nil, store.trakt.error != nil { return "Needs attention" }
        return "Connected"
    }

    var body: some View {
        @Bindable var trakt = store.trakt
        Form {
            SettingsIntro(
                title: "Trakt", text: "Syncs what you’ve watched across your devices.",
                symbol: "checkmark", status: connectionStatus,
                // "Connected" is enough; the account's name can still be on its way.
                isConnected: store.trakt.isAuthorizing ? nil : connectionStatus == "Connected")
            Section {
                if let account = trakt.state.account, trakt.isConnected {
                    LabeledContent("Account", value: account.displayName)
                }
                if !trakt.isConnected || trakt.needsReconnect {
                    Button(trakt.needsReconnect ? "Sign In Again" : "Connect Trakt") { signingIn = true }
                        .disabled(trakt.isAuthorizing)
                }
                if connectionIssue, let error = trakt.error {
                    TrackingIssueNotice(title: "Connection needs attention", message: error)
                }
            }
            if trakt.isConnected {
                if store.activeTrackingService != .trakt {
                    Section {
                        Button("Track With Trakt") { store.activeTrackingService = .trakt }
                    } footer: {
                        Text("Connected, but not in use.")
                    }
                }
                Section("Sync") {
                    Button {
                        Task {
                            await store.syncTrakt(force: true)
                            Haptics.play(trakt.error == nil ? .success : .error)
                        }
                    } label: {
                        HStack {
                            Text(trakt.isSyncing ? "Syncing…" : "Sync Now")
                            Spacer()
                            if trakt.isSyncing { ProgressView().accessibilityHidden(true) }
                        }
                    }.disabled(
                        trakt.isSyncing || trakt.needsReconnect || trakt.isAuthorizing
                            || !trakt.enabled)
                    LabeledContent("Last Synced") {
                        if let date = trakt.state.lastSyncedAt {
                            Text(date, format: .relative(presentation: .named)).foregroundStyle(.secondary)
                        } else {
                            Text("Never").foregroundStyle(.secondary)
                        }
                    }
                    if !trakt.state.pending.isEmpty {
                        NavigationLink {
                            TrackingPendingChangesView(
                                service: "Trakt", changes: { store.trakt.state.pending },
                                discard: store.trakt.discard)
                        } label: {
                            LabeledContent("Unsent Changes", value: String(trakt.state.pending.count))
                        }
                    }
                    if !connectionIssue, let error = trakt.error {
                        TrackingIssueNotice(title: "Sync needs attention", message: error)
                    }
                }
                Section {
                    SettingsToggle(
                        "Sync History", detail: "Keep watched titles up to date",
                        isOn: $trakt.syncHistory
                    )
                    .onChange(of: trakt.syncHistory) { _, enabled in
                        if enabled { Task { await store.syncTrakt(force: true) } }
                    }
                    SettingsToggle(
                        "Update While Watching", detail: "Save your place as you watch",
                        isOn: $trakt.scrobbling
                    )
                    .onChange(of: trakt.scrobbling) { _, enabled in
                        if enabled { Task { await store.syncTrakt(force: true) } }
                    }
                    if let error = trakt.scrobbleError {
                        TrackingIssueNotice(title: "Updates while watching need attention", message: error)
                    }
                } header: {
                    Text("Preferences")
                }
            }
            if trakt.isConnected {
                TrackingAccountSection(
                    service: "Trakt", website: URL(string: "https://app.trakt.tv/settings/apps")!,
                    disconnect: {
                        await store.disconnectTrakt()
                        return !store.trakt.isConnected
                    }, signIn: { signingIn = true }
                )
                .disabled(trakt.isAuthorizing)
            }
        }
        .appScrollEdges().navigationTitle("Trakt").navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $signingIn) { signInSheet }
        .task { await store.trakt.verify(force: true) }
    }

    private var signInSheet: some View {
        let trakt = store.trakt
        return TrackingSignInSheet(
            service: "Trakt",
            code: trakt.deviceCode.map { .init(text: $0.userCode, website: $0.verificationURL) },
            isAuthorizing: trakt.isAuthorizing, isApproved: trakt.isConnected,
            isFinished: trakt.isConnected && trakt.state.account != nil && !trakt.needsReconnect,
            error: trakt.error, signOut: ("Sign Out of Trakt", URL(string: "https://trakt.tv/signout")!),
            start: store.connectTrakt, cancel: trakt.cancelSignIn)
    }
}
