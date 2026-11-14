// SQLEditor — the query-mode SQL editor (DESIGN §10): monospace, no smart quotes or autocorrect, ⌘↩ / ⌃↩ runs,
// ⌃Space opens the schema-aware autocomplete, whose popover takes ↑↓ ↩ ⇥ ⎋ while open (DESIGN §8 keys). On
// Catalyst a `UITextView` (key commands with priority over the text system, like the template editor); on plain
// macOS a `TextEditor` so `swift build` keeps working.

import SwiftUI

#if canImport(UIKit)
    import UIKit

    struct SQLEditor: UIViewRepresentable {
        @Binding var text: String
        let autocomplete: SQLAutocompleteModel
        var onRun: () -> Void
        var onEditingChanged: (Bool) -> Void
        /// The caret's UTF-16 offset after every selection change (the panel editor's time-range insert, D-119).
        var onCaretChange: (Int) -> Void = { _ in }
        /// Where the caret goes when the text is replaced from outside (the time-range insert puts it after the
        /// clause); `nil` leaves UIKit's default, the end.
        var caret: Int?

        func makeUIView(context _: Context) -> SQLTextView {
            let view = SQLTextView(autocomplete: autocomplete)
            view.text = text
            return view
        }

        func updateUIView(_ view: SQLTextView, context _: Context) {
            if view.text != text {
                view.text = text
                if let caret {
                    view.selectedRange = NSRange(location: min(max(caret, 0), (text as NSString).length), length: 0)
                }
            }
            view.onTextChange = { text = $0 }
            view.onRun = onRun
            view.onEditingChanged = onEditingChanged
            view.onCaretChange = onCaretChange
        }
    }

    final class SQLTextView: UITextView, UITextViewDelegate {
        let autocomplete: SQLAutocompleteModel
        var onTextChange: (String) -> Void = { _ in }
        var onRun: () -> Void = {}
        var onEditingChanged: (Bool) -> Void = { _ in }
        var onCaretChange: (Int) -> Void = { _ in }
        private var popover: UIHostingController<SQLAutocompletePopover>?
        private var lastCaret = 0

        init(autocomplete: SQLAutocompleteModel) {
            self.autocomplete = autocomplete
            super.init(frame: .zero, textContainer: nil)
            delegate = self
            font = UIFont.monospacedSystemFont(ofSize: DesignTokens.Typography.fsMD - 1, weight: .regular)
            textColor = UIColor(DesignTokens.Colors.textPrimary)
            backgroundColor = .clear
            autocorrectionType = .no
            autocapitalizationType = .none
            smartQuotesType = .no
            smartDashesType = .no
            smartInsertDeleteType = .no
            spellCheckingType = .no
            textContainerInset = UIEdgeInsets(
                top: DesignTokens.Spacing.sp1, left: DesignTokens.Spacing.sp1,
                bottom: DesignTokens.Spacing.sp1, right: DesignTokens.Spacing.sp1
            )
        }

        @available(*, unavailable)
        required init?(coder _: NSCoder) {
            fatalError("SQLTextView is built in code")
        }

        private var caret: Int {
            guard let end = selectedTextRange?.end else { return 0 }
            return offset(from: beginningOfDocument, to: end)
        }

        // MARK: Delegate

        func textViewDidChange(_: UITextView) {
            onTextChange(text)
            lastCaret = caret
            onCaretChange(lastCaret)
            autocomplete.update(text: text, caret: lastCaret)
            refreshPopover()
            // The text binding re-renders the SwiftUI parent after this returns; re-check the anchor once it has.
            Task { @MainActor [weak self] in self?.repositionPopoverIfMoved() }
        }

        func textViewDidChangeSelection(_: UITextView) {
            onCaretChange(caret)
            guard autocomplete.isOpen, caret != lastCaret else { return }
            autocomplete.close()
            refreshPopover()
        }

        func textViewDidBeginEditing(_: UITextView) {
            onEditingChanged(true)
        }

        func textViewDidEndEditing(_: UITextView) {
            autocomplete.close()
            refreshPopover()
            onEditingChanged(false)
        }

        // MARK: Keys

        override var keyCommands: [UIKeyCommand]? {
            var commands = super.keyCommands ?? []
            commands += [
                Self.command("\r", .command, #selector(runKey)),
                Self.command("\r", .control, #selector(runKey)),
                Self.command(" ", .control, #selector(suggestKey)),
            ]
            if autocomplete.isOpen {
                commands += [
                    Self.command(UIKeyCommand.inputUpArrow, [], #selector(upKey)),
                    Self.command(UIKeyCommand.inputDownArrow, [], #selector(downKey)),
                    Self.command("\r", [], #selector(acceptKey)),
                    Self.command("\t", [], #selector(acceptKey)),
                    Self.command(UIKeyCommand.inputEscape, [], #selector(escapeKey)),
                ]
            }
            return commands
        }

        /// A key command that wins over the text view's own handling of the key.
        private static func command(
            _ input: String,
            _ modifiers: UIKeyModifierFlags,
            _ action: Selector
        ) -> UIKeyCommand {
            let command = UIKeyCommand(input: input, modifierFlags: modifiers, action: action)
            command.wantsPriorityOverSystemBehavior = true
            return command
        }

        @objc private func runKey() {
            autocomplete.close()
            refreshPopover()
            onRun()
        }

        @objc private func suggestKey() {
            lastCaret = caret
            autocomplete.update(text: text, caret: lastCaret, explicit: true)
            refreshPopover()
        }

        @objc private func upKey() {
            autocomplete.moveSelection(by: -1)
        }

        @objc private func downKey() {
            autocomplete.moveSelection(by: 1)
        }

        @objc private func acceptKey() {
            accept(at: autocomplete.selectedIndex)
        }

        @objc private func escapeKey() {
            autocomplete.close()
            refreshPopover()
        }

        private func accept(at index: Int) {
            guard let edit = autocomplete.accept(at: index),
                  let start = position(from: beginningOfDocument, offset: edit.range.lowerBound),
                  let end = position(from: beginningOfDocument, offset: edit.range.upperBound),
                  let range = textRange(from: start, to: end)
            else { return }
            replace(range, withText: edit.replacement)
            if let caret = position(from: beginningOfDocument, offset: edit.caret) {
                selectedTextRange = textRange(from: caret, to: caret)
            }
            autocomplete.close()
            lastCaret = edit.caret
            onTextChange(text)
            refreshPopover()
        }

        // MARK: Popover

        /// Places the suggestion list below the caret line (above only when there is no room below), inside the
        /// window less its safe area, capping the rows so it never covers the line or runs past an edge
        /// (`SQLAutocompletePlacement`). The anchor is the caret's whole line (`caretLineRect`), not the bare caret
        /// rect, and the hosted content is pinned to the edge that faces the caret (`SQLAutocompletePopover`), so
        /// the list's top (below) or bottom (above) is exactly where the placement says even if the hosted view's
        /// measured size and its rendered size disagree.
        private func refreshPopover() {
            guard autocomplete.isOpen, isFirstResponder, let window, let end = selectedTextRange?.end else {
                popover?.view.removeFromSuperview()
                lastPlacementKey = nil
                return
            }
            let onAccept: (Int) -> Void = { [weak self] index in self?.accept(at: index) }
            let natural = SQLAutocompletePopover(content: SQLAutocompleteView(model: autocomplete, onAccept: onAccept))
            let host = popover ?? UIHostingController(rootView: natural)
            host.rootView = natural
            host.view.backgroundColor = .clear
            host.sizingOptions = [.intrinsicContentSize]
            // The popover is a free-floating view at an arbitrary spot in the window: without this, the part of it
            // that overlaps the window's safe area (the title bar region) is inset and its first rows are pushed out.
            host.safeAreaRegions = []
            popover = host
            if host.view.superview !== window {
                window.addSubview(host.view)
            }
            // `convert(_:to:)` from the text view maps its bounds space, so `contentOffset` and the
            // `textContainerInset` (already inside `caretRect(for:)` and `firstRect(for:)`) are accounted for.
            let caret = convert(caretLineRect(at: end), to: window)
            let container = window.bounds.inset(by: window.safeAreaInsets)
            let size = host.sizeThatFits(in: CGSize(width: SQLAutocompleteView.width, height: container.height))
            let rowHeight = DesignTokens.Metrics.rowHeight
            let naturalRows = AutocompleteLayout.visibleRows(itemCount: autocomplete.items.count)
            let placement = SQLAutocompletePlacement.place(
                caret: caret, itemCount: autocomplete.items.count,
                metrics: SQLAutocompletePlacement.Metrics(
                    width: size.width,
                    chromeHeight: max(0, size.height - CGFloat(naturalRows) * rowHeight),
                    rowHeight: rowHeight, maxRows: AutocompleteLayout.maxVisibleRows,
                    gap: AutocompleteLayout.caretGap, margin: AutocompleteLayout.edgeMargin
                ),
                container: container
            )
            host.rootView = SQLAutocompletePopover(
                content: SQLAutocompleteView(
                    model: autocomplete, maxVisibleRows: placement.visibleRows, onAccept: onAccept
                ),
                height: placement.frame.height,
                alignment: placement.direction == .below ? .top : .bottom
            )
            host.view.frame = placement.frame
            window.bringSubviewToFront(host.view)
            lastPlacementKey = PlacementKey(caret: caret, container: container, items: autocomplete.items.count)
        }

        /// The caret's whole line in this view's coordinates: `caretRect(for:)` united with the text input's rect
        /// for the line around the caret, at least one font line tall (`SQLAutocompletePlacement.caretLine`).
        private func caretLineRect(at position: UITextPosition) -> CGRect {
            let backward = UITextDirection(rawValue: UITextStorageDirection.backward.rawValue)
            let line = tokenizer.rangeEnclosingPosition(position, with: .line, inDirection: backward)
                ?? tokenizer.rangeEnclosingPosition(
                    position, with: .line,
                    inDirection: UITextDirection(rawValue: UITextStorageDirection.forward.rawValue)
                )
            return SQLAutocompletePlacement.caretLine(
                caret: caretRect(for: position),
                line: line.map { firstRect(for: $0) },
                minimumHeight: font?.lineHeight ?? 0
            )
        }

        /// What the last placement was computed from, so a layout pass re-places the list only when the caret line
        /// moved in the window (the editor scrolled, or the sheet laid out after the keystroke that opened it).
        private struct PlacementKey: Equatable {
            var caret: CGRect
            var container: CGRect
            var items: Int
        }

        private var lastPlacementKey: PlacementKey?

        /// Re-places an open list after the editor's own layout (scrolling, resizing) and after the SwiftUI update
        /// that a keystroke triggers, when the caret line is no longer where the list was anchored.
        private func repositionPopoverIfMoved() {
            guard let key = lastPlacementKey, popover?.view.superview != nil, autocomplete.isOpen,
                  let window, let end = selectedTextRange?.end
            else { return }
            let caret = convert(caretLineRect(at: end), to: window)
            let container = window.bounds.inset(by: window.safeAreaInsets)
            if key != PlacementKey(caret: caret, container: container, items: autocomplete.items.count) {
                refreshPopover()
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard lastPlacementKey != nil else { return }
            repositionPopoverIfMoved()
            Task { @MainActor [weak self] in self?.repositionPopoverIfMoved() }
        }

        override func willMove(toWindow newWindow: UIWindow?) {
            super.willMove(toWindow: newWindow)
            if newWindow == nil {
                // The model outlives the editor (the panel editor sheet shares `DashboardModel.autocomplete`): close
                // it too, or the next editor starts with `isOpen` set and its ↑↓ ↩ ⇥ ⎋ key commands armed.
                autocomplete.close()
                popover?.view.removeFromSuperview()
            }
        }
    }

    /// The hosted popover: the list pinned to the edge that faces the caret inside a frame of the placed height, so
    /// a mismatch between the measured and the rendered size grows away from the caret line instead of being
    /// centred over it. `height == nil` is the natural size, used to measure.
    struct SQLAutocompletePopover: View {
        let content: SQLAutocompleteView
        var height: CGFloat?
        var alignment: Alignment = .top

        var body: some View {
            if let height {
                content.frame(height: height, alignment: alignment)
            } else {
                content
            }
        }
    }
#else
    struct SQLEditor: View {
        @Binding var text: String
        let autocomplete: SQLAutocompleteModel
        var onRun: () -> Void
        var onEditingChanged: (Bool) -> Void
        /// Not reported by `TextEditor`; the insert falls back to the end of the text.
        var onCaretChange: (Int) -> Void = { _ in }
        /// Not applied by `TextEditor`.
        var caret: Int?
        @FocusState private var focused: Bool

        var body: some View {
            TextEditor(text: $text)
                .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsMD - 1))
                .scrollContentBackground(.hidden)
                .autocorrectionDisabled()
                .focused($focused)
                .onChange(of: focused) { _, isFocused in onEditingChanged(isFocused) }
        }
    }
#endif

#Preview("SQL autocomplete") {
    let model = SQLAutocompleteModel(schema: DataPreview.schema)
    model.update(text: "SELECT ", caret: 7)
    return SQLAutocompleteView(model: model) { _ in }
        .padding()
        .background(DesignTokens.Colors.surface)
}
