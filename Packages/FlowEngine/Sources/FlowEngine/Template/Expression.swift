// Expression — the public AST of the template language (ADR 0022 §1).
//
// The AST is a value type so parsed programs can be cached, compared and handed across actors (ADR 0016).
// Every node carries the UTF-16 range of its source (ADR 0022 §3) for error positions, inspector pills and
// rename.

/// A prefix operator (ADR 0022 §1, §3).
public enum UnaryOperator: String, Sendable, Hashable, CaseIterable {
    /// Logical not; returns a boolean (ADR 0022 §3).
    case not = "!"
    /// Numeric negation; numbers only (ADR 0022 §3).
    case negate = "-"
}

/// An infix operator (ADR 0022 §1 precedence, §3 semantics). Raw values are the source text.
public enum BinaryOperator: String, Sendable, Hashable, CaseIterable {
    case or = "||"
    case and = "&&"
    case equal = "=="
    case notEqual = "!="
    case greater = ">"
    case greaterOrEqual = ">="
    case less = "<"
    case lessOrEqual = "<="
    case add = "+"
    case subtract = "-"
    case multiply = "*"
    case divide = "/"
}

/// One `| name: arg, …` step of a filtered expression (ADR 0022 §1, §4).
public struct FilterApplication: Sendable, Hashable {
    /// The filter name, checked against the ADR 0022 §4 table at parse time.
    public var name: String
    /// The UTF-16 range of the filter name.
    public var nameRange: SourceRange
    /// The argument expressions, evaluated in the enclosing context (ADR 0022 §1).
    public var arguments: [Expression]
    /// For `map:` and `filter:`, the string argument parsed as an expression and evaluated per element
    /// (ADR 0022 §5); `nil` for every other filter. Its ranges all point at the outer string literal.
    public var inner: Expression?
}

/// A key in a static path: an object member or an array index (ADR 0022 §6 references and shapes).
public enum PathKey: Sendable, Hashable {
    case key(String)
    case index(Int)
}

/// A parsed template expression (ADR 0022 §1). Each case's last associated value is its source range.
public indirect enum Expression: Sendable, Hashable {
    /// A string, number, `true`, `false` or `null` literal.
    case literal(JSONValue, SourceRange)
    /// A root identifier, looked up in the context (ADR 0022 §3).
    case identifier(String, SourceRange)
    /// `base.name`.
    case member(Expression, String, SourceRange)
    /// `base[key]`; the key evaluates to a string (member) or an integral number (index) (ADR 0022 §3).
    case index(Expression, Expression, SourceRange)
    /// `!operand` or `-operand`.
    case unary(UnaryOperator, Expression, SourceRange)
    /// `lhs op rhs`.
    case binary(BinaryOperator, Expression, Expression, SourceRange)
    /// `base | filter: args`.
    case filter(Expression, FilterApplication, SourceRange)
    /// `( expression )`.
    case parenthesized(Expression, SourceRange)

    /// The UTF-16 range of the node's source (ADR 0022 §3).
    public var range: SourceRange {
        switch self {
        case let .literal(_, range), let .identifier(_, range), let .member(_, _, range), let .index(_, _, range),
             let .unary(_, _, range), let .binary(_, _, _, range), let .filter(_, _, range),
             let .parenthesized(_, range):
            range
        }
    }
}
