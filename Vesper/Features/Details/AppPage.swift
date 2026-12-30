import SwiftUI
import VesperCore

/// A page that something other than a link opens, such as the player once it has closed.
enum AppPage: Hashable {
    case title(MediaItem)
    case person(PersonReference)

    @MainActor @ViewBuilder var view: some View {
        switch self {
        case .title(let item): DetailView(item: item)
        case .person(let person): PersonView(person: person)
        }
    }
}
