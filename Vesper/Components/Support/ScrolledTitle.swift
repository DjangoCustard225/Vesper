import SwiftUI

extension View {
    /// For a page that shows its own name at the top: the name moves into the bar once the one on the
    /// page has scrolled away.
    ///
    /// An iPad's bar has the tabs in its middle, so a name would go on a row of its own under them, which
    /// is empty at the top of the page and floats over the posters further down. There it is left out.
    func scrolledTitle(_ title: String, isShown: Bool) -> some View {
        modifier(ScrolledTitle(title: title, isShown: isShown))
    }
}

private struct ScrolledTitle: ViewModifier {
    @Environment(\.horizontalSizeClass) private var widthClass
    let title: String
    let isShown: Bool

    func body(content: Content) -> some View {
        let isWide = widthClass == .regular
        content.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar(removing: isWide ? .title : nil)
            .toolbar {
                if !isWide {
                    ToolbarItem(placement: .principal) {
                        Text(title).font(.headline).opacity(isShown ? 1 : 0).accessibilityHidden(!isShown)
                    }
                }
            }
    }
}
