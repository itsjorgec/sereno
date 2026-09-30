// TemplatePath — a static reference path (`root.key[0]["odd key"]`) as the autocomplete and the pills see it
// (ADR 0022 §1 paths, §6 references; DESIGN §8). UIKit-free.

import FlowEngine

/// A root identifier followed by static keys — the shape of every `TemplateReference` and of every row the
/// reference autocomplete inserts (ADR 0022 §6, DESIGN §8).
public struct TemplatePath: Sendable, Hashable, CustomStringConvertible {
    /// The root: a slug or a built-in (`trigger`, `flow`, `now`, `env`, `credentials`).
    public var root: String
    /// The `.key` and `[n]` steps after the root.
    public var keys: [PathKey]

    public init(root: String, keys: [PathKey] = []) {
        self.root = root
        self.keys = keys
    }

    /// The path as template source: `.key` for identifier keys, `["key"]` otherwise, `[n]` for indexes.
    public var text: String {
        keys.reduce(root) { $0 + Self.step($1) }
    }

    public var description: String {
        text
    }

    /// This path with one more step.
    public func appending(_ key: PathKey) -> TemplatePath {
        TemplatePath(root: root, keys: keys + [key])
    }

    /// The source text of one step: `.name`, `["odd key"]` or `[3]`.
    public static func step(_ key: PathKey) -> String {
        switch key {
        case let .key(name):
            isDotKey(name) ? "." + name : "[" + quote(name) + "]"
        case let .index(index):
            "[\(index)]"
        }
    }

    /// Whether `name` can follow a `.`: an identifier that is not a keyword (ADR 0022 §1).
    public static func isDotKey(_ name: String) -> Bool {
        isIdentifier(name) && !keywords.contains(name)
    }

    /// `[A-Za-z_][A-Za-z0-9_]*` (ADR 0022 §1 `identifier`).
    public static func isIdentifier(_ text: String) -> Bool {
        guard let first = text.unicodeScalars.first, isIdentifierStart(first) else { return false }
        return text.unicodeScalars.allSatisfy(isIdentifierPart)
    }

    static func isIdentifierStart(_ scalar: Unicode.Scalar) -> Bool {
        ("a" ... "z").contains(scalar) || ("A" ... "Z").contains(scalar) || scalar == "_"
    }

    static func isIdentifierPart(_ scalar: Unicode.Scalar) -> Bool {
        isIdentifierStart(scalar) || ("0" ... "9").contains(scalar)
    }

    private static let keywords: Set<String> = ["true", "false", "null"]

    /// A double-quoted string literal (ADR 0022 §1 escapes).
    static func quote(_ text: String) -> String {
        var out = "\""
        for character in text {
            switch character {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default: out.append(character)
            }
        }
        return out + "\""
    }

    // MARK: - Parsing

    /// Parses a static path (`lamps.body.devices[0].name`, `weather.body["content-type"]`); `nil` for anything
    /// else — a dynamic bracket, an operator, a trailing `.`, whitespace.
    public static func parse(_ text: String) -> TemplatePath? {
        var scanner = PathScanner(Array(text.unicodeScalars))
        guard let root = scanner.identifier() else { return nil }
        var keys: [PathKey] = []
        while !scanner.isAtEnd {
            guard let key = scanner.step() else { return nil }
            keys.append(key)
        }
        return TemplatePath(root: root, keys: keys)
    }
}

/// A tiny scanner over the path grammar subset the autocomplete needs.
private struct PathScanner {
    private let scalars: [Unicode.Scalar]
    private var index = 0

    init(_ scalars: [Unicode.Scalar]) {
        self.scalars = scalars
    }

    var isAtEnd: Bool {
        index >= scalars.count
    }

    private var current: Unicode.Scalar? {
        index < scalars.count ? scalars[index] : nil
    }

    mutating func identifier() -> String? {
        guard let first = current, TemplatePath.isIdentifierStart(first) else { return nil }
        var text = ""
        while let scalar = current, TemplatePath.isIdentifierPart(scalar) {
            text.unicodeScalars.append(scalar)
            index += 1
        }
        return text
    }

    mutating func step() -> PathKey? {
        switch current {
        case ".":
            index += 1
            return identifier().map(PathKey.key)
        case "[":
            index += 1
            let key: PathKey? = switch current {
            case "\"", "'": string().map(PathKey.key)
            default: number().map(PathKey.index)
            }
            guard key != nil, current == "]" else { return nil }
            index += 1
            return key
        default:
            return nil
        }
    }

    private mutating func number() -> Int? {
        var digits = ""
        while let scalar = current, ("0" ... "9").contains(scalar) {
            digits.unicodeScalars.append(scalar)
            index += 1
        }
        return Int(digits)
    }

    private mutating func string() -> String? {
        guard let quote = current else { return nil }
        index += 1
        var text = ""
        while let scalar = current {
            index += 1
            if scalar == quote {
                return text
            }
            if scalar == "\\" {
                guard let escaped = current else { return nil }
                index += 1
                switch escaped {
                case "n": text += "\n"
                case "r": text += "\r"
                case "t": text += "\t"
                default: text.unicodeScalars.append(escaped)
                }
            } else {
                text.unicodeScalars.append(scalar)
            }
        }
        return nil
    }
}
