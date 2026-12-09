import AppKit
import SwiftUI

struct LauncherSearchField: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String
    var onRegisterField: ((NSTextField) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text)
    }

    func makeNSView(context: Context) -> NSTextField {
        let field = NSTextField(string: text)
        field.delegate = context.coordinator
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: 16, weight: .regular)
        field.textColor = .white
        field.lineBreakMode = .byTruncatingTail
        field.usesSingleLineMode = true
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor.white.withAlphaComponent(0.50),
                .font: NSFont.systemFont(ofSize: 16, weight: .regular)
            ]
        )
        onRegisterField?(field)
        return field
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        onRegisterField?(nsView)
        if nsView.placeholderAttributedString?.string != placeholder {
            nsView.placeholderAttributedString = NSAttributedString(
                string: placeholder,
                attributes: [
                    .foregroundColor: NSColor.white.withAlphaComponent(0.50),
                    .font: NSFont.systemFont(ofSize: 16, weight: .regular)
                ]
            )
        }
        if nsView.stringValue != text {
            // Avoid overwriting while IME has active composition
            if let editor = nsView.currentEditor() as? NSTextView, editor.hasMarkedText() {
                return
            }
            nsView.stringValue = text
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        @Binding var text: String

        init(text: Binding<String>) {
            _text = text
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            let newValue = field.stringValue
            if text != newValue {
                text = newValue
            }
        }
    }
}
