// TemplateValidationSummary — the inspector's validation banner text for one action (DESIGN §8 "Validation
// banner", docs/guides/templates.md §2). UIKit-free; the inspector (task 6.7) renders it.

import FlowEngine

/// Counts and lines of the DESIGN §8 validation banner: "N unresolved references" (warning; click jumps to the
/// first) and a muted second line "M references to branches that may not run".
public struct TemplateValidationSummary: Sendable, Hashable {
    /// Where a banner click lands: the config field (FlowIssue field path, `nil` for a lone editor) and the
    /// UTF-16 range inside it.
    public struct Target: Sendable, Hashable {
        public var field: String?
        public var range: SourceRange

        public init(field: String?, range: SourceRange) {
            self.field = field
            self.range = range
        }
    }

    /// Unknown roots and paths (amber pills).
    public private(set) var unresolvedCount = 0
    /// References to slugs off the upstream path (grey pills).
    public private(set) var offPathCount = 0
    /// Templates that do not parse (errors that block save, ADR 0022 §6).
    public private(set) var syntaxErrorCount = 0
    /// The first unresolved reference or syntax error, in the order given.
    public private(set) var firstUnresolved: Target?
    /// The first off-path reference.
    public private(set) var firstOffPath: Target?

    /// A summary of one template's issues (a lone editor).
    public init(templateIssues: [TemplateIssue], field: String? = nil) {
        for issue in templateIssues {
            switch issue.kind {
            case .syntax:
                syntaxErrorCount += 1
                firstUnresolved = firstUnresolved ?? Target(field: field, range: issue.range)
            case .unresolvedRoot, .unknownPath:
                unresolvedCount += 1
                firstUnresolved = firstUnresolved ?? Target(field: field, range: issue.range)
            case .offPathReference:
                offPathCount += 1
                firstOffPath = firstOffPath ?? Target(field: field, range: issue.range)
            }
        }
    }

    /// A summary of `Flow.validate()` template findings for `action` (ADR 0022 §6 codes).
    public init(flowIssues: [FlowIssue], action: Slug) {
        for issue in flowIssues where issue.action == action {
            let target = Target(field: issue.field, range: issue.range ?? SourceRange(start: 0, end: 0))
            switch issue.code {
            case .templateSyntax:
                syntaxErrorCount += 1
                firstUnresolved = firstUnresolved ?? target
            case .unresolvedReference:
                unresolvedCount += 1
                firstUnresolved = firstUnresolved ?? target
            case .offPathReference:
                offPathCount += 1
                firstOffPath = firstOffPath ?? target
            default:
                continue
            }
        }
    }

    /// Whether the banner is hidden (DESIGN §8 "only when needed").
    public var isEmpty: Bool {
        unresolvedCount == 0 && offPathCount == 0 && syntaxErrorCount == 0
    }

    /// The `danger` line, when a template does not parse: "1 template syntax error".
    public var syntaxLine: String? {
        syntaxErrorCount == 0 ? nil : Self.count(syntaxErrorCount, "template syntax error", "template syntax errors")
    }

    /// The `warning` line: "3 unresolved references".
    public var unresolvedLine: String? {
        unresolvedCount == 0 ? nil : Self.count(unresolvedCount, "unresolved reference", "unresolved references")
    }

    /// The muted second line: "2 references to branches that may not run".
    public var offPathLine: String? {
        offPathCount == 0 ? nil : Self.count(
            offPathCount,
            "reference to a branch that may not run",
            "references to branches that may not run"
        )
    }

    /// The banner's first line: the syntax line, else the unresolved line, else the off-path line.
    public var title: String? {
        syntaxLine ?? unresolvedLine ?? offPathLine
    }

    /// The lines below ``title``, in order (the unresolved line when a syntax line leads, then off-path).
    public var secondaryLines: [String] {
        [syntaxLine, unresolvedLine, offPathLine].compactMap(\.self).dropFirst().map(\.self)
    }

    /// Where "click jumps to the first" lands: the first unresolved (or syntax) issue, else the first
    /// off-path one.
    public var jumpTarget: Target? {
        firstUnresolved ?? firstOffPath
    }

    private static func count(_ count: Int, _ singular: String, _ plural: String) -> String {
        "\(count) \(count == 1 ? singular : plural)"
    }
}
