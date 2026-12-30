import SwiftUI
import UsenetEngine
import VesperCore

/// Fills the screen while a Usenet source is made ready to play.
struct UsenetPreparationView: View {
    let title: String
    let subtitle: String?
    let poster: String?
    let backdrop: String?
    var stage: UsenetPreparationStage
    var cancel: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var status: String {
        switch stage {
        case .preparing: "Preparing source…"
        case .fetchingNZB: "Fetching release…"
        case .readingNZB: "Reading release…"
        case .checkingFiles: "Checking video files…"
        case .openingVideo: "Opening video…"
        }
    }

    var body: some View {
        GeometryReader { geometry in
            let landscape = geometry.size.width > geometry.size.height
            let layout =
                landscape ? AnyLayout(HStackLayout(spacing: 36)) : AnyLayout(VStackLayout(spacing: 24))
            ScrollView {
                layout {
                    posterImage(height: min(420, max(180, geometry.size.height - 48)))
                    details
                }
                .padding(24).frame(maxWidth: 960).frame(maxWidth: .infinity)
                .frame(minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize, axes: .vertical)
        }
        .background { backdropImage }
        .foregroundStyle(.white).tint(.white).preferredColorScheme(.dark)
        .accessibilityAddTraits(.isModal).accessibilityAction(.escape, cancel)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: stage)
    }

    @ViewBuilder private func posterImage(height: CGFloat) -> some View {
        if let poster, let url = try? AddonURL.http(poster) {
            CachedArtworkImage(
                url: url, decodeSize: ArtworkDecodeSize(width: 720, height: 1080, scale: 1), fadesIn: true
            ) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Color.white.opacity(0.06)
                }
            }
            .frame(width: height * 2 / 3, height: height)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.15)) }
            .shadow(color: .black.opacity(0.3), radius: 24, y: 12)
            .accessibilityHidden(true)
        }
    }

    private var details: some View {
        VStack(spacing: 22) {
            VStack(spacing: 8) {
                Text(title).font(.title.weight(.semibold)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).lineLimit(3)
                }
            }
            HStack(spacing: 10) {
                ProgressView().controlSize(.small).accessibilityHidden(true)
                Text(status).font(.subheadline.weight(.medium))
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .glassEffect(.regular, in: .capsule)
            .accessibilityElement(children: .combine)
            Button("Cancel", action: cancel)
                .font(.body.weight(.medium)).padding(.horizontal, 24).frame(minHeight: 44)
                .buttonStyle(.glass).buttonBorderShape(.capsule)
        }
        .frame(maxWidth: 340)
    }

    private var backdropImage: some View {
        GeometryReader { geometry in
            ZStack {
                Color.black
                // Pre-blurred bitmap: a live blur would re-render with every progress update.
                BlurredArtwork(url: (backdrop ?? poster).flatMap { try? AddonURL.http($0) }, amount: 0.03)
                    .frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    .overlay(.black.opacity(0.5))
                LinearGradient(
                    colors: [.black.opacity(0.1), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
