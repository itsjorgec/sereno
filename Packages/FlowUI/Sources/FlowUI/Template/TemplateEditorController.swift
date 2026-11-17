// TemplateEditorController — the handle other views use to talk to a template editor: insert a reference at
// the caret (DESIGN §8 "Sample event": clicking a key inserts `{{ path }}` into the focused template field),
// focus it, and find the focused one. UIKit-free so SwiftUI callers compile on macOS.

import Observation

/// A handle to one ``TemplateEditor``. Pass it to the editor; call ``insert(path:)`` from the sample-event
/// tree, or use ``focused`` to reach whichever template field has the keyboard.
@MainActor
@Observable
public final class TemplateEditorController {
    /// Whether the editor this controller is attached to is first responder.
    public internal(set) var isFocused = false

    @ObservationIgnored var insertHandler: ((String) -> Void)?
    @ObservationIgnored var focusHandler: (() -> Void)?
    /// Called on a lone ↩ in a single-line editor while the autocomplete list is closed (the key/value grid starts a
    /// row, D-138). `nil` keeps ↩ refused as before.
    @ObservationIgnored public var onReturn: (() -> Void)?

    public init() {}

    /// Inserts a reference to `path` (`weather.body.main.temp`) at the caret: `{{ path }}`, or just the path
    /// when the caret is already inside `{{ … `. Returns `false` when no editor is attached.
    @discardableResult
    public func insert(path: String) -> Bool {
        guard let insertHandler else { return false }
        insertHandler(path)
        return true
    }

    /// Makes the attached editor first responder.
    public func focus() {
        focusHandler?()
    }

    /// Whether typing `text` is the lone ↩ that ``onReturn`` takes: a single-line editor, the autocomplete list
    /// closed, no modifier held. ⇧↩, ↩ in a multi-line editor and ↩ while the list is open keep their meaning.
    public nonisolated static func takesReturn(
        text: String, isMultiline: Bool, isAutocompleteOpen: Bool, hasModifier: Bool
    ) -> Bool {
        text == "\n" && !isMultiline && !isAutocompleteOpen && !hasModifier
    }

    /// Runs ``onReturn`` for a key that inserts `text`, when ``takesReturn`` says so; `true` when it ran.
    func handleReturn(text: String, isMultiline: Bool, isAutocompleteOpen: Bool, hasModifier: Bool) -> Bool {
        guard let onReturn, Self.takesReturn(
            text: text, isMultiline: isMultiline, isAutocompleteOpen: isAutocompleteOpen, hasModifier: hasModifier
        ) else { return false }
        onReturn()
        return true
    }

    // MARK: - Focus tracking

    /// The controller of the template editor that currently has the keyboard, if any.
    public static var focused: TemplateEditorController? {
        FocusBox.shared.controller
    }

    func didChangeFocus(_ focused: Bool) {
        isFocused = focused
        if focused {
            FocusBox.shared.controller = self
        } else if FocusBox.shared.controller === self {
            FocusBox.shared.controller = nil
        }
    }

    @MainActor
    private final class FocusBox {
        static let shared = FocusBox()
        weak var controller: TemplateEditorController?
    }
}
