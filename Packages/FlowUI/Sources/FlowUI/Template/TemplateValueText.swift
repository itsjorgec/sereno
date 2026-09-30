// TemplateValueText — how sample values read in the autocomplete rows and the pill hover popover
// (DESIGN §8, mockup 02 `preview`). UIKit-free.

import FlowEngine

/// Text forms of a sample value for the template editor UI (DESIGN §8).
public enum TemplateValueText {
    /// The longest autocomplete value preview, in characters (DESIGN §8 "sample value (truncated)").
    public static let previewLimit = 40
    /// The longest hover popover value, in characters (mockup 02 `#pillpop`).
    public static let hoverLimit = 400
    /// What the UI shows when a value cannot be computed.
    public static let unavailable = "—"

    /// Compact JSON (`JSONValue.description`: sorted keys, strings quoted), cut to `limit` characters with
    /// a trailing `…`.
    public static func preview(_ value: JSONValue, limit: Int = previewLimit) -> String {
        truncate(value.description, to: limit)
    }

    /// Strings as they are, everything else pretty-printed JSON with two-space indents and sorted keys, cut
    /// to `limit` characters (mockup 02 pill popover).
    public static func hover(_ value: JSONValue, limit: Int = hoverLimit) -> String {
        if case let .string(text) = value {
            return truncate(text, to: limit)
        }
        var out = ""
        pretty(value, indent: 0, into: &out)
        return truncate(out, to: limit)
    }

    /// `text` cut to at most `limit` characters, the last one an ellipsis when cut.
    public static func truncate(_ text: String, to limit: Int) -> String {
        guard text.count > limit, limit > 0 else { return text }
        return String(text.prefix(limit - 1)) + "…"
    }

    private static func pretty(_ value: JSONValue, indent: Int, into out: inout String) {
        let pad = String(repeating: " ", count: indent + 2)
        let close = String(repeating: " ", count: indent)
        switch value {
        case let .array(elements) where !elements.isEmpty:
            out += "[\n"
            for (offset, element) in elements.enumerated() {
                out += pad
                pretty(element, indent: indent + 2, into: &out)
                out += offset == elements.count - 1 ? "\n" : ",\n"
            }
            out += close + "]"
        case let .object(members) where !members.isEmpty:
            out += "{\n"
            let keys = members.keys.sorted()
            for (offset, key) in keys.enumerated() {
                out += pad + JSONValue.string(key).description + ": "
                pretty(members[key] ?? .null, indent: indent + 2, into: &out)
                out += offset == keys.count - 1 ? "\n" : ",\n"
            }
            out += close + "}"
        default:
            out += value.description
        }
    }
}
