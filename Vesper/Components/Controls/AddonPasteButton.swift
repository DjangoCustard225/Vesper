import SwiftUI

/// Pastes an add-on's link and opens the add-on to review before it is installed.
struct AddonPasteButton: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        TextPasteButton { link in
            store.incomingAddon = link
            store.showInstall = true
        }
    }
}
