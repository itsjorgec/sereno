// PillSegmenter — splits a template into text runs and `{{ … }}` pills with their DESIGN §8 state
// (ADR 0004, ADR 0022 §3/§6, D-14). UIKit-free; every range is in UTF-16 offsets (ADR 0022 §3).

import FlowEngine

/// How a pill is drawn (DESIGN §8 "Template editor").
public enum PillState: Sendable, Hashable {
    /// Every reference resolves: `accent` on `accentSoft`.
    case resolved
    /// A reference names a slug that is not upstream: `textTertiary` on `surfaceActive`, tooltip
    /// ``PillSegmenter/offPathTooltip``.
    case offPath
    /// An unknown root, path or filter, or a syntax error: `warning` on `warningSoft`.
    case unknown
}

/// One `{{ … }}` expression as the editor shows it (DESIGN §8, D-14).
public struct Pill: Sendable, Hashable {
    /// The UTF-16 range of the whole `{{ … }}` in the template source, delimiters included.
    public var range: SourceRange
    /// The expression source between the delimiters, trimmed — the pill's text (`trigger.value | round: 1`).
    public var expression: String
    /// The DESIGN §8 style.
    public var state: PillState
    /// The issues inside this pill, with ranges in the template source (ADR 0022 §6).
    public var issues: [TemplateIssue]
    /// Whether the source has the closing `}}` (an unterminated `{{` runs to the end of the text).
    public var isTerminated: Bool

    public init(
        range: SourceRange,
        expression: String,
        state: PillState,
        issues: [TemplateIssue] = [],
        isTerminated: Bool = true
    ) {
        self.range = range
        self.expression = expression
        self.state = state
        self.issues = issues
        self.isTerminated = isTerminated
    }

    /// Whether the pill failed to parse.
    public var isSyntaxError: Bool {
        issues.contains { $0.severity == .error }
    }

    /// The tooltip line for the pill: the off-path explanation or the first issue's message.
    public var tooltip: String? {
        switch state {
        case .resolved: nil
        case .offPath: PillSegmenter.offPathTooltip
        case .unknown: issues.first?.message
        }
    }
}

/// A run of a segmented template (DESIGN §8).
public enum PillSegment: Sendable, Hashable {
    /// Verbatim text.
    case text(SourceRange)
    /// A `{{ … }}` pill.
    case pill(Pill)

    /// The UTF-16 range of the run in the template source.
    public var range: SourceRange {
        switch self {
        case let .text(range): range
        case let .pill(pill): pill.range
        }
    }

    /// The pill, when the run is one.
    public var pill: Pill? {
        if case let .pill(pill) = self {
            pill
        } else {
            nil
        }
    }
}

/// What the pill hover popover shows: the expression, the resolved sample value and its JSON type
/// (DESIGN §8 "Hovering a pill shows the resolved sample value and its JSON type").
public struct PillHoverInfo: Sendable, Hashable {
    /// The expression source (`trigger.value | round: 1`).
    public var expression: String
    /// The sample value as text; ``TemplateValueText/unavailable`` when it cannot be computed.
    public var valueText: String
    /// The JSON type name (`number`, `object`, …), `unresolved` for unknown pills, `—` for run-time errors.
    public var typeName: String
    /// Whether the value came from a declared output shape rather than a run (DESIGN §8 "declared shape").
    public var isDeclared: Bool
    /// A muted explanation line (off-path tooltip or the first issue's message).
    public var note: String?
    /// The pill state, for the badge colour.
    public var state: PillState
}

/// Splits templates into pills and computes their state and hover values (DESIGN §8).
public enum PillSegmenter {
    /// The tooltip of an off-path pill (DESIGN §8).
    public static let offPathTooltip = "branch did not execute, resolves to null"

    /// The text and pill runs of `source`, in order, covering it exactly. Each `{{ … }}` is parsed on its own,
    /// so one broken expression does not hide the pills around it; a syntax error makes the `{{` up to the next
    /// `}}` (or the end) one ``PillState/unknown`` pill.
    public static func segments(of source: String, context: TemplateContext) -> [PillSegment] {
        let units = Array(source.utf16)
        var segments: [PillSegment] = []
        var cursor = 0
        while let open = find(opening, in: units, from: cursor) {
            if open > cursor {
                segments.append(.text(SourceRange(start: cursor, end: open)))
            }
            let pill = pill(at: open, in: units, context: context)
            segments.append(.pill(pill))
            cursor = pill.range.end
        }
        if cursor < units.count {
            segments.append(.text(SourceRange(start: cursor, end: units.count)))
        }
        return segments
    }

    /// Every issue of every pill in `source`, in source order.
    public static func issues(in source: String, context: TemplateContext) -> [TemplateIssue] {
        segments(of: source, context: context).flatMap { $0.pill?.issues ?? [] }
    }

    /// The hover popover content of `pill` (DESIGN §8). Bare paths resolve through the context (so a root
    /// without a run shows its declared shape); other expressions render against the samples, and a run-time
    /// error shows ``TemplateValueText/unavailable``.
    public static func hoverInfo(for pill: Pill, context: TemplateContext) -> PillHoverInfo {
        var info = PillHoverInfo(
            expression: pill.expression,
            valueText: TemplateValueText.unavailable,
            typeName: "unresolved",
            isDeclared: false,
            note: pill.tooltip,
            state: pill.state
        )
        switch pill.state {
        case .unknown:
            return info
        case .offPath:
            info.valueText = "null"
            info.typeName = "null"
            return info
        case .resolved:
            break
        }
        if let path = TemplatePath.parse(pill.expression) {
            let resolved = context.resolve(path)
            let value = resolved.value ?? .null
            info.isDeclared = resolved.isDeclared
            info.valueText = TemplateValueText.hover(value)
            info.typeName = resolved.isDeclared ? declaredTypeName(value) : value.typeName
            return info
        }
        do {
            let value = try Template.render("{{ \(pill.expression) }}", context: context.samples)
            info.valueText = TemplateValueText.hover(value)
            info.typeName = value.typeName
        } catch {
            info.typeName = TemplateValueText.unavailable
            info.note = error.message
        }
        return info
    }

    /// The type a declared-shape node stands for: its leaf name (`number`, `any`, …) or `object`/`array`.
    public static func declaredTypeName(_ shape: JSONValue) -> String {
        if case let .string(leaf) = shape {
            return leaf
        }
        return shape.typeName
    }

    /// The state of a pill with these issues (DESIGN §8): any error or unknown root/path wins, then off-path.
    public static func state(for issues: [TemplateIssue]) -> PillState {
        var state = PillState.resolved
        for issue in issues {
            switch issue.kind {
            case .syntax, .unresolvedRoot, .unknownPath:
                return .unknown
            case .offPathReference:
                state = .offPath
            }
        }
        return state
    }

    // MARK: - Helpers

    private static let opening: [UInt16] = Array("{{".utf16)
    private static let closing: [UInt16] = Array("}}".utf16)

    /// The pill opened at `open`: the shortest `{{ … }}` that parses as one expression, trying each `}}` in
    /// turn only while the failure is a string still open at that `}}` (a `}}` inside a string literal).
    private static func pill(at open: Int, in units: [UInt16], context: TemplateContext) -> Pill {
        var searchFrom = open + 2
        var firstClose: Int?
        var firstError: TemplateError?
        while let close = find(closing, in: units, from: searchFrom) {
            firstClose = firstClose ?? close
            let end = close + 2
            let source = String(decoding: units[open ..< end], as: UTF16.self)
            do {
                let program = try Template.parse(source)
                if program.isSingleExpression {
                    let issues = Template.validate(program, scope: context.scope).map { shifted($0, by: open) }
                    return Pill(
                        range: SourceRange(start: open, end: end),
                        expression: expressionText(units, open: open, end: end),
                        state: state(for: issues),
                        issues: issues
                    )
                }
                break
            } catch {
                firstError = firstError ?? error
                guard error.code == .unterminatedString else { break }
                searchFrom = close + 1
            }
        }
        let end = firstClose.map { $0 + 2 } ?? units.count
        let error = firstError ?? syntaxError(units, open: open)
        let issue = TemplateIssue(
            kind: .syntax(shifted(error, by: open)),
            severity: .error,
            range: shifted(error.range, by: open),
            message: error.message
        )
        return Pill(
            range: SourceRange(start: open, end: end),
            expression: expressionText(units, open: open, end: end),
            state: .unknown,
            issues: [issue],
            isTerminated: firstClose != nil
        )
    }

    /// The error `Template.parse` reports for the unterminated tail starting at `open`.
    private static func syntaxError(_ units: [UInt16], open: Int) -> TemplateError {
        let tail = String(decoding: units[open...], as: UTF16.self)
        do {
            _ = try Template.parse(tail)
        } catch {
            return error
        }
        // Unreachable in practice: a tail with no `}}` never parses.
        return TemplateError(
            code: .unterminatedExpression,
            message: "The expression is not closed with }}.",
            range: SourceRange(start: 0, end: 2)
        )
    }

    /// The text between the delimiters, trimmed; the closing `}}` is dropped only when present.
    private static func expressionText(_ units: [UInt16], open: Int, end: Int) -> String {
        let hasClose = end - open >= 4 && Array(units[(end - 2) ..< end]) == closing
        let inner = units[(open + 2) ..< (hasClose ? end - 2 : end)]
        return String(decoding: inner, as: UTF16.self).trimmingWhitespace()
    }

    private static func find(_ needle: [UInt16], in units: [UInt16], from start: Int) -> Int? {
        var index = start
        while index + 1 < units.count {
            if units[index] == needle[0], units[index + 1] == needle[1] {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func shifted(_ issue: TemplateIssue, by offset: Int) -> TemplateIssue {
        var issue = issue
        issue.range = shifted(issue.range, by: offset)
        if case let .syntax(error) = issue.kind {
            issue.kind = .syntax(shifted(error, by: offset))
        }
        return issue
    }

    private static func shifted(_ error: TemplateError, by offset: Int) -> TemplateError {
        var error = error
        error.range = shifted(error.range, by: offset)
        return error
    }

    private static func shifted(_ range: SourceRange, by offset: Int) -> SourceRange {
        SourceRange(start: range.start + offset, end: range.end + offset)
    }
}

extension String {
    /// The string without leading and trailing spaces, tabs and newlines (Foundation-free).
    func trimmingWhitespace() -> String {
        let isSpace: (Character) -> Bool = { $0 == " " || $0 == "\t" || $0 == "\n" || $0 == "\r" }
        guard let first = firstIndex(where: { !isSpace($0) }), let last = lastIndex(where: { !isSpace($0) }) else {
            return ""
        }
        return String(self[first ... last])
    }
}
