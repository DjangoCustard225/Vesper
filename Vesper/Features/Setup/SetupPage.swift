import SwiftUI

/// One setup page: what it's about at the top, its rows, and the way on always in the same place.
struct SetupPage<Content: View>: View {
    static var steps: Int { 3 }

    let symbol: String
    let title: String
    let message: String
    /// Which of the numbered steps this is, or nil for a page outside them.
    var progress: Int? = nil
    let button: String
    var busy = false
    var disabled = false
    let action: () -> Void
    @ViewBuilder var content: Content

    var body: some View {
        Form {
            Section {
                VStack(spacing: 12) {
                    Image(systemName: symbol).font(.system(size: 44, weight: .light))
                        .frame(height: 56).accessibilityHidden(true)
                    Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
                    Text(message).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center).frame(maxWidth: .infinity)
                .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
            content
        }
        .readableColumn().scrollContentBackground(.hidden).appBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let progress {
                ToolbarItem(placement: .principal) {
                    HStack(spacing: 6) {
                        ForEach(1...Self.steps, id: \.self) { step in
                            Capsule().fill(.white.opacity(step <= progress ? 0.9 : 0.25))
                                .frame(width: step == progress ? 22 : 8, height: 6)
                        }
                    }
                    .accessibilityElement().accessibilityLabel("Step \(progress) of \(Self.steps)")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            SetupButton(title: button, busy: busy, action: action).disabled(disabled || busy)
        }
    }
}

/// The large button at the bottom of every setup page.
struct SetupButton: View {
    let title: String
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                // The prominent button is white, and its label would otherwise be white too.
                Text(title).font(.headline).foregroundStyle(.black).opacity(busy ? 0 : 1)
                    .contentTransition(.interpolate)
                if busy { ProgressView().tint(.black) }
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent).tint(.white).controlSize(.large)
        .padding(.horizontal, 32).padding(.bottom, 16).frame(maxWidth: 560)
    }
}

/// A row for something setup can connect: its state shows as a tick once it is done.
struct SetupRow: View {
    let title: String
    let detail: String
    let symbol: String
    let done: Bool

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.white).frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundStyle(.primary)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if done {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    .accessibilityLabel("Connected")
            }
        }
        .padding(.vertical, 4).contentShape(Rectangle())
    }
}
