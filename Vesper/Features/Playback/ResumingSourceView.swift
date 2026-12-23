import SwiftUI
import VesperCore

/// Shown in place of the source list while the source used last time is found and started.
struct ResumingSourceView: View {
    let media: MediaItem
    let subtitle: String?
    let chooseAnother: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Artwork(url: media.poster).frame(width: 150, height: 225)
                .clipShape(.rect(cornerRadius: Design.posterCornerRadius)).accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(media.name).font(.title2.bold())
                if let subtitle { Text(subtitle).foregroundStyle(.secondary) }
            }
            HStack(spacing: 10) {
                ProgressView()
                Text("Resuming from your last source…").foregroundStyle(.secondary)
            }
            Button("Choose Another Source", action: chooseAnother).buttonStyle(.glass)
        }
        .multilineTextAlignment(.center).padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity).appBackground()
    }
}
