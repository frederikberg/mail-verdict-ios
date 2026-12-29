import MailVerdictKit
import SwiftUI
import UIKit

/// Where the composer's cursor can be sent: Next and Return go down this list.
enum ComposerFocus: Equatable {
    case recipients(ComposeRecipientField)
    case subject
    case body
}

/// The bar over the keyboard of the composer's one-line fields: attach a file, and put the keyboard
/// away. The body's own bar has the same two at the same places, beside its formatting.
@MainActor
enum ComposerAccessoryBar {
    static func make(for field: UITextField, onAttach: @escaping (ComposerAttachSource) -> Void) -> UIToolbar {
        let bar = UIToolbar(frame: CGRect(x: 0, y: 0, width: 0, height: 44))
        bar.items = [
            attach(onAttach), UIBarButtonItem(systemItem: .flexibleSpace),
            hide { [weak field] in field?.resignFirstResponder() },
        ]
        bar.sizeToFit()
        return bar
    }

    static func attach(_ onAttach: @escaping (ComposerAttachSource) -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(
            image: UIImage(systemName: MVSymbols.attach),
            menu: UIMenu(children: [
                UIAction(title: "Photo Library", image: UIImage(systemName: "photo.on.rectangle")) { _ in
                    onAttach(.photos)
                },
                UIAction(title: "Choose File", image: UIImage(systemName: "folder")) { _ in onAttach(.files) },
            ]))
        item.accessibilityLabel = "Attach"
        return item
    }

    static func hide(_ action: @escaping () -> Void) -> UIBarButtonItem {
        let item = UIBarButtonItem(
            primaryAction: UIAction(image: UIImage(systemName: "keyboard.chevron.compact.down")) { _ in action() })
        item.accessibilityLabel = "Hide Keyboard"
        return item
    }
}

/// The subject line. A `UITextField`, so it carries the same bar as the fields around it.
struct ComposerSubjectField: UIViewRepresentable {
    @Binding var text: String
    @Binding var focus: ComposerFocus?
    let onAttach: (ComposerAttachSource) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    func makeUIView(context: Context) -> UITextField {
        let field = UITextField()
        field.returnKeyType = .next
        field.font = UIFont.preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.accessibilityLabel = "Subject"
        field.accessibilityIdentifier = "composer-subject"
        field.delegate = context.coordinator
        field.addTarget(context.coordinator, action: #selector(Coordinator.changed(_:)), for: .editingChanged)
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.inputAccessoryView = ComposerAccessoryBar.make(for: field) { [coordinator = context.coordinator] in
            coordinator.parent.onAttach($0)
        }
        return field
    }

    func updateUIView(_ field: UITextField, context: Context) {
        context.coordinator.parent = self
        if field.text != text { field.text = text }
        ComposerFocus.take(.subject, from: $focus, with: field)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextField, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 200, height: uiView.intrinsicContentSize.height)
    }

    @MainActor
    final class Coordinator: NSObject, UITextFieldDelegate {
        var parent: ComposerSubjectField

        init(parent: ComposerSubjectField) {
            self.parent = parent
        }

        @objc func changed(_ field: UITextField) {
            parent.text = field.text ?? ""
        }

        func textFieldShouldReturn(_ field: UITextField) -> Bool {
            parent.focus = .body
            return false
        }
    }
}

extension ComposerFocus {
    /// Gives `view` the keyboard when it was asked for, once. Deferred a turn, since this is called while
    /// SwiftUI updates its views.
    @MainActor
    static func take(_ mine: ComposerFocus, from request: Binding<ComposerFocus?>, with view: UIView) {
        guard request.wrappedValue == mine else { return }
        DispatchQueue.main.async { [weak view] in
            guard request.wrappedValue == mine else { return }
            request.wrappedValue = nil
            view?.becomeFirstResponder()
        }
    }
}
