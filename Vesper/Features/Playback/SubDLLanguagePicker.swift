import SwiftUI

struct SubDLLanguagePicker: View {
    private let title: LocalizedStringKey
    @Binding private var selection: String

    private static let languages = [
        "en", "ar", "fa", "es", "fr", "de", "it", "pt", "ru", "hi", "ja", "ko", "zh", "tr", "nl", "pl", "sv",
        "da", "fi", "no", "el", "he", "id", "ms", "th", "vi", "uk", "ro", "hu", "cs",
    ]

    init(_ title: LocalizedStringKey, selection: Binding<String>) {
        self.title = title
        _selection = selection
    }

    /// Listed by name, as the reader sees them, not by code.
    private var options: [(code: String, name: String)] {
        Set(Self.languages + [selection]).map { code in
            (code, Locale.current.localizedString(forLanguageCode: code) ?? code)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Picker(title, selection: $selection) {
            ForEach(options, id: \.code) { Text($0.name).tag($0.code) }
        }
    }
}
