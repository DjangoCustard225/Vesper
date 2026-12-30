import SwiftUI
import VesperCore

/// The welcome page: the app's name over a wall of what's popular, and the two ways to begin.
struct SetupWelcome: View {
    let start: () -> Void
    let restore: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: "sparkles.tv").font(.system(size: 60, weight: .light))
                .accessibilityHidden(true)
            Text("Vesper").font(.system(size: 44, weight: .bold))
            Text("Movies and shows from your own sources, all in one place.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 32).padding(.bottom, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 4) {
                SetupButton(title: "Get Started", action: start)
                Button("Restore a Backup", action: restore)
                    .font(.headline).frame(minHeight: Design.minimumHitTarget).padding(.bottom, 8)
            }
        }
        .background { PosterWall() }
        .background(Design.background)
        .toolbar(.hidden, for: .navigationBar)
    }
}

/// Posters drifting slowly behind the welcome. Purely decoration, so without a connection or a TMDB
/// key the page is simply black.
private struct PosterWall: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var posters: [String] = []
    @State private var drifting = false

    var body: some View {
        GeometryReader { geometry in
            let columns = max(3, Int((geometry.size.width / 130).rounded(.up)))
            let spacing: CGFloat = 10
            let width = (geometry.size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns)
            let rows = Int((geometry.size.height / (width * 1.5)).rounded(.up)) + 1
            if !posters.isEmpty {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(0..<columns, id: \.self) { column in
                        VStack(spacing: spacing) {
                            ForEach(0..<rows, id: \.self) { row in
                                Artwork(url: posters[(column + row * columns) % posters.count])
                                    .frame(width: width, height: width * 1.5)
                                    .clipShape(.rect(cornerRadius: Design.posterCornerRadius))
                            }
                        }
                        .offset(y: (column.isMultiple(of: 2) ? -70 : -20) + (drifting ? driftOf(column) : 0))
                    }
                }
                .transition(.opacity)
            }
        }
        .overlay {
            LinearGradient(
                stops: [
                    .init(color: Design.background.opacity(0.35), location: 0),
                    .init(color: Design.background.opacity(0.55), location: 0.35),
                    .init(color: Design.background.opacity(0.95), location: 0.62),
                    .init(color: Design.background, location: 0.75),
                ], startPoint: .top, endPoint: .bottom)
        }
        .clipped().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
        .task {
            guard posters.isEmpty, let page = try? await store.tmdbCatalog(.popularMovies) else { return }
            withAnimation(reduceMotion ? nil : .easeIn(duration: 0.8)) {
                posters = page.items.compactMap(\.poster)
            }
            guard !reduceMotion, !PowerSaving.shared.isOn else { return }
            withAnimation(.easeInOut(duration: 24).repeatForever(autoreverses: true)) { drifting = true }
        }
    }

    private func driftOf(_ column: Int) -> CGFloat { column.isMultiple(of: 2) ? 50 : -50 }
}
