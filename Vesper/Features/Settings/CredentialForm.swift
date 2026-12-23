import SwiftUI
import UIKit

/// One save-and-verify attempt at a time for a credentials page. Editing a field or leaving the page
/// cancels the attempt, and only the attempt still current reports success or an error.
@MainActor @Observable
final class CredentialVerifier {
    private(set) var verifying = false
    /// The last attempt was turned down, until something is changed.
    private(set) var failed = false
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var attempt = UUID()

    /// Runs `save`. On success it plays the success haptic and calls `done`.
    func run(_ save: @escaping @MainActor () async throws -> Void, done: @escaping @MainActor () -> Void) {
        guard !verifying else { return }
        let id = UUID()
        attempt = id
        verifying = true
        failed = false
        task = Task {
            defer {
                if attempt == id {
                    verifying = false
                    task = nil
                }
            }
            do {
                try await save()
                guard !Task.isCancelled, attempt == id else { return }
                Haptics.play(.success)
                done()
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled, attempt == id else { return }
                failed = true
                NoticePill.error(error.localizedDescription)
            }
        }
    }

    /// Stops the attempt in progress, if any.
    func cancel() {
        attempt = UUID()
        task?.cancel()
        task = nil
        verifying = false
    }

    /// A field changed: stop verifying the old value and forget its failure.
    func reset() {
        cancel()
        failed = false
    }
}

/// A plain text field with its own caret colour and a width that always fills its row.
struct CredentialTextField: UIViewRepresentable {
    let prompt: String
    @Binding var text: String
    var accessibilityLabel: String?
    var onReturn: (() -> Void)? = nil

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.keyboardType = .asciiCapable
        field.clearButtonMode = .whileEditing
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.spellCheckingType = .no
        field.smartDashesType = .no
        field.smartQuotesType = .no
        field.textContentType = .none
        field.returnKeyType = .done
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.placeholder = prompt
        field.accessibilityLabel = accessibilityLabel
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        // Set the caret colour outright: SwiftUI's tint does not always reach a UIKit field.
        field.tintColor = .label
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.text = text
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.text = $text
        context.coordinator.onReturn = onReturn
        if field.text != text { field.text = text }
    }

    /// Fill the row's width; without this a UIKit field can be laid out with no width at all,
    /// hiding its text and caret.
    func sizeThatFits(_ proposal: ProposedViewSize, uiView field: UITextField, context: Context)
        -> CGSize?
    {
        let height = max(field.intrinsicContentSize.height, 22)
        return CGSize(width: proposal.width ?? field.intrinsicContentSize.width, height: height)
    }

    func makeCoordinator() -> Coordinator { Coordinator(text: $text, onReturn: onReturn) }

    final class Coordinator: NSObject, UITextFieldDelegate {
        var text: Binding<String>
        var onReturn: (() -> Void)?
        init(text: Binding<String>, onReturn: (() -> Void)?) {
            self.text = text
            self.onReturn = onReturn
        }

        @objc func changed(_ field: UITextField) { text.wrappedValue = field.text ?? "" }
        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            field.resignFirstResponder()
            onReturn?()
            return true
        }
    }
}
