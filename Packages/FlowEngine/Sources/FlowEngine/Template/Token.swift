// Token — the lexical units of a template expression (ADR 0022 §1).

/// The punctuation and operators of the expression grammar (ADR 0022 §1). Raw values are the source text.
enum Symbol: String, Sendable, Hashable {
    case dot = "."
    case comma = ","
    case colon = ":"
    case pipe = "|"
    case leftParenthesis = "("
    case rightParenthesis = ")"
    case leftBracket = "["
    case rightBracket = "]"
    case bang = "!"
    case plus = "+"
    case minus = "-"
    case star = "*"
    case slash = "/"
    case equal = "=="
    case notEqual = "!="
    case greater = ">"
    case greaterOrEqual = ">="
    case less = "<"
    case lessOrEqual = "<="
    case and = "&&"
    case or = "||"
}

/// What a token is (ADR 0022 §1). `end` marks the end of the expression: the closing `}}` of a template
/// expression, or the end of a `map:`/`filter:` inner source.
enum TokenKind: Sendable, Hashable {
    case identifier(String)
    case number(Double)
    case string(String)
    case symbol(Symbol)
    case end
}

/// One lexed token and its UTF-16 source range (ADR 0022 §1, §3).
struct Token: Sendable, Hashable {
    let kind: TokenKind
    let range: SourceRange
}
