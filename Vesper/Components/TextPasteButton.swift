import SwiftUI

/// The system's paste button, which reads the clipboard without asking, for a link or a key.
struct TextPasteButton: View {
    let paste: @MainActor (String) -> Void

    var body: some View {
        PasteButton(payloadType: String.self) { copied in
            guard let text = copied.first?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty
            else { return }
            Task { @MainActor in paste(text) }
        }
        .labelStyle(.titleAndIcon).buttonBorderShape(.capsule).tint(Color(white: 0.3))
    }
}
