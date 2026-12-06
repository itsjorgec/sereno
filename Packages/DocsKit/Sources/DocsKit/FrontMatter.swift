import Foundation

/// The optional block at the very top of a page, between two `---` lines (ADR 0043 §3). A small YAML subset:
/// `key: value` lines whose value is a bare or quoted string, an integer, `true` / `false` or a flow list `[a, b]`.
/// Blank lines and `#` comment lines are allowed. There is no YAML dependency.
public struct DocFrontMatter: Sendable, Hashable {
    /// Sidebar, window title, search, MCP. Fallback: the first `#` heading, else the file name humanised.
    public var title: String?
    /// One line in search results and `list_docs`. Fallback: the first paragraph, cut at 160 characters.
    public var description: String?
    /// Sidebar section. Fallback: the top folder humanised ("Getting started"); a root file is in "Guides".
    public var section: String?
    /// Order within the section; pages without one follow those with one, by title.
    public var order: Int?
    /// Former page ids that resolve to this page.
    public var aliases: [String]
    /// Left out of the sidebar and search, still linkable.
    public var hidden: Bool

    public init(
        title: String? = nil,
        description: String? = nil,
        section: String? = nil,
        order: Int? = nil,
        aliases: [String] = [],
        hidden: Bool = false
    ) {
        self.title = title
        self.description = description
        self.section = section
        self.order = order
        self.aliases = aliases
        self.hidden = hidden
    }

    /// Every key a page may use. Any other key is a ``DocFrontMatterIssue/unknownKey(_:line:)``.
    public static let knownKeys: [String] = ["title", "description", "section", "order", "aliases", "hidden"]
}

/// A problem in a front matter block. At run time the page still shows (the fallbacks apply); the drift tests fail
/// on any of these, so a typo never ships (ADR 0043 §3).
public enum DocFrontMatterIssue: Sendable, Hashable, CustomStringConvertible {
    /// The block opens with `---` and never closes; the whole file is then read as the body.
    case unterminated
    /// A line that is not `key: value`, a blank line or a `#` comment.
    case malformedLine(line: Int, text: String)
    case unknownKey(_ key: String, line: Int)
    case duplicateKey(_ key: String, line: Int)
    /// The value does not have the key's type (`order` not an integer, `hidden` not a boolean, `aliases` not a list,
    /// a string key given a list).
    case wrongType(key: String, expected: String, line: Int)

    public var description: String {
        switch self {
        case .unterminated: "front matter opens with --- and never closes"
        case let .malformedLine(line, text): "front matter line \(line) is not `key: value`: \(text)"
        case let .unknownKey(key, line): "front matter line \(line): unknown key '\(key)'"
        case let .duplicateKey(key, line): "front matter line \(line): key '\(key)' appears twice"
        case let .wrongType(key, expected, line): "front matter line \(line): '\(key)' must be \(expected)"
        }
    }

    /// Whether the issue makes the block unreadable, so none of its values apply. An unknown key alone does not.
    public var invalidatesBlock: Bool {
        switch self {
        case .unknownKey: false
        default: true
        }
    }
}

/// What ``DocFrontMatterParser/parse(_:)`` found: the values, the body after the block and any issue.
public struct DocFrontMatterResult: Sendable, Hashable {
    public var frontMatter: DocFrontMatter
    /// Whether the source starts with a closed front matter block.
    public var hasBlock: Bool
    /// The source without the block (the whole source when there is none or it never closes).
    public var body: String
    /// The 1-based line of the source at which `body` starts.
    public var bodyStartLine: Int
    public var issues: [DocFrontMatterIssue]
}

public enum DocFrontMatterParser {
    public static func parse(_ source: String) -> DocFrontMatterResult {
        var text = source
        if text.hasPrefix("\u{FEFF}") {
            text.removeFirst()
        }
        let lines = text.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---" else {
            return DocFrontMatterResult(frontMatter: .init(), hasBlock: false, body: text, bodyStartLine: 1, issues: [])
        }
        guard let close = lines.indices.dropFirst().first(where: { isFence(lines[$0]) }) else {
            return DocFrontMatterResult(
                frontMatter: .init(), hasBlock: false, body: text, bodyStartLine: 1, issues: [.unterminated]
            )
        }
        var (values, issues) = readEntries(lines[1 ..< close], firstLine: 2)
        var matter = DocFrontMatter()
        for (key, entry) in values {
            if let issue = apply(key: key, value: entry.0, line: entry.1, to: &matter) {
                issues.append(issue)
            }
        }
        issues.sort { $0.line < $1.line }
        if issues.contains(where: \.invalidatesBlock) {
            matter = DocFrontMatter()
        }
        let body = lines[(close + 1)...].joined(separator: "\n")
        return DocFrontMatterResult(
            frontMatter: matter, hasBlock: true, body: body, bodyStartLine: close + 2, issues: issues
        )
    }

    /// The `key: value` entries of the block's lines, and the line-level issues.
    private static func readEntries(
        _ lines: ArraySlice<String>,
        firstLine: Int
    ) -> ([String: (Value, Int)], [DocFrontMatterIssue]) {
        var issues: [DocFrontMatterIssue] = []
        var values: [String: (Value, Int)] = [:]
        for (offset, rawLine) in lines.enumerated() {
            let lineNumber = firstLine + offset
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") {
                continue
            }
            guard let colon = line.firstIndex(of: ":") else {
                issues.append(.malformedLine(line: lineNumber, text: line))
                continue
            }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            let raw = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }),
                  let value = Value(raw)
            else {
                issues.append(.malformedLine(line: lineNumber, text: line))
                continue
            }
            if !DocFrontMatter.knownKeys.contains(key) {
                issues.append(.unknownKey(key, line: lineNumber))
            } else if values[key] != nil {
                issues.append(.duplicateKey(key, line: lineNumber))
            } else {
                values[key] = (value, lineNumber)
            }
        }
        return (values, issues)
    }

    // Sets one known key on `matter`; the issue when the value has the wrong type. One case per key.
    // swiftlint:disable:next cyclomatic_complexity
    private static func apply(key: String, value: Value, line: Int, to matter: inout DocFrontMatter)
        -> DocFrontMatterIssue?
    {
        switch key {
        case "title", "description", "section":
            guard let string = value.string else { return .wrongType(key: key, expected: "a string", line: line) }
            switch key {
            case "title": matter.title = string
            case "description": matter.description = string
            default: matter.section = string
            }
        case "order":
            guard case let .scalar(raw, quoted) = value, !quoted, let number = Int(raw) else {
                return .wrongType(key: key, expected: "an integer", line: line)
            }
            matter.order = number
        case "hidden":
            guard case let .scalar(raw, quoted) = value, !quoted, raw == "true" || raw == "false" else {
                return .wrongType(key: key, expected: "true or false", line: line)
            }
            matter.hidden = raw == "true"
        default: // aliases
            guard case let .list(items) = value else {
                return .wrongType(key: key, expected: "a list like [a, b]", line: line)
            }
            matter.aliases = items
        }
        return nil
    }

    private static func isFence(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed == "---" || trimmed == "..."
    }

    private enum Value {
        case scalar(String, quoted: Bool)
        case list([String])

        init?(_ raw: String) {
            if raw.hasPrefix("[") {
                guard raw.hasSuffix("]") else { return nil }
                let inner = raw.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
                if inner.isEmpty {
                    self = .list([])
                    return
                }
                var items: [String] = []
                for part in Self.splitList(inner) {
                    guard let item = Self.scalar(part.trimmingCharacters(in: .whitespaces)), !item.0.isEmpty else {
                        return nil
                    }
                    items.append(item.0)
                }
                self = .list(items)
                return
            }
            guard let (value, quoted) = Self.scalar(raw) else { return nil }
            self = .scalar(value, quoted: quoted)
        }

        var string: String? {
            if case let .scalar(value, _) = self {
                return value
            }
            return nil
        }

        /// A bare value, or one in double quotes (with `\"` and `\\`) or single quotes (with `''`).
        static func scalar(_ raw: String) -> (String, Bool)? {
            guard let first = raw.first, first == "\"" || first == "'" else {
                return raw.contains("\"") ? nil : (raw, false)
            }
            guard raw.count >= 2, raw.last == first else { return nil }
            let inner = raw.dropFirst().dropLast()
            var out = ""
            var iterator = inner.makeIterator()
            while let character = iterator.next() {
                if first == "\"", character == "\\" {
                    guard let next = iterator.next() else { return nil }
                    out.append(next)
                } else if first == "'", character == "'" {
                    guard iterator.next() == "'" else { return nil }
                    out.append("'")
                } else if first == "\"", character == "\"" {
                    return nil
                } else {
                    out.append(character)
                }
            }
            return (out, true)
        }

        /// Splits a flow list on commas outside quotes.
        static func splitList(_ inner: String) -> [String] {
            var parts: [String] = []
            var current = ""
            var quote: Character?
            for character in inner {
                if let open = quote {
                    if character == open {
                        quote = nil
                    }
                    current.append(character)
                } else if character == "\"" || character == "'" {
                    quote = character
                    current.append(character)
                } else if character == "," {
                    parts.append(current)
                    current = ""
                } else {
                    current.append(character)
                }
            }
            parts.append(current)
            return parts
        }
    }
}

extension DocFrontMatterIssue {
    var line: Int {
        switch self {
        case .unterminated: 0
        case let .malformedLine(line, _), let .unknownKey(_, line), let .duplicateKey(_, line),
             let .wrongType(_, _, line): line
        }
    }
}
