// TemplateKeyRouter — the one place that decides what a key does in the template editor while the reference
// autocomplete or an in-place pill edit is open (DESIGN §8: ↑↓ move · → or `.` drill in · ← back · ↩ or ⇥
// accept · ⎋ close). UIKit-free so the whole key path is tested on macOS; the text view only translates presses
// into ``TemplateKey``s and applies the ``TemplateKeyOutcome``.

/// A key the template editor routes.
public enum TemplateKey: Sendable, Hashable, CaseIterable {
    case up
    case down
    case left
    case right
    case enter
    case tab
    case escape
}

/// What the editor does with a routed key.
public enum TemplateKeyOutcome: Sendable, Hashable {
    /// The autocomplete changed without touching the text (↑↓ moved the selection, ⎋ closed it).
    case handled
    /// The autocomplete produced an edit (→ / ← changed level, ↩ / ⇥ accepted); apply it.
    case edit(TemplateEdit)
    /// ⎋ with no popover: collapse the pill being edited in place.
    case collapsePill
    /// Not the editor's key in this state: the text system (caret movement, newline) or the inspector (⎋)
    /// gets it.
    case passThrough

    /// Whether the key is consumed (the text system must not see it).
    public var consumesKey: Bool {
        self != .passThrough
    }
}

/// Routes keys to the autocomplete model (DESIGN §8).
@MainActor
public enum TemplateKeyRouter {
    /// Whether the editor wants `key` at all in this state; the text view consumes such keys before the text
    /// system sees them.
    public static func claims(_ key: TemplateKey, autocomplete: AutocompleteModel, isEditingPill: Bool) -> Bool {
        if key == .escape {
            return autocomplete.isOpen || isEditingPill
        }
        return autocomplete.isOpen
    }

    /// The keys the editor registers priority key commands for (the fallback path): what
    /// ``claims(_:autocomplete:isEditingPill:)``
    /// claims, less ↩ / ⇥ while there is no row to accept, so those reach the text system (newline, field
    /// navigation) exactly as when nothing is open.
    public static func commandKeys(autocomplete: AutocompleteModel, isEditingPill: Bool) -> [TemplateKey] {
        TemplateKey.allCases.filter { key in
            guard claims(key, autocomplete: autocomplete, isEditingPill: isEditingPill) else { return false }
            return key != .enter && key != .tab || !autocomplete.items.isEmpty
        }
    }

    /// Performs `key` on `autocomplete` and says what the editor must do next. → and ↓ take the same path: one
    /// model call, then the outcome; nothing else differs.
    public static func route(
        _ key: TemplateKey,
        autocomplete: AutocompleteModel,
        isEditingPill: Bool
    ) -> TemplateKeyOutcome {
        guard autocomplete.isOpen else {
            return key == .escape && isEditingPill ? .collapsePill : .passThrough
        }
        switch key {
        case .up:
            autocomplete.moveSelection(by: -1)
            return .handled
        case .down:
            autocomplete.moveSelection(by: 1)
            return .handled
        case .right:
            return autocomplete.drillIn().map(TemplateKeyOutcome.edit) ?? .passThrough
        case .left:
            return autocomplete.back().map(TemplateKeyOutcome.edit) ?? .passThrough
        case .enter, .tab:
            return autocomplete.accept().map(TemplateKeyOutcome.edit) ?? .passThrough
        case .escape:
            autocomplete.close()
            return .handled
        }
    }
}
