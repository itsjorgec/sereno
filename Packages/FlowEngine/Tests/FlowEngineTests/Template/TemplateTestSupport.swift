@testable import FlowEngine

/// Shared fixtures and helpers for the template-language suites (ADR 0022).
enum TemplateFixture {
    static let context: [String: JSONValue] = [
        "trigger": ["value": 18.44, "device": ["room": "Living room"], "state": "on"],
        "weather": [
            "body": [
                "main": ["temp": 18.4, "humidity": 60],
                "weather": [["description": "clear"]],
                "content-type": "json",
            ],
        ],
        "lamps": [
            ["name": "a", "state": "on", "level": 10],
            ["name": "b", "state": "off", "level": 60],
        ],
        "nums": [3, 1, 2],
        "nums_copy": [3, 1, 2],
        "mixed": [nil, true, "a", 1.5],
        "nested": [[1], [2]],
        "words": ["x", 1],
        "empty_list": [],
        "empty_object": [:],
        "huge": [1e308, 1e308],
        "i": 1,
        "key": "BODY",
        "text": "  Hello  ",
        "stamps": ["2026-09-30T18:51:00Z"],
        "flags": [["item": 5]],
        "env": ["timezone": "Europe/Madrid"],
        "now": "2026-09-30T18:51:00Z",
        "credentials": ["token": "hunter2-secret"],
    ]

    /// Renders `source` against `context`, returning the value or the error.
    static func run(_ source: String, _ context: [String: JSONValue] = context) -> Result<JSONValue, TemplateError> {
        do {
            return try .success(Template.render(source, context: context))
        } catch {
            return .failure(error)
        }
    }

    /// The parse error of `source`, or `nil` when it parses.
    static func parseError(_ source: String) -> TemplateError? {
        do {
            _ = try Template.parse(source)
            return nil
        } catch {
            return error
        }
    }

    /// The single expression of `{{ … }}` source, as a compact S-expression for precedence checks.
    static func tree(_ source: String) throws -> String {
        let program = try Template.parse(source)
        guard case let .expression(expression, _)? = program.segments.first else { return "<none>" }
        return sexp(expression)
    }

    static func sexp(_ expression: Expression) -> String {
        switch expression {
        case let .literal(value, _): value.description
        case let .identifier(name, _): name
        case let .member(base, name, _): "(. \(sexp(base)) \(name))"
        case let .index(base, key, _): "([] \(sexp(base)) \(sexp(key)))"
        case let .unary(op, operand, _): "(\(op.rawValue) \(sexp(operand)))"
        case let .binary(op, lhs, rhs, _): "(\(op.rawValue) \(sexp(lhs)) \(sexp(rhs)))"
        case let .filter(base, application, _):
            "(| \(sexp(base)) \(application.name)" + application.arguments.map { " " + sexp($0) }.joined() + ")"
        case let .parenthesized(inner, _): "(() \(sexp(inner)))"
        }
    }

    static func range(_ start: Int, _ end: Int) -> SourceRange {
        SourceRange(start: start, end: end)
    }
}
