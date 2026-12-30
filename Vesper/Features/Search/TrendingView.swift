import SwiftUI
import VesperCore

/// Today's ten most popular titles as large ranked cards, behind the search page's first tile.
struct TrendingView: View {
    @Environment(AppStore.self) private var store
    let model: SearchHomeModel
    @Environment(\.horizontalSizeClass) private var sizeClass

    /// Two even columns on a wide window, so ten titles never leave one alone on the last row.
    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 16), count: sizeClass == .regular ? 2 : 1)
    }

    private var showsFailure: Bool { model.failed && !model.loadingTrending }

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 16) {
                if model.trending.isEmpty, !showsFailure {
                    ForEach(0..<4, id: \.self) { _ in
                        Rectangle().fill(Design.skeleton).modifier(TrendingCardFrame()).skeletonPulse()
                    }
                }
                ForEach(Array(model.trending.enumerated()), id: \.element.key) { index, item in
                    NavigationLink {
                        TitlePage(item: item)
                    } label: {
                        TrendingCard(item: item, rank: index + 1)
                    }
                    .buttonStyle(.menuCard).pointerLift()
                    .modifier(MediaContextMenu(item: item))
                }
            }
            .padding(20).frame(maxWidth: .infinity)
            if showsFailure {
                ContentUnavailableView {
                    Label("Trending isn’t available right now", systemImage: "wifi.slash")
                } actions: {
                    Button("Try Again") { Task { await model.loadTrending(from: store) } }
                        .buttonStyle(.glass)
                }
            }
        }
        // Asked again once the network is back after failing.
        .task(id: model.failed ? NetworkRecovery.shared.revision : 0) {
            await model.loadTrending(from: store)
        }
        .measuresScrolling("Trending")
        .appBackground().navigationTitle("Trending Today")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// The shape every trending card shares, also while the titles load.
private struct TrendingCardFrame: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    func body(content: Content) -> some View {
        Color.clear.aspectRatio(1.6, contentMode: .fit)
            .overlay { content }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.5) }
            .contentShape(shape)
    }
}

private struct TrendingCard: View {
    @Environment(AppStore.self) private var store
    let item: MediaItem
    let rank: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var prepared: CardPresentation?

    init(item: MediaItem, rank: Int) {
        self.item = item
        self.rank = rank
        _prepared = State(initialValue: CardPresentation.last(for: item))
    }

    private var presentation: HeroPresentation? { prepared?.presentation }

    /// "Movie · 2026 · Adventure"
    private var facts: String {
        let genres = presentation?.media.genres?.first
        let year = item.releaseInfo.map { String($0.prefix { $0.isNumber }) }
        return [item.typeLabel, year, genres].compactMap { $0 }.filter { !$0.isEmpty }
            .joined(separator: " · ")
    }

    var body: some View {
        // Laid out from the card, not the picture, which is wider than the card and cropped by it.
        Color.clear.overlay {
            // The title is laid over the art, so the art changes to one without a printed title once
            // it's ready, keeping the first until then.
            Artwork(
                url: presentation?.textlessBackdropURL ?? item.background ?? item.poster,
                retainsPreviousImage: true
            )
        }
        .overlay {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.35), .init(color: .black.opacity(0.5), location: 0.65),
                    .init(color: .black.opacity(0.9), location: 1),
                ], startPoint: .top, endPoint: .bottom)
        }
        .overlay(alignment: .bottomLeading) {
            HStack(alignment: .bottom, spacing: 14) {
                Text(rank.formatted())
                    .font(.system(size: 84, weight: .black, design: .rounded)).kerning(-4)
                    .foregroundStyle(
                        LinearGradient(
                            colors: [.white, .white.opacity(0.45)], startPoint: .top, endPoint: .bottom)
                    )
                    // The numeral's own box has room under it, which would lift it off the baseline.
                    .padding(.bottom, -14).fixedSize()
                VStack(alignment: .leading, spacing: 8) {
                    title
                    Text(facts).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.8))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .padding(.horizontal, 18).padding(.bottom, 16)
        }
        .modifier(TrendingCardFrame())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Number \(rank), \(item.name)").accessibilityValue(facts)
        .task(id: CardPresentation.request(for: item, store: store)) {
            guard let next = await CardPresentation.next(after: prepared, for: item, store: store) else {
                return
            }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { prepared = next }
        }
    }

    @ViewBuilder private var title: some View {
        if let image = presentation?.titleImage {
            image.resizable().scaledToFit().frame(maxWidth: 220, maxHeight: 74, alignment: .bottomLeading)
                .bakedShadow(color: .black.opacity(0.4), radius: 4, y: 2)
        } else {
            Text(item.name).font(.title2.weight(.heavy)).lineLimit(2).minimumScaleFactor(0.7)
                .multilineTextAlignment(.leading).foregroundStyle(.white)
                .bakedShadow(color: .black.opacity(0.65), radius: 6, y: 2)
        }
    }
}
