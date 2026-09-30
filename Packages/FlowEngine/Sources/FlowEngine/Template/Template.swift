// Template — the public entry point of the template language (PRD §8, ADR 0022).

/// One piece of a template: verbatim text, or a `{{ … }}` expression with the range of its delimiters
/// (ADR 0022 §1).
public enum TemplateSegment: Sendable, Hashable {
    case text(String, SourceRange)
    case expression(Expression, SourceRange)
}

/// A parsed template: its source and its text/expression segments in order (ADR 0022 §1).
public struct TemplateProgram: Sendable, Hashable {
    /// The template text as written.
    public let source: String
    /// Text and expressions in source order; empty for an empty template.
    public let segments: [TemplateSegment]

    /// Whether the source is exactly one `{{ expression }}` with nothing around it, not even whitespace —
    /// such a template renders to the expression's typed value (PRD §8, ADR 0022 §2).
    public var isSingleExpression: Bool {
        guard segments.count == 1, case .expression = segments[0] else { return false }
        return true
    }
}

/// The template language: parse, render, and the edit-time API (PRD §8, ADR 0022).
public enum Template {
    /// Whether `source` contains a `{{` and so needs parsing; strings without one are literal text and are
    /// never parsed (ADR 0022 §2, §6).
    public static func containsExpression(_ source: String) -> Bool {
        source.contains("{{")
    }

    /// Parses a template (ADR 0022 §1). Throws the first syntax error, positioned in UTF-16 offsets.
    public static func parse(_ source: String) throws(TemplateError) -> TemplateProgram {
        let units = Array(source.utf16)
        var segments: [TemplateSegment] = []
        var cursor = 0
        while let open = openDelimiter(in: units, from: cursor) {
            if open > cursor {
                segments.append(.text(text(units, cursor, open), SourceRange(start: cursor, end: open)))
            }
            var lexer = Lexer(units: units, position: open + 2, terminator: .close(openedAt: open))
            var parser = try Parser(tokens: lexer.tokenize())
            let node = try parser.parseComplete()
            segments.append(.expression(node.expression, SourceRange(start: open, end: lexer.position)))
            cursor = lexer.position
        }
        if cursor < units.count {
            segments.append(.text(text(units, cursor, units.count), SourceRange(start: cursor, end: units.count)))
        }
        return TemplateProgram(source: source, segments: segments)
    }

    /// Renders a parsed template (ADR 0022 §2): a single expression yields its typed value, anything else a
    /// string. Throws run-time errors (ADR 0022 §3).
    public static func render(
        _ program: TemplateProgram,
        context: [String: JSONValue]
    ) throws(TemplateError) -> JSONValue {
        let evaluator = Evaluator(context: context)
        if program.isSingleExpression, case let .expression(expression, _)? = program.segments.first {
            return try evaluator.evaluate(expression)
        }
        var output = ""
        for segment in program.segments {
            switch segment {
            case let .text(text, _):
                output += text
            case let .expression(expression, _):
                output += try Operators.text(of: evaluator.evaluate(expression))
            }
        }
        return .string(output)
    }

    /// Parses and renders `source` (ADR 0022 §2).
    public static func render(_ source: String, context: [String: JSONValue]) throws(TemplateError) -> JSONValue {
        try render(parse(source), context: context)
    }

    /// Renders every string containing `{{` inside a config value, leaving every other value — and object
    /// keys — untouched (ADR 0022 §2, PRD §7.2).
    public static func renderValue(
        _ value: JSONValue,
        context: [String: JSONValue]
    ) throws(TemplateError) -> JSONValue {
        switch value {
        case let .string(source):
            return try containsExpression(source) ? render(source, context: context) : value
        case let .array(elements):
            var rendered: [JSONValue] = []
            for element in elements {
                try rendered.append(renderValue(element, context: context))
            }
            return .array(rendered)
        case let .object(members):
            var rendered: [String: JSONValue] = [:]
            for (key, member) in members {
                rendered[key] = try renderValue(member, context: context)
            }
            return .object(rendered)
        case .null, .bool, .number:
            return value
        }
    }

    // MARK: - Helpers

    private static func openDelimiter(in units: [UInt16], from start: Int) -> Int? {
        var index = start
        while index + 1 < units.count {
            if units[index] == ASCII.leftBrace, units[index + 1] == ASCII.leftBrace {
                return index
            }
            index += 1
        }
        return nil
    }

    private static func text(_ units: [UInt16], _ start: Int, _ end: Int) -> String {
        String(decoding: units[start ..< end], as: UTF16.self)
    }
}
