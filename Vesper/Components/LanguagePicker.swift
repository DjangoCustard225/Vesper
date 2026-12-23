import SwiftUI

struct LanguagePicker: View {
    private let title: LocalizedStringKey
    /// The choice for no language, saved as an empty code. Left out when one is required.
    private let none: LocalizedStringKey?
    @Binding private var selection: String

    private static let languages = [
        "en", "ar", "fa", "es", "fr", "de", "it", "pt", "ru", "hi", "ja", "ko", "zh", "tr", "nl", "pl", "sv",
        "da", "fi", "no", "el", "he", "id", "ms", "th", "vi", "uk", "ro", "hu", "cs",
    ]

    init(_ title: LocalizedStringKey, selection: Binding<String>, none: LocalizedStringKey? = nil) {
        self.title = title
        self.none = none
        _selection = selection
    }

    /// A language's name in the reader's own language, or nil for none.
    static func name(_ code: String) -> String? {
        code.isEmpty ? nil : Locale.current.localizedString(forLanguageCode: code) ?? code
    }

    /// Listed by name, as the reader sees them, not by code.
    private var options: [(code: String, name: String)] {
        Set(Self.languages + [selection]).subtracting([""]).map { code in
            (code, Self.name(code) ?? code)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        Picker(title, selection: $selection) {
            if let none { Text(none).tag("") }
            ForEach(options, id: \.code) { Text($0.name).tag($0.code) }
        }
    }
}
