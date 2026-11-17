// TemplateTextView — the UITextView behind the template editor (DESIGN §8, §12 #16; D-14). Native editing
// (typing, ⌫, IME, selection) runs unchanged; after each edit the raw template is rebuilt from the storage
// (pill attachments carry their source), handed to `TemplateEditorState`, and the display is re-rendered only
// when the pill structure changed. Catalyst only.

#if canImport(UIKit)
    import FlowEngine
    import SwiftUI
    import UIKit

    /// The text view: pills as attachments, the typed-`{{` edit session, autocomplete keys, hover popover.
    @MainActor
    final class TemplateTextView: UITextView, UITextViewDelegate, UIGestureRecognizerDelegate {
        /// The editor model.
        var state: TemplateEditorState
        /// The autocomplete state machine the popover renders.
        let autocomplete: AutocompleteModel
        /// Whether ↩ inserts a newline (multi-line templates) or is swallowed (single-line fields).
        var isMultiline: Bool
        /// Called with the new raw template after every edit.
        var onRawChange: ((String) -> Void)?
        /// Called when focus or error state changes, so the container restyles its chrome.
        var onChromeChange: (() -> Void)?
        /// Called when the content height may have changed.
        var onContentChange: (() -> Void)?
        /// Asked on a lone ↩ (single-line, autocomplete closed, no modifier); `true` when it took the key (D-138).
        var onReturn: ((_ text: String, _ isMultiline: Bool, _ isAutocompleteOpen: Bool, _ hasModifier: Bool) -> Bool)?

        private var isRendering = false
        /// The width pills were last drawn for; long pills truncate to the line width.
        private var renderedWidth: CGFloat = 0
        let hoverView = PillHoverView()
        var autocompleteHost: UIHostingController<ReferenceAutocompleteView>?
        /// Presses the key router consumed in `pressesBegan`; their end and cancel are swallowed too.
        var consumedPresses: Set<ObjectIdentifier> = []

        init(raw: String, context: TemplateContext, isMultiline: Bool) {
            state = TemplateEditorState(raw: raw, context: context)
            autocomplete = AutocompleteModel(context: context)
            self.isMultiline = isMultiline
            super.init(frame: .zero, textContainer: nil)
            delegate = self
            font = TemplatePalette.font
            textColor = TemplatePalette.textPrimary
            backgroundColor = .clear
            isScrollEnabled = false
            textContainerInset = UIEdgeInsets(top: 4, left: 4, bottom: 4, right: 4)
            textContainer.lineFragmentPadding = 2
            autocorrectionType = .no
            autocapitalizationType = .none
            smartQuotesType = .no
            smartDashesType = .no
            smartInsertDeleteType = .no
            spellCheckingType = .no
            typingAttributes = baseAttributes

            let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
            doubleTap.numberOfTapsRequired = 2
            doubleTap.delegate = self
            addGestureRecognizer(doubleTap)
            addGestureRecognizer(UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:))))

            let traits: [UITrait] = [UITraitUserInterfaceStyle.self, UITraitDisplayScale.self]
            registerForTraitChanges(traits) { (view: TemplateTextView, _: UITraitCollection) in
                view.render(force: true)
            }
            render(force: true)
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("TemplateTextView is created in code")
        }

        private var baseAttributes: [NSAttributedString.Key: Any] {
            [.font: TemplatePalette.font, .foregroundColor: TemplatePalette.textPrimary]
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if abs(bounds.width - renderedWidth) > 0.5, !state.map.pills.isEmpty {
                render(force: true)
            }
        }

        // MARK: - External updates

        /// The binding changed from outside: replace everything, collapse, caret at the end.
        func setRaw(_ raw: String) {
            guard raw != state.raw else { return }
            state.replaceAll(with: raw)
            autocomplete.close()
            render(force: true)
        }

        func setContext(_ context: TemplateContext) {
            guard context != state.context else { return }
            state.setContext(context)
            autocomplete.context = context
            render(force: false)
        }

        /// Inserts a reference at the caret (sample-event tree, DESIGN §8).
        func insert(path: String) {
            apply(state.insertion(of: path))
        }

        var hasSyntaxError: Bool {
            state.hasSyntaxError
        }

        // MARK: - Rendering

        /// Rebuilds the attributed text when the storage no longer shows the model (a pill appeared, vanished or
        /// changed state, the edited pill opened or closed), or always with `force`; then restores the selection.
        /// Plain typing leaves the storage as UIKit edited it, so native undo and IME keep working.
        func render(force: Bool) {
            if force || !storageMatchesState() {
                isRendering = true
                attributedText = makeAttributedText()
                renderedWidth = bounds.width
                isRendering = false
            }
            let selection = state.displaySelection
            let range = NSRange(location: selection.start, length: selection.end - selection.start)
            if selectedRange != range {
                isRendering = true
                selectedRange = range
                isRendering = false
            }
            typingAttributes = typingAttributesAtCaret()
            accessibilityValue = spokenText()
            onChromeChange?()
            onContentChange?()
        }

        /// Typed text inside the open pill carries its tint, so the storage keeps matching the model.
        private func typingAttributesAtCaret() -> [NSAttributedString.Key: Any] {
            var attributes = baseAttributes
            if let run = state.map.expandedRun, state.selection.start > run.raw.start,
               state.selection.start <= run.raw.end
            {
                attributes[.backgroundColor] = TemplatePalette.accentSoft
            }
            return attributes
        }

        /// Whether the storage already shows ``state``: same characters, the same pill (source and state) at
        /// every attachment, and the open pill's tint exactly over its run.
        private func storageMatchesState() -> Bool {
            let storage = textStorage
            guard storage.string == state.displayText else { return false }
            let units = Array(state.raw.utf16)
            for run in state.map.runs {
                let range = NSRange(location: run.displayStart, length: run.displayLength)
                switch run.kind {
                case .text:
                    if tintCoverage(in: range) != 0 {
                        return false
                    }
                case .expanded:
                    if tintCoverage(in: range) != range.length {
                        return false
                    }
                case let .pill(pill):
                    guard let attachment = storage.attribute(.attachment, at: range.location, effectiveRange: nil)
                        as? PillAttachment,
                        attachment.pill.state == pill.state,
                        attachment.pill.expression == pill.expression,
                        attachment.rawSource == String(decoding: units[run.raw.start ..< run.raw.end], as: UTF16.self)
                    else { return false }
                }
            }
            return true
        }

        /// How many characters in `range` carry the open-pill tint.
        private func tintCoverage(in range: NSRange) -> Int {
            var covered = 0
            textStorage.enumerateAttribute(.backgroundColor, in: range) { value, subrange, _ in
                if value != nil {
                    covered += subrange.length
                }
            }
            return covered
        }

        private func makeAttributedText() -> NSAttributedString {
            let units = Array(state.raw.utf16)
            let text = NSMutableAttributedString()
            let maxPillWidth = max(bounds.width - textContainerInset.left - textContainerInset.right - 8, 120)
            for run in state.map.runs {
                let source = String(decoding: units[run.raw.start ..< run.raw.end], as: UTF16.self)
                switch run.kind {
                case .text:
                    text.append(NSAttributedString(string: source, attributes: baseAttributes))
                case .expanded:
                    var attributes = baseAttributes
                    attributes[.backgroundColor] = TemplatePalette.accentSoft
                    text.append(NSAttributedString(string: source, attributes: attributes))
                case let .pill(pill):
                    let attachment = PillAttachment(
                        pill: pill,
                        rawSource: source,
                        traits: traitCollection,
                        maxWidth: maxPillWidth
                    )
                    let piece = NSMutableAttributedString(attachment: attachment)
                    piece.addAttributes(baseAttributes, range: NSRange(location: 0, length: piece.length))
                    text.append(piece)
                }
            }
            return text
        }

        /// The accessibility value: text with each pill read as its expression and sample value (DESIGN §11).
        private func spokenText() -> String {
            let units = Array(state.raw.utf16)
            return state.map.runs.map { run in
                guard let pill = run.pill else {
                    return String(decoding: units[run.raw.start ..< run.raw.end], as: UTF16.self)
                }
                let info = PillSegmenter.hoverInfo(for: pill, context: state.context)
                return " \(pill.expression), \(info.valueText) "
            }.joined()
        }

        // MARK: - Storage → raw

        /// The raw template and raw selection encoded by the current storage and selection.
        private func rawFromStorage() -> (raw: String, selection: SourceRange) {
            var raw: [UInt16] = []
            var displayToRaw: [Int] = []
            let storage = textStorage
            let full = NSRange(location: 0, length: storage.length)
            let string = storage.string as NSString
            storage.enumerateAttribute(.attachment, in: full) { value, range, _ in
                let pill = value as? PillAttachment
                for offset in range.location ..< range.location + range.length {
                    displayToRaw.append(raw.count)
                    let unit = string.character(at: offset)
                    if unit == Self.attachmentUnit {
                        if let pill {
                            raw += pill.rawSource.utf16
                        }
                    } else {
                        raw.append(unit)
                    }
                }
            }
            displayToRaw.append(raw.count)
            let clamp: (Int) -> Int = { displayToRaw[min(max($0, 0), displayToRaw.count - 1)] }
            let selection = selectedRange
            return (
                String(decoding: raw, as: UTF16.self),
                SourceRange(start: clamp(selection.location), end: clamp(selection.location + selection.length))
            )
        }

        private static let attachmentUnit: unichar = 0xFFFC

        // MARK: - Edits

        /// Applies a model edit (autocomplete, insertion) and re-renders.
        func apply(_ edit: TemplateEdit) {
            state.apply(edit)
            render(force: true)
            publish()
            updateAutocomplete()
        }

        private func publish() {
            onRawChange?(state.raw)
        }

        func textView(_: UITextView, shouldChangeTextIn _: NSRange, replacementText text: String) -> Bool {
            if onReturn?(text, isMultiline, autocomplete.isOpen, ModifierKeys.isAnyModifierDown()) == true {
                return false
            }
            if !isMultiline, text.contains(where: \.isNewline) {
                if text.count > 1 {
                    insertText(text.map { $0.isNewline ? " " : String($0) }.joined())
                }
                return false
            }
            if text == ".", autocomplete.isOpen, let edit = autocomplete.handleDot() {
                apply(edit)
                return false
            }
            return true
        }

        func textViewDidChange(_: UITextView) {
            guard !isRendering, markedTextRange == nil else { return }
            let (raw, selection) = rawFromStorage()
            state.reconcile(raw: raw, selection: selection)
            render(force: false)
            publish()
            updateAutocomplete()
        }

        func textViewDidChangeSelection(_: UITextView) {
            guard !isRendering, markedTextRange == nil else { return }
            let (raw, selection) = rawFromStorage()
            guard raw == state.raw else { return } // an edit is in flight; textViewDidChange follows
            guard selection != state.selection else { return }
            state.select(selection)
            render(force: false)
            updateAutocomplete()
        }

        func textViewDidBeginEditing(_: UITextView) {
            onChromeChange?()
        }

        func textViewDidEndEditing(_: UITextView) {
            state.collapse()
            autocomplete.close()
            hideAutocomplete()
            render(force: false)
        }

        // MARK: - Clipboard (raw text in and out)

        override func copy(_ sender: Any?) {
            let selection = state.selection
            guard selection.end > selection.start else {
                super.copy(sender)
                return
            }
            let units = Array(state.raw.utf16)
            UIPasteboard.general.string = String(decoding: units[selection.start ..< selection.end], as: UTF16.self)
        }

        override func cut(_ sender: Any?) {
            copy(sender)
            let selection = state.selection
            guard selection.end > selection.start else { return }
            apply(TemplateEdit(range: selection, replacement: "", caret: selection.start))
        }

        override func paste(_: Any?) {
            guard var text = UIPasteboard.general.string else { return }
            if !isMultiline {
                text = text.map { $0.isNewline ? " " : String($0) }.joined()
            }
            insertText(text)
        }

        // MARK: - Keys

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                hideAutocomplete()
                hoverView.removeFromSuperview()
            }
        }

        /// Priority key commands for the popover keys, the fallback for presses `pressesBegan` passes on; both go
        /// through ``TemplateKeyRouter``. Only the keys the router claims are registered, so ⎋ reaches the
        /// inspector when nothing is open ("⎋ returns to the canvas", DESIGN §8).
        override var keyCommands: [UIKeyCommand]? {
            var commands = super.keyCommands ?? []
            let keys = TemplateKeyRouter.commandKeys(
                autocomplete: autocomplete,
                isEditingPill: state.expandedStart != nil
            )
            for (key, input) in Self.keyInputs where keys.contains(key) {
                let command = UIKeyCommand(
                    input: input,
                    modifierFlags: [],
                    action: #selector(routeKeyCommand(_:))
                )
                command.wantsPriorityOverSystemBehavior = true
                commands.append(command)
            }
            return commands
        }

        static let keyInputs: [(TemplateKey, String)] = [
            (.up, UIKeyCommand.inputUpArrow),
            (.down, UIKeyCommand.inputDownArrow),
            (.left, UIKeyCommand.inputLeftArrow),
            (.right, UIKeyCommand.inputRightArrow),
            (.enter, "\r"),
            (.tab, "\t"),
            (.escape, UIKeyCommand.inputEscape),
        ]
    }

#endif
