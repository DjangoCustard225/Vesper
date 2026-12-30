import CoreSpotlight
import SwiftUI
import VesperCore

@main
struct VesperApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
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
                    switch phase {
                    case .active: returnedToScreen()
                    // The first phase is reported too, and starting in the background isn't leaving.
                    case .background where previous != phase: leftScreen()
                    default: break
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

    /// Coming back, the screen redraws and the first scroll decodes artwork. The widgets and the player
    /// check wait until the screen has drawn and isn't being touched or scrolled, so none of it lands on
    /// top of that.
    private func returnedToScreen() {
        ScrollMeter.shared.start()
        store.downloads.enterForeground(returning: wasInBackground)
        wasInBackground = false
        foregroundWork?.cancel()
        foregroundWork = Task {
            await store.recoverFromLockedLaunch()
            await UserIdle.wait()
            guard !Task.isCancelled else { return }
            // What a video left behind when the app was closed or crashed under it. The Usenet service
            // clears its own as it's made.
            _ = UsenetService.shared
            await StreamingCacheFiles.clearLeftovers()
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

    private func leftScreen() {
        wasInBackground = true
        foregroundWork?.cancel()
        foregroundWork = nil
        ArtworkPipeline.shared.keepRecent()
        store.trakt.suspend()
        store.simkl.suspendSync()
        store.downloads.enterBackground()
        WidgetRefresh.schedule()
        BackgroundTime.hold("Vesper save") {
            await store.flushWatchProgress()
            await store.flushLibrary()
            await ScrollMeter.shared.report()
            await DiagnosticRecorder.shared.flush()
            // After the saves, so the widgets show where the video was left.
            await WidgetPublisher.shared.schedule(store: store, delay: .zero).value
        }
    }
}

struct RootView: View {
    private enum AppTab: Hashable { case discover, library, settings, search }
    @Environment(AppStore.self) private var store
    @State private var selectedTab = AppTab.discover
    @State private var searchRequest = SearchRequest()
    @State private var presented: PresentedTitle?
    /// The page open beside the settings list on an iPad.
    @State private var settingsPage: SettingsPage? = .sources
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
        .modifier(ForgetShowConfirmation(isActive: presented == nil))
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
        // Folding the bar holds the page still for a few frames just as it starts to scroll.
        .tabBarMinimizeBehavior(.never)
        // The Go menu's commands, ⌘1 to ⌘3 and ⌘F, act on this window.
        .focusedSceneValue(\.appNavigation, AppNavigation(go: go))
        .onContinueUserActivity(CSSearchableItemActionType, perform: openSpotlightResult)
        .onOpenURL(perform: open)
        .fullScreenCover(item: $presented) { titlePage($0) }
        .modifier(SpotlightUpdates())
        .task(id: ContentRequestID(input: store.homeCatalogRevision, context: store.contentContext)) {
            await store.refresh(preservingUnchanged: true)
        }
        .onReceive(NotificationCenter.default.publisher(for: .vesperMetadataUpdated)) { notification in
            if let update = notification.object as? MetadataUpdate { store.metadataDidRefresh(update) }
        }
    }

    private func go(to destination: AppDestination) {
        // It would change behind the video or sheet, with nothing to show for it.
        guard !PageCover.isShowing else { return }
        switch destination {
        case .discover: selectedTab = .discover
        case .library: selectedTab = .library
        case .settings: selectedTab = .settings
        case .search: selectedTab = .search
        }
    }

    // MARK: - Opened from outside the app

    /// A library or Continue Watching title found with Spotlight.
    private func openSpotlightResult(_ activity: NSUserActivity) {
        guard let key = activity.userInfo?[CSSearchableItemActivityIdentifier] as? String else { return }
        Task {
            await store.waitUntilLoaded()
            guard let item = SpotlightIndex.item(for: key, store: store) else { return }
            await PageCover.close { presented = PresentedTitle(item: item) }
        }
    }

    /// A link: from the Search shortcut, a widget or control, or an add-on to install.
    private func open(_ url: URL) {
        // Ignore callbacks from player links created by older app versions.
        if AppIdentity.urlSchemes.contains(url.scheme ?? ""), url.host == "player-return" { return }
        guard url.scheme == WidgetLink.scheme else {
            openAddonLink(url)
            return
        }
        if url.host == AppShortcutLink.searchHost {
            let parameters = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems
            let query = parameters?.first { $0.name == "q" }?.value ?? ""
            Task {
                await PageCover.close {
                    searchRequest = SearchRequest(query: query)
                    selectedTab = .search
                }
            }
        } else if url.host.flatMap(WidgetLink.Action.init(rawValue:)) != nil {
            Task {
                // At launch, wait until saved progress is read so the link finds the title it names.
                await store.waitUntilLoaded()
                guard let title = PresentedTitle(widgetURL: url, store: store) else { return }
                await PageCover.close { presented = title }
            }
        } else {
            openAddonLink(url)
        }
    }

    /// The install page can't come up over anything else. One that is already open takes the new link.
    private func openAddonLink(_ url: URL) {
        Task {
            guard !store.showInstall, store.isAddonLink(url) else { return store.openAddonLink(url) }
            await PageCover.close { store.openAddonLink(url) }
        }
    }

    private func titlePage(_ title: PresentedTitle) -> some View {
        NavigationStack {
            DetailView(
                item: title.item, startPlayback: title.startPlayback, resumeRecord: title.resumeRecord
            )
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Back", systemImage: "chevron.left") { presented = nil }
                        .labelStyle(.iconOnly).accessibilityLabel("Back to previous tab")
                }
            }
        }
        .modifier(ForgetShowConfirmation())
    }

    @ViewBuilder private var settingsNavigation: some View {
        Group {
            if sizeClass == .regular {
                SettingsSplitView(page: $settingsPage)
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
