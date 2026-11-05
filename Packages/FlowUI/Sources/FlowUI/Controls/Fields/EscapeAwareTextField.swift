// EscapeAwareTextField — a plain single-line field that owns ⎋ (and, when asked, ↑ ↓) while it is focused, for
// containers that must close on one ⎋ (the ⌘K palette). On Catalyst a focused SwiftUI `TextField` is a
// `UITextField` whose text system consumes the first ⎋ to end editing, so neither `onKeyPress(.escape)` nor a
// `.cancelAction` shortcut sees it; this field is a `UITextField` subclass with priority key commands (as
// `SQLTextView` claims ⎋ for its popover) that stand down while IME text is being composed. ↩ goes through
// `textFieldShouldReturn` so a composition commits first. Plain macOS (`swift build`) gets a SwiftUI `TextField`.

import SwiftUI

/// A key the field can claim from the text system.
enum FieldKey: CaseIterable, Sendable {
    case escape, upArrow, downArrow, returnKey
}

/// What a claimed key does in the field's container.
enum FieldKeyAction: Equatable, Sendable {
    case dismiss
    case move(Int)
    case submit

    /// The action for `key`, or nil while IME text is being composed (the text system finishes or cancels the
    /// composition first; the next press acts).
    static func action(for key: FieldKey, composing: Bool) -> FieldKeyAction? {
        guard !composing else { return nil }
        return switch key {
        case .escape: .dismiss
        case .upArrow: .move(-1)
        case .downArrow: .move(1)
        case .returnKey: .submit
        }
    }

    /// The keys the field takes as priority key commands: ⎋ always, ↑ ↓ only when the container moves a
    /// selection, none while composing. ↩ is never a key command (it arrives through the delegate).
    static func claimedKeys(handlesMove: Bool, composing: Bool) -> [FieldKey] {
        FieldKey.allCases.filter { key in
            switch key {
            case .escape: action(for: key, composing: composing) != nil
            case .upArrow, .downArrow: handlesMove && action(for: key, composing: composing) != nil
            case .returnKey: false
            }
        }
    }
}

#if canImport(UIKit)
    import UIKit

    struct EscapeAwareTextField: UIViewRepresentable {
        let placeholder: String
        @Binding var text: String
        var fontSize: CGFloat = DesignTokens.Typography.fsMD
        /// Becomes first responder when the field enters a window.
        var focusOnAppear = false
        var onEscape: () -> Void
        var onMove: ((Int) -> Void)?
        var onSubmit: () -> Void = {}

        func makeUIView(context _: Context) -> EscapeAwareUITextField {
            let field = EscapeAwareUITextField()
            field.borderStyle = .none
            field.backgroundColor = .clear
            field.font = UIFont.systemFont(ofSize: fontSize)
            field.textColor = TemplatePalette.textPrimary
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.spellCheckingType = .no
            field.smartQuotesType = .no
            field.smartDashesType = .no
            field.setContentHuggingPriority(.defaultLow, for: .horizontal)
            field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            field.focusOnAppear = focusOnAppear
            field.text = text
            return field
        }

        func updateUIView(_ field: EscapeAwareUITextField, context _: Context) {
            if field.markedTextRange == nil, field.text != text {
                field.text = text
            }
            if field.placeholder != placeholder {
                field.attributedPlaceholder = NSAttributedString(
                    string: placeholder,
                    attributes: [.foregroundColor: TemplatePalette.textTertiary]
                )
                field.accessibilityLabel = placeholder
            }
            field.onTextChange = { text = $0 }
            field.onAction = { action in
                switch action {
                case .dismiss: onEscape()
                case let .move(delta): onMove?(delta)
                case .submit: onSubmit()
                }
            }
            field.handlesMove = onMove != nil
        }
    }

    final class EscapeAwareUITextField: UITextField, UITextFieldDelegate {
        var onTextChange: (String) -> Void = { _ in }
        var onAction: (FieldKeyAction) -> Void = { _ in }
        var handlesMove = false
        var focusOnAppear = false
        private var didAutofocus = false

        override init(frame: CGRect) {
            super.init(frame: frame)
            delegate = self
            addAction(UIAction { [weak self] _ in
                guard let self else { return }
                onTextChange(text ?? "")
            }, for: .editingChanged)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("EscapeAwareUITextField is built in code")
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil, focusOnAppear, !didAutofocus else { return }
            didAutofocus = true
            Task { @MainActor [weak self] in
                self?.becomeFirstResponder()
            }
        }

        // MARK: Keys

        private var composing: Bool {
            markedTextRange != nil
        }

        override var keyCommands: [UIKeyCommand]? {
            let own = FieldKeyAction.claimedKeys(handlesMove: handlesMove, composing: composing).compactMap { key in
                switch key {
                case .escape: Self.command(UIKeyCommand.inputEscape, #selector(escapeKey))
                case .upArrow: Self.command(UIKeyCommand.inputUpArrow, #selector(upKey))
                case .downArrow: Self.command(UIKeyCommand.inputDownArrow, #selector(downKey))
                case .returnKey: nil
                }
            }
            return (super.keyCommands ?? []) + own
        }

        /// A key command that wins over the text field's own handling of the key.
        private static func command(_ input: String, _ action: Selector) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: [], action: action)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }

        @objc private func escapeKey() {
            perform(.escape)
        }

        @objc private func upKey() {
            perform(.upArrow)
        }

        @objc private func downKey() {
            perform(.downArrow)
        }

        private func perform(_ key: FieldKey) {
            if let action = FieldKeyAction.action(for: key, composing: composing) {
                onAction(action)
            }
        }

        func textFieldShouldReturn(_: UITextField) -> Bool {
            perform(.returnKey)
            return false
        }
    }
#else
    struct EscapeAwareTextField: View {
        let placeholder: String
        @Binding var text: String
        var fontSize: CGFloat = DesignTokens.Typography.fsMD
        var focusOnAppear = false
        var onEscape: () -> Void
        var onMove: ((Int) -> Void)?
        var onSubmit: () -> Void = {}

        @FocusState private var focused: Bool

        var body: some View {
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(DesignTokens.Typography.ui(fontSize))
                .focused($focused)
                .onAppear { focused = focusOnAppear }
                .onSubmit(onSubmit)
                .onKeyPress(.escape) {
                    onEscape()
                    return .handled
                }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.downArrow) { move(1) }
        }

        private func move(_ delta: Int) -> KeyPress.Result {
            guard let onMove else { return .ignored }
            onMove(delta)
            return .handled
        }
    }
#endif

#Preview("Escape-aware field") {
    @Previewable @State var text = ""
    ControlPreviewPair {
        EscapeAwareTextField(placeholder: "Search actions, Flows, devices…", text: $text, onEscape: {})
    }
}
