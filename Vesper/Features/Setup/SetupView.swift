import SwiftUI

/// The first thing a new install shows. A short guided path: a welcome, where to watch from,
/// languages, tracking, and a last page with what's ready. Every step can be skipped except a TMDB
/// key, asked for only when none is built in. A restored backup skips whatever it brought.
struct SetupView: View {
    fileprivate enum Step: Hashable { case restore, tmdb, sources, languages, tracking, ready }
    @Environment(AppStore.self) private var store
    @State private var path: [Step] = []
    @State private var started = false

    var body: some View {
        NavigationStack(path: $path) {
            SetupWelcome(start: { path = [first] }, restore: { path = [.restore] })
                .navigationDestination(for: Step.self) { step in
                    switch step {
                    case .restore: SetupRestoreStep { path.append(afterRestoring) }
                    case .tmdb: SetupKeyStep { path.append(afterKey) }
                    case .sources: SetupSourcesStep(progress: 1) { path.append(.languages) }
                    case .languages: SetupLanguagesStep(progress: 2) { path.append(.tracking) }
                    case .tracking: SetupTrackingStep(progress: 3) { path.append(.ready) }
                    case .ready: SetupReadyStep { store.finishSetup() }
                    }
                }
        }
        .onOpenURL { store.openAddonLink($0) }
        .onAppear {
            // Someone who finished setup before and later disconnected TMDB goes straight to it.
            guard !started else { return }
            started = true
            if store.setupFinished { path = [first] }
        }
    }

    private var first: Step { store.tmdbCredential == nil ? .tmdb : .sources }
    /// A backup can bring the sources, but not the languages or the tracking account.
    private var afterRestoring: Step { store.tmdbCredential == nil ? .tmdb : afterKey }
    private var afterKey: Step { store.hasSources ? (store.setupFinished ? .ready : .languages) : .sources }
}
