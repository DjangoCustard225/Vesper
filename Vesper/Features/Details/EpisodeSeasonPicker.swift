import SwiftUI

struct EpisodeSeasonPicker: View {
    let seasons: [Int]
    @Binding var season: Int?
    var body: some View {
        Menu {
            Picker("Season", selection: $season) {
                ForEach(seasons, id: \.self) { Text($0 == 0 ? "Specials" : "Season \($0)").tag(Optional($0)) }
            }
        } label: {
            HStack(spacing: 4) {
                Text(season.map { $0 == 0 ? "Specials" : "Season \($0)" } ?? "Season")
                    .foregroundStyle(.primary)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 17.5, weight: .bold))
                    .foregroundStyle(.gray)
            }.sectionHeading().padding(.vertical, 3).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityHint("Choose a season")
            .sensoryFeedback(.selection, trigger: season)
    }
}
