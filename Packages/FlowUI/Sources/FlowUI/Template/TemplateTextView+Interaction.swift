// TemplateTextView+Interaction — autocomplete keys and popover, and the pointer (double-click to edit a pill,
// hover popover) for the template text view (DESIGN §8, D-14). Catalyst only.

#if canImport(UIKit)
    import FlowEngine
    import SwiftUI
    import UIKit

    extension TemplateTextView {
        // MARK: - Autocomplete keys

        // Every popover key goes through `TemplateKeyRouter`. `pressesBegan` is the primary path: a press the
        // router consumes never reaches the text system (which would move the caret) nor the key-command dispatch,
        // which on Catalyst runs inside `super.pressesBegan`. A press it passes on reaches the priority key
        // commands below, whose handler routes again (a no-op for a pass-through) and then moves the caret.

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            guard presses.count == 1, let press = presses.first, let key = Self.templateKey(press),
                  routeKey(key)
            else {
                super.pressesBegan(presses, with: event)
                return
            }
            consumedPresses.insert(ObjectIdentifier(press))
        }

        override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let unclaimed = presses.filter { consumedPresses.remove(ObjectIdentifier($0)) == nil }
            if !unclaimed.isEmpty {
                super.pressesEnded(unclaimed, with: event)
            }
        }

        override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let unclaimed = presses.filter { consumedPresses.remove(ObjectIdentifier($0)) == nil }
            if !unclaimed.isEmpty {
                super.pressesCancelled(unclaimed, with: event)
            }
        }

        @objc func routeKeyCommand(_ command: UIKeyCommand) {
            guard let key = Self.keyInputs.first(where: { $0.1 == command.input })?.0, !routeKey(key) else { return }
            // Passed through (→ on a leaf, ← at the root): the caret moves as the text system would move it.
            switch key {
            case .up: moveCaret(.up)
            case .down: moveCaret(.down)
            case .left: moveCaret(.left)
            case .right: moveCaret(.right)
            case .enter, .tab, .escape: break
            }
        }

        /// Routes `key` and applies the outcome; `false` when the key is not the editor's in this state.
        private func routeKey(_ key: TemplateKey) -> Bool {
            let editingPill = state.expandedStart != nil
            guard TemplateKeyRouter.claims(key, autocomplete: autocomplete, isEditingPill: editingPill) else {
                return false
            }
            let outcome = TemplateKeyRouter.route(key, autocomplete: autocomplete, isEditingPill: editingPill)
            switch outcome {
            case .handled:
                // ↑↓ only moved the selection (the popover re-renders from the model); ⎋ closed it.
                if !autocomplete.isOpen {
                    hideAutocomplete()
                }
            case let .edit(edit):
                apply(edit)
            case .collapsePill:
                state.collapse()
                render(force: false)
            case .passThrough:
                break
            }
            return outcome.consumesKey
        }

        /// The routed key a press stands for: the bare key, no ⌘ ⌥ ⌃ ⇧ (arrows carry the numeric-pad flag).
        private static func templateKey(_ press: UIPress) -> TemplateKey? {
            guard let key = press.key,
                  key.modifierFlags.isDisjoint(with: [.command, .alternate, .control, .shift])
            else { return nil }
            switch key.keyCode {
            case .keyboardUpArrow: return .up
            case .keyboardDownArrow: return .down
            case .keyboardLeftArrow: return .left
            case .keyboardRightArrow: return .right
            case .keyboardReturnOrEnter, .keypadEnter: return .enter
            case .keyboardTab: return .tab
            case .keyboardEscape: return .escape
            default: return nil
            }
        }

        private func moveCaret(_ direction: UITextLayoutDirection) {
            guard let range = selectedTextRange else { return }
            let from = range.isEmpty ? range.end : (direction == .left || direction == .up ? range.start : range.end)
            guard let target = position(from: from, in: direction, offset: 1) else { return }
            selectedTextRange = textRange(from: target, to: target)
        }

        func acceptAutocomplete(at index: Int) {
            guard let edit = autocomplete.accept(at: index) else { return }
            apply(edit)
        }

        // MARK: - Autocomplete popover

        func updateAutocomplete() {
            let selection = state.selection
            if state.expandedStart != nil, selection.start == selection.end, isFirstResponder {
                autocomplete.update(text: state.raw, caret: selection.start)
            } else {
                autocomplete.close()
            }
            if autocomplete.isOpen {
                showAutocomplete()
            } else {
                hideAutocomplete()
            }
        }

        func showAutocomplete() {
            guard let window, let caretPosition = selectedTextRange?.end else { return }
            let host: UIHostingController<ReferenceAutocompleteView>
            if let existing = autocompleteHost {
                host = existing
            } else {
                host = UIHostingController(rootView: ReferenceAutocompleteView(
                    model: autocomplete,
                    width: AutocompleteLayout.defaultWidth
                ) { [weak self] index in
                    self?.acceptAutocomplete(at: index)
                })
                host.view.backgroundColor = .clear
                host.sizingOptions = [.intrinsicContentSize]
                autocompleteHost = host
            }
            if host.view.superview !== window {
                window.addSubview(host.view)
            }
            let caret = convert(caretRect(for: caretPosition), to: window)
            let bounds = window.bounds
            let width = AutocompleteLayout.width(windowWidth: bounds.width)
            host.rootView = ReferenceAutocompleteView(model: autocomplete, width: width) { [weak self] index in
                self?.acceptAutocomplete(at: index)
            }
            let size = host.sizeThatFits(in: CGSize(width: width, height: bounds.height))
            var origin = CGPoint(x: caret.minX - 6, y: 0)
            origin.x = min(max(8, origin.x), bounds.width - size.width - 8)
            origin.y = AutocompleteLayout.originY(
                caretMinY: caret.minY, caretMaxY: caret.maxY, height: size.height, windowHeight: bounds.height
            )
            host.view.frame = CGRect(origin: origin, size: size)
        }

        func hideAutocomplete() {
            autocompleteHost?.view.removeFromSuperview()
        }

        // MARK: - Pills under the pointer

        /// The collapsed pill drawn at `point` (text view coordinates) and its rect.
        func pill(at point: CGPoint) -> (pill: Pill, rect: CGRect)? {
            guard let position = closestPosition(to: point) else { return nil }
            let offset = offset(from: beginningOfDocument, to: position)
            for candidate in [offset, offset - 1] where candidate >= 0 {
                guard let pill = state.map.pill(atDisplay: candidate),
                      let start = self.position(from: beginningOfDocument, offset: candidate),
                      let end = self.position(from: start, offset: 1),
                      let range = textRange(from: start, to: end)
                else { continue }
                let rect = firstRect(for: range)
                if rect.insetBy(dx: -1, dy: -2).contains(point) {
                    return (pill, rect)
                }
            }
            return nil
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let hit = pill(at: recognizer.location(in: self)) else { return }
            if !isFirstResponder {
                becomeFirstResponder()
            }
            hoverView.removeFromSuperview()
            state.expand(pillAt: hit.pill.range.start)
            render(force: false)
            updateAutocomplete()
        }

        func gestureRecognizer(
            _: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith _: UIGestureRecognizer
        ) -> Bool {
            true
        }

        @objc func handleHover(_ recognizer: UIHoverGestureRecognizer) {
            guard let window, recognizer.state == .began || recognizer.state == .changed,
                  let hit = pill(at: recognizer.location(in: self))
            else {
                hoverView.removeFromSuperview()
                return
            }
            let info = PillSegmenter.hoverInfo(for: hit.pill, context: state.context)
            hoverView.configure(info, traits: traitCollection)
            if hoverView.superview !== window {
                window.addSubview(hoverView)
            }
            let anchor = convert(hit.rect, to: window)
            let size = hoverView.systemLayoutSizeFitting(
                CGSize(width: PillHoverView.width, height: UIView.layoutFittingCompressedSize.height),
                withHorizontalFittingPriority: .required,
                verticalFittingPriority: .fittingSizeLevel
            )
            var origin = CGPoint(x: anchor.minX, y: anchor.maxY + 6)
            origin.x = min(max(8, origin.x), window.bounds.width - size.width - 8)
            if origin.y + size.height > window.bounds.height - 8 {
                origin.y = max(8, anchor.minY - size.height - 6)
            }
            hoverView.frame = CGRect(origin: origin, size: size)
        }
    }
#endif
