import SwiftUI

/// All / Movies / Shows, drawn as the system segmented control on a slim Liquid Glass bar.
struct MediaTypePicker: View {
    @Binding var selection: String

    var body: some View {
        Picker("Content type", selection: $selection) {
            Text("All").tag("all")
            Text("Movies").tag("movie")
            Text("Shows").tag("series")
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 420)
        // The control's own bar is a thin tint, which posters scrolling under it show through. Darkened,
        // so the choices can be read over a white one.
        .glassEffect(.regular.tint(.black.opacity(0.45)), in: .capsule)
        .frame(minHeight: Design.minimumHitTarget)
    }
}
