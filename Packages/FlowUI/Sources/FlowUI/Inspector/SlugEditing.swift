// SlugEditing — the inspector's slug row (DESIGN §8 "Slug", D-12): grammar and uniqueness checks, the
// "N references will be updated" count, and whether the slug still follows the name. UIKit-free.

import FlowEngine

/// The verdict on slug text typed into the slug row.
public enum SlugCheck: Sendable, Hashable {
    /// The text is the action's current slug.
    case unchanged
    /// A legal, unused slug the action can be renamed to.
    case valid(Slug)
    /// Not `[a-z][a-z0-9_]*`.
    case invalidFormat
    /// Another action already has it.
    case duplicate
    /// A template keyword or the `item` element root (ADR 0022 §6).
    case reserved

    /// Whether committing would rename.
    public var renameTarget: Slug? {
        if case let .valid(slug) = self {
            slug
        } else {
            nil
        }
    }
}

/// Slug validation and reference counting for the slug row (D-12).
public enum SlugEditing {
    /// Checks `text` as the new slug of `action` in `flow` (surrounding whitespace ignored).
    public static func check(_ text: String, for action: Action, in flow: Flow) -> SlugCheck {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed == action.slug.rawValue {
            return .unchanged
        }
        guard let slug = Slug(rawValue: trimmed) else { return .invalidFormat }
        if Slug.reserved.contains(trimmed) {
            return .reserved
        }
        if flow.actions.contains(where: { $0.id != action.id && $0.slug == slug }) {
            return .duplicate
        }
        return .valid(slug)
    }

    /// The note under the slug row, `nil` when there is nothing to say. `isError` marks the `warning` style.
    public static func note(for check: SlugCheck, text: String, in flow: Flow, renaming old: Slug)
        -> (text: String, isError: Bool)?
    {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch check {
        case .unchanged:
            return nil
        case .invalidFormat:
            return ("Slug must match [a-z][a-z0-9_]*", true)
        case .reserved:
            return ("\u{201C}\(trimmed)\u{201D} is reserved by the template language", true)
        case .duplicate:
            return ("\u{201C}\(trimmed)\u{201D} is already used in this Flow", true)
        case .valid:
            return (referenceNote(referenceCount(to: old, in: flow)), false)
        }
    }

    /// "3 references will be updated" (D-12), or a note that nothing references the slug.
    public static func referenceNote(_ count: Int) -> String {
        switch count {
        case 0: "No action references this slug"
        case 1: "1 reference will be updated"
        default: "\(count) references will be updated"
        }
    }

    /// The toast after a rename: "Renamed to “sensor” · 2 references updated".
    public static func renamedMessage(_ slug: Slug, references count: Int) -> String {
        let base = "Renamed to \u{201C}\(slug.rawValue)\u{201D}"
        switch count {
        case 0: return base
        case 1: return base + " · 1 reference updated"
        default: return base + " · \(count) references updated"
        }
    }

    /// How many `{{ … }}` references in the Flow's action configs have `slug` as their root (the ones
    /// `Flow.renamingAction` rewrites). Strings that do not parse are skipped, as the rename skips them.
    public static func referenceCount(to slug: Slug, in flow: Flow) -> Int {
        var count = 0
        for action in flow.actions {
            forEachString(in: .object(action.config)) { text in
                guard Template.containsExpression(text), let program = try? Template.parse(text) else { return }
                count += Template.references(in: program).count { $0.root == slug.rawValue }
            }
        }
        return count
    }

    /// Whether `action`'s slug still auto-derives from its name — never edited by hand (DESIGN §8).
    @MainActor
    public static func followsName(_ action: Action) -> Bool {
        EditorDocument.slugFollowsName(action)
    }

    /// Calls `body` with every string leaf of `value`.
    static func forEachString(in value: JSONValue, _ body: (String) -> Void) {
        switch value {
        case let .string(text): body(text)
        case let .array(elements): elements.forEach { forEachString(in: $0, body) }
        case let .object(members): members.values.forEach { forEachString(in: $0, body) }
        case .null, .bool, .number: break
        }
    }
}
