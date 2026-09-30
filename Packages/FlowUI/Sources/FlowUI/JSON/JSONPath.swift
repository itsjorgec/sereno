// JSONPath — template-notation path formatting for JSON values (`a.b[0].c`, `a["key with space"]`).

import FlowEngine
import Foundation

public enum JSONPathComponent: Sendable, Hashable {
    case key(String)
    case index(Int)
}

public enum JSONPath {
    /// True for keys that can be written as `.key` (ASCII identifier: letter or underscore, then letters,
    /// digits, underscores).
    public static func isIdentifier(_ key: String) -> Bool {
        guard let first = key.unicodeScalars.first else { return false }
        func isLetter(_ scalar: Unicode.Scalar) -> Bool {
            (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z") || scalar == "_"
        }
        guard isLetter(first) else { return false }
        return key.unicodeScalars.allSatisfy { isLetter($0) || ($0 >= "0" && $0 <= "9") }
    }

    /// The segment appended to `parent` for an object key. A root-level identifier has no leading dot.
    public static func appending(key: String, to parent: String) -> String {
        if isIdentifier(key) {
            return parent.isEmpty ? key : parent + "." + key
        }
        return parent + "[" + JSONValue.string(key).description + "]"
    }

    public static func appending(index: Int, to parent: String) -> String {
        parent + "[\(index)]"
    }

    public static func format(_ components: [JSONPathComponent]) -> String {
        components.reduce(into: "") { path, component in
            switch component {
            case let .key(key): path = appending(key: key, to: path)
            case let .index(index): path = appending(index: index, to: path)
            }
        }
    }

    /// `root` + `path` joined the way templates write them; a nil or empty root yields the path alone.
    public static func reference(root: String?, path: String) -> String {
        guard let root, !root.isEmpty else { return path }
        if path.isEmpty {
            return root
        }
        return path.hasPrefix("[") ? root + path : root + "." + path
    }

    /// `{{ root.path }}` (or `{{ path }}` without a root).
    public static func template(root: String?, path: String) -> String {
        "{{ " + reference(root: root, path: path) + " }}"
    }
}
