// EscapeAwareTextField — a plain single-line field that owns ⎋ (and, when asked, ↑ ↓) while it is focused, for
// containers that must react to one ⎋ (the ⌘K palette, the sidebar search and inline rename, and every
// `TextFieldControl` inside a container that sets `.escapeAction`). On Catalyst a focused SwiftUI `TextField` is a
// `UITextField` whose text system consumes the first ⎋ to end editing, so neither `onKeyPress(.escape)` nor a
// `.cancelAction` shortcut sees it; this field is a `UITextField` subclass with priority key commands (as
// `SQLTextView` claims ⎋ for its popover) that stand down while IME text is being composed. ↩ goes through
// `textFieldShouldReturn` so a composition commits first. `focused` mirrors first-responder status both ways (a
// representable cannot take part in `@FocusState`). `bordered` draws the system rounded bezel (the look of
// `.textFieldStyle(.roundedBorder)`); `isSecure` masks the text like a `SecureField` (write-only: the field never
// logs or echoes it, and UIKit reports only bullets to accessibility). Plain macOS (`swift build`) gets a SwiftUI
// `TextField` / `SecureField`. A container may also take Space (`onSpace`, asked per press, which says whether it
// took it; otherwise the space is typed) and ← → (`claimsHorizontal` asked per press, `onHorizontal` acting; a press
// the container does not claim moves the caret as usual): the device picker ticks and opens groups with them (D-88).

import SwiftUI

/// A key the field can claim from the text system.
enum FieldKey: CaseIterable, Sendable {
    case escape, upArrow, downArrow, returnKey, leftArrow, rightArrow
}

/// What a claimed key does in the field's container.
enum FieldKeyAction: Equatable, Sendable {
    case dismiss
    case move(Int)
    case submit
    /// ← (-1) or → (+1), only when the container claims the press.
    case horizontal(Int)

    /// The action for `key`, or nil while IME text is being composed (the text system finishes or cancels the
    /// composition first; the next press acts).
    static func action(for key: FieldKey, composing: Bool) -> FieldKeyAction? {
        guard !composing else { return nil }
        return switch key {
        case .escape: .dismiss
        case .upArrow: .move(-1)
        case .downArrow: .move(1)
        case .returnKey: .submit
        case .leftArrow: .horizontal(-1)
        case .rightArrow: .horizontal(1)
        }
    }

    /// The keys the field takes as priority key commands: ⎋ always, ↑ ↓ only when the container moves a
    /// selection, ← → only while the container claims them (`claimsHorizontal`, asked per press), none while
    /// composing. ↩ is never a key command (it arrives through the delegate).
    static func claimedKeys(
        handlesMove: Bool, composing: Bool, claimsHorizontal: (Int) -> Bool = { _ in false }
    ) -> [FieldKey] {
        FieldKey.allCases.filter { key in
            guard action(for: key, composing: composing) != nil else { return false }
            return switch key {
            case .escape: true
            case .upArrow, .downArrow: handlesMove
            case .leftArrow: claimsHorizontal(-1)
            case .rightArrow: claimsHorizontal(1)
            case .returnKey: false
            }
        }
    }

    /// Whether a text change is a Space press the container may take: one typed space, outside a composition.
    static func isSpacePress(replacement: String, composing: Bool) -> Bool {
        !composing && replacement == " "
    }
}

/// What ⎋ does in a search field: a press with text clears it, a press on an empty field leaves the field.
enum SearchFieldEscape: Equatable, Sendable {
    case clear, leave

    static func action(for text: String) -> Self {
        text.isEmpty ? .leave : .clear
    }
}

extension EnvironmentValues {
    /// What ⎋ in a `FieldTextInput` (so every `TextFieldControl`) does. A sheet or popover sets it to its Cancel
    /// with `.escapeAction { … }`; while it is set the field is an `EscapeAwareTextField`, so one ⎋ cancels even
    /// with the field focused. Unset, the field stays a SwiftUI `TextField` and ⎋ only leaves it.
    @Entry var escapeAction: (@MainActor () -> Void)?

    /// What ↩ in an escape-aware single-line field does when the field has no ↩ of its own: a sheet sets it to its
    /// default action with `.submitAction { … }` (the `UITextField` takes ↩ through its delegate, so the sheet's
    /// `.defaultAction` shortcut cannot be relied on to see it). The action must ignore a press it cannot honour
    /// (disabled, already working): the shortcut may fire for the same press too.
    @Entry var submitAction: (@MainActor () -> Void)?
}

/// Which ↩ action an escape-aware field runs: its own, else the container's, else nothing.
enum FieldSubmit {
    static func resolve(
        own: (@MainActor () -> Void)?,
        container: (@MainActor () -> Void)?
    ) -> (@MainActor () -> Void)? {
        own ?? container
    }
}

extension View {
    /// Routes ⎋ from the single-line fields inside this view to `action` (normally the container's Cancel).
    func escapeAction(_ action: @escaping @MainActor () -> Void) -> some View {
        environment(\.escapeAction, action)
    }

    /// Routes ↩ from the escape-aware single-line fields inside this view to `action` (normally the container's
    /// default action); fields with their own ↩ keep it.
    func submitAction(_ action: (@MainActor () -> Void)?) -> some View {
        environment(\.submitAction, action)
    }
}

#if canImport(UIKit)
    import UIKit

    struct EscapeAwareTextField: UIViewRepresentable {
        let placeholder: String
        @Binding var text: String
        var fontSize: CGFloat = DesignTokens.Typography.fsMD
        var fontWeight: Font.Weight = DesignTokens.Typography.weightRegular
        var monospaced = false
        var alignment: TextAlignment = .leading
        /// The system rounded bezel (`.roundedBorder`) instead of no border on a clear background.
        var bordered = false
        /// Masked entry, as a `SecureField`.
        var isSecure = false
        /// The VoiceOver label; the placeholder when nil.
        var accessibilityName: String?
        /// Two-way: first-responder changes write it, and setting it focuses or unfocuses the field.
        var focused: Binding<Bool>?
        /// Becomes first responder once, when the field enters a window.
        var focusOnAppear = false
        var onEscape: () -> Void
        var onMove: ((Int) -> Void)?
        var onSubmit: () -> Void = {}
        /// Space: returns whether the container took it (else it is typed).
        var onSpace: (() -> Bool)?
        /// Whether the container takes ← (-1) or → (+1) now; unclaimed, the caret moves.
        var claimsHorizontal: ((Int) -> Bool)?
        var onHorizontal: ((Int) -> Void)?

        func makeUIView(context _: Context) -> EscapeAwareUITextField {
            let field = EscapeAwareUITextField()
            if bordered {
                field.borderStyle = .roundedRect
            } else {
                field.borderStyle = .none
                field.backgroundColor = .clear
            }
            field.isSecureTextEntry = isSecure
            field.font = Self.font(size: fontSize, weight: fontWeight, monospaced: monospaced)
            field.textAlignment = Self.textAlignment(alignment)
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
            }
            field.accessibilityLabel = accessibilityName ?? placeholder
            field.onTextChange = { text = $0 }
            field.onFocusChange = { isFocused in
                if let focused, focused.wrappedValue != isFocused {
                    focused.wrappedValue = isFocused
                }
            }
            field.onAction = { action in
                switch action {
                case .dismiss: onEscape()
                case let .move(delta): onMove?(delta)
                case .submit: onSubmit()
                case let .horizontal(delta): onHorizontal?(delta)
                }
            }
            field.onSpace = onSpace
            field.claimsHorizontal = claimsHorizontal ?? { _ in false }
            field.handlesMove = onMove != nil
            field.desiredFocus = focused?.wrappedValue
            field.applyDesiredFocusSoon()
        }

        func sizeThatFits(_ proposal: ProposedViewSize, uiView: EscapeAwareUITextField, context _: Context) -> CGSize? {
            let natural = uiView.intrinsicContentSize
            return CGSize(width: proposal.width ?? natural.width, height: natural.height)
        }

        static func font(size: CGFloat, weight: Font.Weight, monospaced: Bool) -> UIFont {
            let uiWeight: UIFont.Weight = switch weight {
            case .medium: .medium
            case .semibold: .semibold
            case .bold: .bold
            default: .regular
            }
            return monospaced
                ? UIFont.monospacedSystemFont(ofSize: size, weight: uiWeight)
                : UIFont.systemFont(ofSize: size, weight: uiWeight)
        }

        static func textAlignment(_ alignment: TextAlignment) -> NSTextAlignment {
            switch alignment {
            case .leading: .natural
            case .center: .center
            case .trailing: .right
            }
        }
    }

    final class EscapeAwareUITextField: UITextField, UITextFieldDelegate {
        var onTextChange: (String) -> Void = { _ in }
        var onFocusChange: (Bool) -> Void = { _ in }
        var onAction: (FieldKeyAction) -> Void = { _ in }
        var onSpace: (() -> Bool)?
        var claimsHorizontal: (Int) -> Bool = { _ in false }
        var handlesMove = false
        var focusOnAppear = false
        /// The `focused` binding's value (nil without a binding), applied after the SwiftUI update that set it.
        var desiredFocus: Bool?
        private var didAutofocus = false
        private var focusPending = false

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
            guard window != nil else { return }
            if focusOnAppear, !didAutofocus {
                didAutofocus = true
                Task { @MainActor [weak self] in
                    self?.becomeFirstResponder()
                }
            }
            applyDesiredFocusSoon()
        }

        // MARK: Focus

        /// Becomes or resigns first responder to match `desiredFocus`, on the next main-actor turn (never inside
        /// the SwiftUI update that asked for it); re-reads the wish then, so only the latest one counts.
        func applyDesiredFocusSoon() {
            guard let desiredFocus, desiredFocus != isFirstResponder, window != nil, !focusPending else { return }
            focusPending = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                focusPending = false
                guard window != nil, let wish = self.desiredFocus, wish != isFirstResponder else { return }
                if wish {
                    becomeFirstResponder()
                } else {
                    resignFirstResponder()
                }
            }
        }

        func textFieldDidBeginEditing(_: UITextField) {
            onFocusChange(true)
        }

        func textFieldDidEndEditing(_: UITextField) {
            onFocusChange(false)
        }

        // MARK: Keys

        private var composing: Bool {
            markedTextRange != nil
        }

        override var keyCommands: [UIKeyCommand]? {
            let claimed = FieldKeyAction.claimedKeys(
                handlesMove: handlesMove, composing: composing, claimsHorizontal: claimsHorizontal
            )
            let own = claimed.compactMap { key in
                switch key {
                case .escape: Self.command(UIKeyCommand.inputEscape, #selector(escapeKey))
                case .upArrow: Self.command(UIKeyCommand.inputUpArrow, #selector(upKey))
                case .downArrow: Self.command(UIKeyCommand.inputDownArrow, #selector(downKey))
                case .leftArrow: Self.command(UIKeyCommand.inputLeftArrow, #selector(leftKey))
                case .rightArrow: Self.command(UIKeyCommand.inputRightArrow, #selector(rightKey))
                case .returnKey: nil
                }
            }
            return (super.keyCommands ?? []) + own
        }

        /// ← → are taken only while the container claims them at the moment of the press; otherwise the key
        /// command does not apply and the text system moves the caret.
        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            if action == #selector(leftKey) {
                return !composing && claimsHorizontal(-1)
            }
            if action == #selector(rightKey) {
                return !composing && claimsHorizontal(1)
            }
            return super.canPerformAction(action, withSender: sender)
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

        @objc private func leftKey() {
            perform(.leftArrow)
        }

        @objc private func rightKey() {
            perform(.rightArrow)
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

        /// Space goes to the container first (the device picker ticks with it); a space it does not take is typed.
        func textField(
            _: UITextField, shouldChangeCharactersIn _: NSRange, replacementString string: String
        ) -> Bool {
            guard FieldKeyAction.isSpacePress(replacement: string, composing: composing), let onSpace else {
                return true
            }
            return !onSpace()
        }
    }
#else
    struct EscapeAwareTextField: View {
        let placeholder: String
        @Binding var text: String
        var fontSize: CGFloat = DesignTokens.Typography.fsMD
        var fontWeight: Font.Weight = DesignTokens.Typography.weightRegular
        var monospaced = false
        var alignment: TextAlignment = .leading
        var bordered = false
        var isSecure = false
        var accessibilityName: String?
        var focused: Binding<Bool>?
        var focusOnAppear = false
        var onEscape: () -> Void
        var onMove: ((Int) -> Void)?
        var onSubmit: () -> Void = {}
        var onSpace: (() -> Bool)?
        var claimsHorizontal: ((Int) -> Bool)?
        var onHorizontal: ((Int) -> Void)?

        @FocusState private var isFocused: Bool

        @ViewBuilder private var entry: some View {
            if isSecure {
                SecureField(placeholder, text: $text)
            } else {
                TextField(placeholder, text: $text)
            }
        }

        @ViewBuilder private var input: some View {
            if bordered {
                entry.textFieldStyle(.roundedBorder)
            } else {
                entry.textFieldStyle(.plain)
            }
        }

        var body: some View {
            input
                .font(monospaced ? DesignTokens.Typography.mono(fontSize) : DesignTokens.Typography.ui(
                    fontSize, weight: fontWeight
                ))
                .multilineTextAlignment(alignment)
                .accessibilityLabel(accessibilityName ?? placeholder)
                .focused($isFocused)
                .onAppear { isFocused = focusOnAppear || focused?.wrappedValue == true }
                .onChange(of: isFocused) { _, new in
                    if let focused, focused.wrappedValue != new {
                        focused.wrappedValue = new
                    }
                }
                .onChange(of: focused?.wrappedValue) { _, new in
                    if let new, new != isFocused {
                        isFocused = new
                    }
                }
                .onSubmit(onSubmit)
                .onKeyPress(.escape) {
                    onEscape()
                    return .handled
                }
                .onKeyPress(.upArrow) { move(-1) }
                .onKeyPress(.downArrow) { move(1) }
                .onKeyPress(.leftArrow) { horizontal(-1) }
                .onKeyPress(.rightArrow) { horizontal(1) }
                .onKeyPress(.space) { onSpace?() == true ? .handled : .ignored }
        }

        private func horizontal(_ delta: Int) -> KeyPress.Result {
            guard claimsHorizontal?(delta) == true else { return .ignored }
            onHorizontal?(delta)
            return .handled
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
