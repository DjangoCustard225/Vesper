import SwiftUI

/// Text in a sheet only as tall as it is. Text longer than the screen scrolls.
struct TextSheet<Content: View>: View {
    @ViewBuilder let content: Content
    @State private var height: CGFloat = 280

    var body: some View {
        ScrollView {
            content.frame(maxWidth: .infinity, alignment: .leading)
                // Clear of the handle at the top.
                .padding(.horizontal, 24).padding(.top, 40).padding(.bottom, 28)
                .onGeometryChange(for: CGFloat.self) {
                    $0.size.height
                } action: {
                    height = $0
                }
        }
        .appScrollEdges().scrollBounceBehavior(.basedOnSize).fontDesign(.default)
        .presentationDetents([.height(height)]).presentationDragIndicator(.visible)
        // Over the player, too: on a phone on its side iOS would fill the screen with it.
        .presentationCompactAdaptation(horizontal: .automatic, vertical: .sheet)
    }
}
