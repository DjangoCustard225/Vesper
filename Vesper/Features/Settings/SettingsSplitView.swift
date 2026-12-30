import SwiftUI

/// Settings on a wide window: the list stays on the left and the chosen page is beside it.
struct SettingsSplitView: View {
    @Binding var page: SettingsPage?

    var body: some View {
        NavigationSplitView {
            // The chosen row is highlighted in grey. The app's white accent would leave its white label
            // unreadable.
            SettingsView(selection: $page).tint(Color(white: 0.3))
                // On the app's black, not the lighter sidebar grey.
                .scrollContentBackground(.hidden)
                .containerBackground(Design.background, for: .navigation)
                // The tab bar already moves between sections; the list stays put.
                .toolbar(removing: .sidebarToggle)
        } detail: {
            // A stack of its own for each page, so choosing another starts at its top.
            let page = page ?? .sources
            NavigationStack { page.view }.id(page)
        }
        .navigationSplitViewStyle(.balanced)
        .background(SplitViewSettler())
    }
}

/// An empty controller behind the split view. Without one, iPadOS counts the tab bar twice the first
/// time Settings opens, leaving a gap at the top until another tab is visited.
private struct SplitViewSettler: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> UIViewController { UIViewController() }
    func updateUIViewController(_ controller: UIViewController, context: Context) {}
}
