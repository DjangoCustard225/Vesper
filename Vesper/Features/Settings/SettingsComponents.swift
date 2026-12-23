import SwiftUI

/// A row that opens a settings page: its name, and how it's set now.
struct SettingsRow: View {
    let title: String
    let symbol: String
    /// What it's for, where the name doesn't say.
    var detail: String? = nil
    var value: String? = nil

    var body: some View {
        LabeledContent {
            if let value { Text(value).foregroundStyle(.secondary).lineLimit(1) }
        } label: {
            // The list's own icon size and spacing. White even in the iPad list, whose tint is grey.
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.white)
                    if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
                }
            } icon: {
                Image(systemName: symbol).foregroundStyle(.white)
            }
        }
    }
}

/// A switch, with a few words underneath where its name doesn't say enough.
struct SettingsToggle: View {
    let title: String
    let detail: String?
    @Binding var isOn: Bool

    init(_ title: String, detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary) }
            }
        }
    }
}

/// The tile at the top of a settings page, and in place of an add-on's missing logo. Rows in a list use
/// plain symbols instead.
struct SettingsIcon: View {
    let symbol: String
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.52, weight: .medium))
            .symbolRenderingMode(.monochrome).foregroundStyle(.white).frame(width: size, height: size)
            .background(Color(white: 0.32).gradient, in: .rect(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// The top of a service's page: what it's for, and whether it's connected.
struct SettingsIntro: View {
    let title: String
    let text: String
    let symbol: String
    /// Such as "Connected", or nil where there is nothing to connect.
    var status: String? = nil
    /// Nil while it is still connecting.
    var isConnected: Bool? = nil

    var body: some View {
        Section {
            VStack(spacing: 10) {
                SettingsIcon(symbol: symbol, size: 60)
                Text(title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(text).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let status {
                    Label(status, systemImage: statusSymbol).font(.footnote.weight(.semibold))
                        .foregroundStyle(statusColor)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.white.opacity(0.08), in: .capsule)
                }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 10)
        }
    }

    private var statusSymbol: String {
        switch isConnected {
        case true?: "checkmark.circle.fill"
        case false?: "xmark.circle.fill"
        case nil: "ellipsis.circle"
        }
    }

    private var statusColor: Color {
        switch isConnected {
        case true?: .green
        case false?: .red
        case nil: .secondary
        }
    }
}
