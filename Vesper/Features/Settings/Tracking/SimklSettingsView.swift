import SwiftUI

struct SimklSettingsView: View {
    @Environment(AppStore.self) private var store
    @State private var signingIn = false
    /// The account was connected already, and its sign-in had only expired.
    @State private var isSigningInAgain = false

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
                        Button(simkl.needsReconnect ? "Sign In Again" : "Connect SIMKL") {
                            isSigningInAgain = simkl.isConnected
                            signingIn = true
                        }
                        .disabled(simkl.isAuthorizing)
                        if let error = simkl.error {
                            TrackingIssueNotice(title: "Connection needs attention", message: error)
                        }
                    }
                }
            }
            if simkl.isConnected {
                TrackingUseSection(service: .simkl)
                TrackingSyncSection(
                    service: "SIMKL", isSyncing: simkl.isSyncing,
                    canSync: !simkl.needsReconnect && simkl.enabled && simkl.syncWatched,
                    lastSynced: simkl.state.lastSyncedAt, neverSynced: simkl.stateLoaded ? "Never" : "—",
                    unsent: { store.simkl.state.pending }, discardUnsent: store.simkl.discard,
                    issue: connectionIssue ? nil : simkl.error
                ) {
                    await store.syncSimkl()
                    Haptics.play(simkl.error == nil ? .success : .error)
                }
                TrackingPreferencesSection(
                    syncsHistory: $simkl.syncWatched, updatesWhileWatching: $simkl.scrobbling,
                    issue: simkl.scrobbleError)
                TrackingAccountSection(
                    service: "SIMKL", website: URL(string: "https://simkl.com/settings/connected-apps/")!,
                    disconnect: {
                        await simkl.disconnect()
                        return !simkl.isConnected
                    },
                    signIn: {
                        isSigningInAgain = false
                        signingIn = true
                    }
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
        .onChange(of: simkl.syncWatched) { _, enabled in
            if enabled { Task { await store.syncSimkl() } }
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
            store.signedIn(to: .simkl, again: isSigningInAgain)
        }
    }

    private var status: String {
        if store.simkl.isAuthorizing { return "Connecting…" }
        if store.simkl.needsReconnect { return "Sign in again" }
        return store.simkl.isConnected ? "Connected" : "Not connected"
    }
}
