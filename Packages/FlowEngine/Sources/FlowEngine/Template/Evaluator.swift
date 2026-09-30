// Evaluator — ADR 0022 §3 semantics over the parsed AST.
//
// Pure: no I/O, no logging, nothing but the context it is handed (ADR 0022 §7). Recursion depth is bounded
// by the parser's AST depth cap.

import Foundation

/// Evaluates expressions against a context of roots (ADR 0022 §3, PRD §6.1).
struct Evaluator {
    /// The roots: upstream slugs and the built-ins, or an element's scope inside `map:`/`filter:` (§5).
    let context: [String: JSONValue]
    /// The outer context's `env` root, kept for `format_date`'s time zone even inside `map:`/`filter:`,
    /// where `env` itself is not visible (ADR 0022 §4, §5).
    let environment: JSONValue

    /// An evaluator over a top-level context (ADR 0022 §3).
    init(context: [String: JSONValue]) {
        self.init(context: context, environment: context["env"] ?? .null)
    }

    init(context: [String: JSONValue], environment: JSONValue) {
        self.context = context
        self.environment = environment
    }

    /// The expression's value (ADR 0022 §3). Unknown roots, keys and indexes yield `null`.
    func evaluate(_ expression: Expression) throws(TemplateError) -> JSONValue {
        switch expression {
        case let .literal(value, _):
            value
        case let .identifier(name, _):
            context[name] ?? .null
        case let .member(base, name, _):
            try evaluate(base)[name] ?? .null
        case let .index(base, key, _):
            try Operators.lookup(evaluate(base), key: evaluate(key), range: key.range)
        case let .unary(op, operand, range):
            try Operators.unary(op, evaluate(operand), range: range)
        case let .binary(op, lhs, rhs, range):
            try binary(op, lhs, rhs, range: range)
        case let .filter(base, application, range):
            try filter(application, on: base, range: range)
        case let .parenthesized(inner, _):
            try evaluate(inner)
        }
    }

    /// `&&`/`||` short-circuit and return booleans; everything else evaluates both sides (ADR 0022 §3).
    private func binary(
        _ op: BinaryOperator,
        _ lhs: Expression,
        _ rhs: Expression,
        range: SourceRange
    ) throws(TemplateError) -> JSONValue {
        let left = try evaluate(lhs)
        switch op {
        case .and:
            return try Operators.isTruthy(left) ? .bool(Operators.isTruthy(evaluate(rhs))) : false
        case .or:
            return try Operators.isTruthy(left) ? true : .bool(Operators.isTruthy(evaluate(rhs)))
        case .equal, .notEqual:
            return try .bool(Operators.looselyEqual(left, evaluate(rhs)) == (op == .equal))
        case .greater, .greaterOrEqual, .less, .lessOrEqual:
            return try Operators.order(op, left, evaluate(rhs), range: range)
        case .add, .subtract, .multiply, .divide:
            return try Operators.arithmetic(op, left, evaluate(rhs), range: range)
        }
    }

    /// Applies one filter (ADR 0022 §4): `null` input short-circuits to `null` unless the filter handles it.
    private func filter(
        _ application: FilterApplication,
        on base: Expression,
        range: SourceRange
    ) throws(TemplateError) -> JSONValue {
        let input = try evaluate(base)
        var arguments: [JSONValue] = []
        for argument in application.arguments {
            try arguments.append(evaluate(argument))
        }
        guard let spec = Filters.table[application.name] else { return input }
        if input.isNull, !spec.acceptsNull {
            return .null
        }
        let call = FilterCall(
            application: application,
            input: input,
            arguments: arguments,
            range: SourceRange(start: application.nameRange.start, end: range.end),
            environment: environment
        )
        return try spec.apply(call)
    }
}

/// The operator semantics of ADR 0022 §3 and D-17.
enum Operators {
    /// Only `null` and `false` are falsy (ADR 0022 §3, Liquid semantics).
    static func isTruthy(_ value: JSONValue) -> Bool {
        value != .null && value != .bool(false)
    }

    /// `base[key]`: a string key is a member, a whole number an index; anything else is `typeMismatch`.
    static func lookup(_ base: JSONValue, key: JSONValue, range: SourceRange) throws(TemplateError) -> JSONValue {
        if case let .string(name) = key {
            return base[name] ?? .null
        }
        if let index = key.intValue {
            return base[index] ?? .null
        }
        throw TemplateError(
            code: .typeMismatch,
            message: "a bracket key must be a string or a whole number, got \(key.typeName)",
            range: range
        )
    }

    static func unary(_ op: UnaryOperator, _ value: JSONValue, range: SourceRange) throws(TemplateError) -> JSONValue {
        switch op {
        case .not:
            return .bool(!isTruthy(value))
        case .negate:
            guard case let .number(number) = value else {
                throw TemplateError(
                    code: .typeMismatch,
                    message: "operator '-' needs a number, got \(value.typeName)",
                    range: range
                )
            }
            return .number(-number)
        }
    }

    /// The number a value stands for in a comparison (D-17): a number, or a string whose trimmed text is a
    /// JSON number.
    static func numeric(_ value: JSONValue) -> Double? {
        switch value {
        case let .number(number): number
        case let .string(text): numeric(text)
        case .null, .bool, .array, .object: nil
        }
    }

    /// The trimmed text as a number when it matches the JSON number grammar exactly (D-17).
    static func numeric(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return isJSONNumber(Array(trimmed.utf8)) ? Double(trimmed) : nil
    }

    /// `-? ( 0 | [1-9][0-9]* ) ( . [0-9]+ )? ( [eE] [+-]? [0-9]+ )?` (RFC 8259 §6).
    static func isJSONNumber(_ bytes: [UInt8]) -> Bool {
        var cursor = 0
        func byte() -> UInt8 {
            cursor < bytes.count ? bytes[cursor] : 0
        }
        func digits() -> Int {
            let start = cursor
            while (0x30 ... 0x39).contains(byte()) {
                cursor += 1
            }
            return cursor - start
        }
        if byte() == 0x2D {
            cursor += 1
        }
        if byte() == 0x30 {
            cursor += 1
        } else if digits() == 0 {
            return false
        }
        if byte() == 0x2E {
            cursor += 1
            guard digits() > 0 else { return false }
        }
        if byte() | 0x20 == 0x65 {
            cursor += 1
            cursor += byte() == 0x2B || byte() == 0x2D ? 1 : 0
            guard digits() > 0 else { return false }
        }
        return cursor == bytes.count
    }

    /// `==` is numeric when both sides are numeric (D-17), deep `JSONValue` equality otherwise.
    static func looselyEqual(_ lhs: JSONValue, _ rhs: JSONValue) -> Bool {
        if let left = numeric(lhs), let right = numeric(rhs) {
            return left == right
        }
        return lhs == rhs
    }

    /// The comparison signs each ordering operator accepts.
    private static let orderings: [BinaryOperator: Set<Int>] = [
        .greater: [1],
        .greaterOrEqual: [0, 1],
        .less: [-1],
        .lessOrEqual: [-1, 0],
    ]

    /// `< <= > >=` (D-17): numeric when both sides are numeric, Unicode scalar order for two strings,
    /// `false` when either side is `null`, `incomparable` otherwise.
    static func order(
        _ op: BinaryOperator,
        _ lhs: JSONValue,
        _ rhs: JSONValue,
        range: SourceRange
    ) throws(TemplateError) -> JSONValue {
        guard let sign = try comparison(lhs, rhs, op: op, range: range) else { return false }
        return .bool(orderings[op]?.contains(sign) == true)
    }

    /// -1, 0 or 1; `nil` when a `null` side makes the comparison false.
    private static func comparison(
        _ lhs: JSONValue,
        _ rhs: JSONValue,
        op: BinaryOperator,
        range: SourceRange
    ) throws(TemplateError) -> Int? {
        if let left = numeric(lhs), let right = numeric(rhs) {
            return left < right ? -1 : (left > right ? 1 : 0)
        }
        if case let .string(left) = lhs, case let .string(right) = rhs {
            let (leftScalars, rightScalars) = (left.unicodeScalars, right.unicodeScalars)
            if leftScalars.elementsEqual(rightScalars) {
                return 0
            }
            return leftScalars.lexicographicallyPrecedes(rightScalars) ? -1 : 1
        }
        if lhs.isNull || rhs.isNull {
            return nil
        }
        throw TemplateError(
            code: .incomparable,
            message: "operator '\(op.rawValue)' cannot order \(lhs.typeName) and \(rhs.typeName)",
            range: range
        )
    }

    private static let arithmetics: [BinaryOperator: @Sendable (Double, Double) -> Double] = [
        .add: { $0 + $1 },
        .subtract: { $0 - $1 },
        .multiply: { $0 * $1 },
        .divide: { $0 / $1 },
    ]

    /// `+` on two numbers or two strings; `- * /` on numbers (ADR 0022 §3).
    static func arithmetic(
        _ op: BinaryOperator,
        _ lhs: JSONValue,
        _ rhs: JSONValue,
        range: SourceRange
    ) throws(TemplateError) -> JSONValue {
        if op == .add, case let .string(left) = lhs, case let .string(right) = rhs {
            return .string(left + right)
        }
        guard case let .number(left) = lhs, case let .number(right) = rhs else {
            throw TemplateError(
                code: .typeMismatch,
                message: "operator '\(op.rawValue)' cannot combine \(lhs.typeName) and \(rhs.typeName)",
                range: range
            )
        }
        if op == .divide, right == 0 {
            throw TemplateError(code: .divisionByZero, message: "division by zero", range: range)
        }
        guard let operation = arithmetics[op] else { return lhs }
        return try finite(operation(left, right), range: range)
    }

    /// The number, or `notFinite` for an infinite or NaN result (ADR 0022 §3).
    static func finite(_ number: Double, range: SourceRange) throws(TemplateError) -> JSONValue {
        guard number.isFinite else {
            throw TemplateError(code: .notFinite, message: "the result is not a finite number", range: range)
        }
        return .number(number)
    }

    /// The text of a value inside a string template (ADR 0022 §2): `null` → empty, strings verbatim,
    /// everything else compact JSON.
    static func text(of value: JSONValue) -> String {
        switch value {
        case .null: ""
        case let .string(text): text
        case .bool, .number, .array, .object: value.description
        }
    }
}
