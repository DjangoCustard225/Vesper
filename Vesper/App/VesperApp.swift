import CoreSpotlight
import SwiftUI
import VesperCore

@main
struct VesperApp: App {
    @UIApplicationDelegateAdaptor(DownloadAppDelegate.self) private var downloadDelegate
    @State private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @State private var foregroundWork: Task<Void, Never>?
    /// Whether Vesper has been off screen, rather than behind Control Center or an alert.
    @State private var wasInBackground = false

    init() {
        let store = AppStore()
        _store = State(initialValue: store)
        // Background tasks must be registered before launch finishes.
        WidgetRefresh.register(store: store)
        AppTips.configure()
        // Vesper shows no scroll bars. SwiftUI scroll views follow `.scrollIndicators(.hidden)` below;
        // this covers scroll views UIKit creates on its own.
        UIScrollView.appearance().showsVerticalScrollIndicator = false
        UIScrollView.appearance().showsHorizontalScrollIndicator = false
        NetworkRecovery.start { [weak store] in await store?.renewConnections() }
    }

    var body: some Scene {
        WindowGroup {
            RootView().environment(store).tint(.white).preferredColorScheme(.dark).scrollIndicators(.hidden)
                .onChange(of: scenePhase, initial: true) { previous, phase in
                    if phase == .active {
                        store.downloads.enterForeground(returning: wasInBackground)
                        wasInBackground = false
                        // Coming back, the screen redraws and the first scroll decodes artwork. The widgets
                        // and the player check wait until the screen has drawn and isn't being touched or
                        // scrolled, so none of it lands on top of that.
                        foregroundWork?.cancel()
                        foregroundWork = Task {
                            await store.recoverFromLockedLaunch()
                            await UserIdle.wait()
                            guard !Task.isCancelled else { return }
                            store.refreshPlayers()
                            store.refreshIfStale()
                            WidgetPublisher.shared.schedule(store: store, delay: .zero)
                            await store.resumeTrakt()
                            await store.verifyTracking()
                            guard !Task.isCancelled else { return }
                            await CacheMaintenance.runIfDue()
                        }
                    }
                    // The first phase is reported too, and starting in the background isn't leaving.
                    if phase == .background, previous != phase {
                        wasInBackground = true
                        foregroundWork?.cancel()
                        foregroundWork = nil
                        ArtworkPipeline.shared.trimForBackground()
                        store.trakt.suspend()
                        store.simkl.suspendSync()
                        store.downloads.enterBackground()
                        WidgetRefresh.schedule()
                        BackgroundTime.hold("Vesper save") {
                            await store.flushWatchProgress()
                            await store.flushLibrary()
                            await DiagnosticRecorder.shared.flush()
                            // After the saves, so the widgets show where the video was left.
                            await WidgetPublisher.shared.schedule(store: store, delay: .zero).value
                        }
                    }
                }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: UIApplication.didReceiveMemoryWarningNotification)
                ) { _ in
                    Task { await ArtworkPipeline.shared.clearMemory() }
                }
        }
        .commands { AppCommands() }
    }
}

struct RootView: View {
    private enum AppTab: Hashable { case discover, library, settings, search }
    @Environment(AppStore.self) private var store
    @State private var selectedTab = AppTab.discover
    @State private var searchRequest = SearchRequest()
    @State private var presented: PresentedTitle?
    @State private var launch = OfflineLaunch()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var sizeClass

    var body: some View {
        @Bindable var store = store
        @Bindable var downloads = store.downloads
        Group {
            switch launch.mode {
            case .waiting:
                LaunchWaiting()
            case .offline:
                NavigationStack {
                    LibraryView(
                        offlineOnly: true,
                        goOnline: { launch.goOnline(available: store.downloads.networkAvailable) })
                }
                .transition(.opacity)
            case .online:
                if store.needsSetup {
                    SetupView().transition(.opacity)
                } else {
                    tabs.transition(.opacity)
                }
            }
        }
        // Here rather than on the tabs, as setup installs add-ons too.
        .sheet(isPresented: $store.showInstall) {
            InstallAddonView(initialURL: store.incomingAddon ?? "")
        }
        // Larger posters on a wide window, such as a full-screen iPad. Sheets inherit this.
        .environment(\.posterWidth, sizeClass == .regular ? Design.widePosterWidth : Design.posterWidth)
        // The first screen fades up from the black launch screen instead of cutting in.
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: launch.mode)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: store.needsSetup)
        .task(id: store.downloads.networkStatusKnown) { await chooseLaunch() }
        .onChange(of: store.downloads.networkAvailable) { _, available in
            if available { launch.observe(available: true) }
        }
        .noticePill("Downloads", error: $downloads.error)
        .noticePill("Storage", error: $store.storageError)
    }

    private func chooseLaunch() async {
        guard store.downloads.networkStatusKnown else { return }
        if !store.downloads.networkAvailable {
            // Wi-Fi can take a moment to join as the device wakes, and Vesper stays in the offline
            // library once it has opened there.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
        }
        launch.observe(available: store.downloads.networkAvailable)
    }

    private var tabs: some View {
        TabView(selection: $selectedTab) {
            Tab("Discover", systemImage: "sparkles.tv", value: AppTab.discover) {
                NavigationStack { DiscoverView() }
            }
            Tab("Library", systemImage: "rectangle.stack", value: AppTab.library) {
                NavigationStack { LibraryView() }
            }
            Tab("Settings", systemImage: "gearshape", value: AppTab.settings) { settingsNavigation }
            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                // A Siri or Shortcuts search starts the page afresh with its words filled in.
                NavigationStack { SearchView(initialQuery: searchRequest.query) }.id(searchRequest.id)
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)
        // The Go menu's commands, ⌘1 to ⌘3 and ⌘F, act on this window.
        .focusedSceneValue(
            \.appNavigation,
            AppNavigation { destination in
                switch destination {
                case .discover: selectedTab = .discover
                case .library: selectedTab = .library
                case .settings: selectedTab = .settings
                case .search: selectedTab = .search
                }
            }
        )
        .onContinueUserActivity(CSSearchableItemActionType) { activity in
            // Opened from a Spotlight result for a library or Continue Watching title.
            guard let key = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
            Task {
                await store.waitUntilLoaded()
                guard let item = SpotlightIndex.item(for: key, store: store) else { return }
                presented = PresentedTitle(item: item)
            }
        }
        .task(id: SpotlightIndex.revision(store)) { await SpotlightIndex.update(store) }
        .task(id: ContentRequestID(input: store.homeCatalogRevision, context: store.contentContext)) {
            await store.refresh(preservingUnchanged: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .vesperMetadataUpdated)) { notification in
            if let update = notification.object as? MetadataUpdate { store.metadataDidRefresh(update) }
        }
        .onOpenURL { url in
            // Ignore callbacks from player links created by older app versions.
            if AppIdentity.urlSchemes.contains(url.scheme ?? ""), url.host == "player-return" { return }
            if url.scheme == WidgetLink.scheme, url.host == AppShortcutLink.searchHost {
                // Opened by the Search shortcut.
                presented = nil
                searchRequest = SearchRequest(
                    query: URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first {
                        $0.name == "q"
                    }?.value ?? "")
                selectedTab = .search
                return
            }
            if url.scheme == WidgetLink.scheme, url.host.flatMap(WidgetLink.Action.init(rawValue:)) != nil {
                // Opened from a widget or control. At launch, wait until saved progress is read so the
                // link finds the title it names.
                Task {
                    await store.waitUntilLoaded()
                    guard let title = PresentedTitle(widgetURL: url, store: store) else { return }
                    presented = title
                }
                return
            }
            _ = store.openAddonLink(url)
        }
        .fullScreenCover(item: $presented) { title in
            NavigationStack {
                DetailView(
                    item: title.item, startPlayback: title.startPlayback, resumeRecord: title.resumeRecord
                )
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button {
                            presented = nil
                        } label: {
                            Label("Back", systemImage: "chevron.left")
                        }.labelStyle(.iconOnly).accessibilityLabel("Back to previous tab")
                    }
                }
            }
        }

    }

    @ViewBuilder private var settingsNavigation: some View {
        Group {
            if sizeClass == .regular {
                // On a wide window, the list stays on the left and the chosen page opens beside it.
                NavigationSplitView {
                    // The chosen row is highlighted in grey. The app's white accent would leave its
                    // white label unreadable.
                    SettingsView(headingInList: true).tint(Color(white: 0.3))
                        // On the app's black, not the lighter sidebar grey.
                        .scrollContentBackground(.hidden)
                        .containerBackground(Design.background, for: .navigation)
                        // The tab bar already moves between sections; the list stays put.
                        .toolbar(removing: .sidebarToggle)
                } detail: {
                    ContentUnavailableView("Choose a Setting", systemImage: "gearshape")
                }
                .navigationSplitViewStyle(.balanced)
            } else {
                NavigationStack { SettingsView() }
            }
        }
        .toggleStyle(SwitchToggleStyle(tint: Color(white: 0.42)))
    }
}

/// A search asked for from outside the app. Each one has its own identity.
private struct SearchRequest {
    let id = UUID()
    var query = ""
}

/// Shown for the moment it takes to learn whether the device is online. It matches the launch
/// screen, and a spinner appears only if the wait is long enough to notice.
private struct LaunchWaiting: View {
    @State private var showsProgress = false

    var body: some View {
        ProgressView().opacity(showsProgress ? 1 : 0)
            .frame(maxWidth: .infinity, maxHeight: .infinity).appBackground().ignoresSafeArea()
            .task {
                try? await Task.sleep(for: .seconds(1))
                withAnimation(.easeIn(duration: 0.3)) { showsProgress = true }
            }
    }
}
