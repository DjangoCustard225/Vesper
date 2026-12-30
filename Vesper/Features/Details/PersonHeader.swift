import SwiftUI
import VesperCore

/// Who someone is, on a card at the top of their page: portrait, name, life dates,
/// biography and links.
struct PersonHeader: View {
    /// How far the page scrolls before the name is under the bar.
    static let nameDepth: CGFloat = 72
    nonisolated private static let portraitSize: CGFloat = 88

    let person: PersonReference
    let profile: PersonProfile?
    /// Holds the space of what is on its way, so the rows below don't jump when it arrives.
    let isLoading: Bool
    @State private var showingBiography = false
    @Environment(\.dynamicTypeSize) private var textSize
    @Environment(\.horizontalSizeClass) private var widthClass

    private static let dateStyle = Date.FormatStyle(
        date: .long, time: .omitted, timeZone: TimeZone(secondsFromGMT: 0)!)

    private var lines: [String] {
        guard let profile else { return [person.roles].compactMap { $0 } }
        var lines = [profile.knownFor ?? person.roles].compactMap { $0 }
        let age = profile.age()
        if let birth = profile.birthDate {
            let born = "Born " + birth.formatted(Self.dateStyle)
            lines.append(profile.deathDate == nil ? born + (age.map { " (age \($0))" } ?? "") : born)
        }
        if let death = profile.deathDate {
            lines.append("Died " + death.formatted(Self.dateStyle) + (age.map { " (aged \($0))" } ?? ""))
        }
        if let place = profile.placeOfBirth { lines.append(place) }
        return lines
    }

    /// Beside the photo there is room for more of the biography than under it.
    private var isWide: Bool { widthClass == .regular }
    private var biographyLines: Int { isWide ? 4 : 2 }

    var body: some View {
        let layout =
            isWide
            ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
        layout {
            identity.frame(maxWidth: isWide ? 340 : .infinity, alignment: .leading)
            VStack(alignment: .leading, spacing: 4) {
                biography
                links
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background { photoWash }
        .clipShape(Self.shape)
        .overlay { Self.shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.5) }
        .sheet(isPresented: $showingBiography) {
            AboutDescriptionView(title: person.name, description: profile?.biography ?? "")
        }
    }

    private var identity: some View {
        HStack(spacing: 14) {
            CachedArtworkImage(url: person.portraitURL, fadesIn: true) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Circle().fill(Design.surface)
                }
            }
            // A little above the middle of the photo, where faces are.
            .alignmentGuide(.top) { $0[.top] + ($0.height - Self.portraitSize) / 4 }
            .frame(width: Self.portraitSize, height: Self.portraitSize, alignment: .top)
            .clipShape(Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(person.name).font(.title3.bold())
                Group {
                    if isLoading {
                        Text("Acting")
                        Text("Born 21 September 1979")
                        Text("Town, State, Country")
                    } else {
                        ForEach(lines, id: \.self) { Text($0) }
                    }
                }
                .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                // A long birthplace shrinks a little rather than leaving one word on a line of its own.
                .lineLimit(textSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.8)
                .redacted(reason: isLoading ? .placeholder : []).accessibilityHidden(isLoading)
            }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        }
    }

    private static let shape = RoundedRectangle(cornerRadius: 24, style: .continuous)

    /// The photo's own colours, blurred once and darkened so the text stays easy to read.
    private var photoWash: some View {
        GeometryReader { geometry in
            Design.surface
            BlurredArtwork(
                url: person.portraitURL, amount: 0.2,
                wash: BlurWash(
                    aspect: geometry.size.width / max(geometry.size.height, 1), saturation: 1.5, dim: 0.5)
            )
            .frame(width: geometry.size.width, height: geometry.size.height).clipped()
            LinearGradient(
                colors: [.black.opacity(0.3), .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// The logos' touch areas are taller than the logos, which leaves the gap above and most of the card's
    /// own margin below.
    private var links: some View {
        Group {
            if isLoading {
                Color.clear.accessibilityHidden(true)
            } else {
                PersonLinksRow(person: person, links: profile?.links ?? [])
            }
        }
        .frame(maxWidth: .infinity, minHeight: 44, maxHeight: 44, alignment: .leading).padding(.bottom, -8)
    }

    @ViewBuilder private var biography: some View {
        if isLoading {
            Text("Loading the biography for this person.\nPlease wait a moment.")
                .font(.subheadline).lineLimit(biographyLines, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .redacted(reason: .placeholder).accessibilityHidden(true)
        } else if let text = profile?.biography, !text.isEmpty {
            TitleDescription(text: text, lines: biographyLines) { showingBiography = true }
        }
    }
}
