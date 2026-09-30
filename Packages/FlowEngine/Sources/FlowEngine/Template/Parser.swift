// Parser — recursive descent over the ADR 0022 §1 grammar.
//
// Recursion is bounded (ADR 0022 §1, §7): `(`, `[` and `map:`/`filter:` inner expressions nest at most
// `maxNesting` deep, prefix operators are collected iteratively, and every AST node's depth is capped at
// `maxDepth` so evaluation, hashing and deallocation of an imported document cannot exhaust the stack.

/// A parsed node and the depth of the tree below it (for the recursion cap, ADR 0022 §7).
struct ParsedNode {
    let expression: Expression
    let depth: Int

    var range: SourceRange {
        expression.range
    }
}

/// Parses one expression's tokens (ADR 0022 §1).
struct Parser {
    /// The deepest `(`/`[`/inner-expression nesting allowed (ADR 0022 §1).
    static let maxNesting = 32
    /// The deepest AST allowed, bounding long operator/filter/path chains (ADR 0022 §7).
    static let maxDepth = 128

    /// Binary precedence levels, loosest first (ADR 0022 §1).
    private static let levels: [[BinaryOperator]] = [
        [.or],
        [.and],
        [.equal, .notEqual],
        [.greater, .greaterOrEqual, .less, .lessOrEqual],
        [.add, .subtract],
        [.multiply, .divide],
    ]

    private static let keywords: [String: JSONValue] = ["true": true, "false": false, "null": nil]

    private let tokens: [Token]
    private var index = 0
    private var nesting: Int

    init(tokens: [Token], nesting: Int = 0) {
        self.tokens = tokens
        self.nesting = nesting
    }

    /// Parses the whole token list; anything after the expression is `unexpectedToken` (ADR 0022 §1).
    mutating func parseComplete() throws(TemplateError) -> ParsedNode {
        let node = try parseBinary(level: 0)
        guard current.kind == .end else { throw Self.unexpected(current) }
        return node
    }

    // MARK: - Grammar

    private mutating func parseBinary(level: Int) throws(TemplateError) -> ParsedNode {
        guard level < Self.levels.count else { return try parseUnary() }
        var lhs = try parseBinary(level: level + 1)
        while let op = binaryOperator(at: level) {
            advance()
            let rhs = try parseBinary(level: level + 1)
            let range = SourceRange(start: lhs.range.start, end: rhs.range.end)
            lhs = try Self.node(.binary(op, lhs.expression, rhs.expression, range), [lhs, rhs])
        }
        return lhs
    }

    private func binaryOperator(at level: Int) -> BinaryOperator? {
        guard case let .symbol(symbol) = current.kind, let op = BinaryOperator(rawValue: symbol.rawValue),
              Self.levels[level].contains(op) else { return nil }
        return op
    }

    /// `( "!" | "-" ) unary | filtered`, with the prefix run collected iteratively.
    private mutating func parseUnary() throws(TemplateError) -> ParsedNode {
        var prefixes: [(op: UnaryOperator, start: Int)] = []
        while case let .symbol(symbol) = current.kind, let op = UnaryOperator(rawValue: symbol.rawValue) {
            prefixes.append((op, current.range.start))
            advance()
        }
        var node = try parseFiltered()
        for prefix in prefixes.reversed() {
            let range = SourceRange(start: prefix.start, end: node.range.end)
            node = try Self.node(.unary(prefix.op, node.expression, range), [node])
        }
        return node
    }

    private mutating func parseFiltered() throws(TemplateError) -> ParsedNode {
        var node = try parsePostfix()
        while current.kind == .symbol(.pipe) {
            advance()
            node = try parseFilter(on: node)
        }
        return node
    }

    private mutating func parseFilter(on base: ParsedNode) throws(TemplateError) -> ParsedNode {
        guard case let .identifier(name) = current.kind else { throw Self.unexpected(current) }
        let nameRange = current.range
        advance()
        guard let spec = Filters.table[name] else {
            throw TemplateError(code: .unknownFilter, message: "unknown filter '\(name)'", range: nameRange)
        }
        var arguments: [ParsedNode] = []
        if current.kind == .symbol(.colon) {
            advance()
            try arguments.append(parseArgument())
            while current.kind == .symbol(.comma) {
                advance()
                try arguments.append(parseArgument())
            }
        }
        let end = arguments.last?.range.end ?? nameRange.end
        guard spec.arity.contains(arguments.count) else {
            throw TemplateError(
                code: .filterArity,
                message: "filter '\(name)' takes \(spec.arityDescription), got \(arguments.count)",
                range: SourceRange(start: nameRange.start, end: end)
            )
        }
        let inner = spec.takesExpression ? try parseInner(of: name, argument: arguments[0]) : nil
        let application = FilterApplication(
            name: name,
            nameRange: nameRange,
            arguments: arguments.map(\.expression),
            inner: inner?.expression
        )
        let range = SourceRange(start: base.range.start, end: end)
        return try Self.node(
            .filter(base.expression, application, range),
            [base] + arguments + (inner.map { [$0] } ?? [])
        )
    }

    /// `postfix | "-" number` (ADR 0022 §1).
    private mutating func parseArgument() throws(TemplateError) -> ParsedNode {
        guard current.kind == .symbol(.minus) else { return try parsePostfix() }
        let start = current.range.start
        advance()
        guard case let .number(value) = current.kind else { throw Self.unexpected(current) }
        let range = SourceRange(start: start, end: current.range.end)
        advance()
        return ParsedNode(expression: .literal(.number(-value), range), depth: 1)
    }

    /// Parses the string argument of `map:`/`filter:` as an expression; every range, including those of
    /// its errors, is the outer literal's (ADR 0022 §1).
    private func parseInner(of name: String, argument: ParsedNode) throws(TemplateError) -> ParsedNode {
        guard case let .literal(.string(source), range) = argument.expression else {
            throw TemplateError(
                code: .unexpectedToken,
                message: "the argument of '\(name)' must be a string literal",
                range: argument.range
            )
        }
        let depth = try deeperNesting(at: range)
        var lexer = Lexer(units: Array(source.utf16), position: 0, terminator: .endOfSource, override: range)
        var parser = try Parser(tokens: lexer.tokenize(), nesting: depth)
        return try parser.parseComplete()
    }

    private mutating func parsePostfix() throws(TemplateError) -> ParsedNode {
        var node = try parsePrimary()
        while case let .symbol(symbol) = current.kind, symbol == .dot || symbol == .leftBracket {
            advance()
            node = try symbol == .dot ? parseMember(of: node) : parseIndex(of: node)
        }
        return node
    }

    private mutating func parseMember(of base: ParsedNode) throws(TemplateError) -> ParsedNode {
        guard case let .identifier(name) = current.kind else { throw Self.unexpected(current) }
        let range = SourceRange(start: base.range.start, end: current.range.end)
        advance()
        return try Self.node(.member(base.expression, name, range), [base])
    }

    private mutating func parseIndex(of base: ParsedNode) throws(TemplateError) -> ParsedNode {
        let outer = nesting
        nesting = try deeperNesting(at: tokens[index - 1].range)
        let key = try parseBinary(level: 0)
        let close = try expect(.rightBracket)
        nesting = outer
        let range = SourceRange(start: base.range.start, end: close.range.end)
        return try Self.node(.index(base.expression, key.expression, range), [base, key])
    }

    private mutating func parsePrimary() throws(TemplateError) -> ParsedNode {
        let token = current
        switch token.kind {
        case let .number(value):
            advance()
            return ParsedNode(expression: .literal(.number(value), token.range), depth: 1)
        case let .string(value):
            advance()
            return ParsedNode(expression: .literal(.string(value), token.range), depth: 1)
        case let .identifier(name):
            advance()
            let expression = Self.keywords[name].map { Expression.literal($0, token.range) } ?? Expression.identifier(
                name,
                token.range
            )
            return ParsedNode(expression: expression, depth: 1)
        case .symbol(.leftParenthesis):
            return try parseParenthesized()
        case .symbol, .end:
            throw Self.unexpected(token)
        }
    }

    private mutating func parseParenthesized() throws(TemplateError) -> ParsedNode {
        let open = current
        let outer = nesting
        nesting = try deeperNesting(at: open.range)
        advance()
        let inner = try parseBinary(level: 0)
        let close = try expect(.rightParenthesis)
        nesting = outer
        let range = SourceRange(start: open.range.start, end: close.range.end)
        return try Self.node(.parenthesized(inner.expression, range), [inner])
    }

    // MARK: - Helpers

    private var current: Token {
        tokens[index]
    }

    private mutating func advance() {
        index += 1
    }

    private mutating func expect(_ symbol: Symbol) throws(TemplateError) -> Token {
        let token = current
        guard token.kind == .symbol(symbol) else { throw Self.unexpected(token) }
        advance()
        return token
    }

    private func deeperNesting(at range: SourceRange) throws(TemplateError) -> Int {
        guard nesting < Self.maxNesting else {
            throw TemplateError(
                code: .nestingTooDeep,
                message: "brackets and parentheses nest more than \(Self.maxNesting) deep",
                range: range
            )
        }
        return nesting + 1
    }

    private static func node(_ expression: Expression, _ children: [ParsedNode]) throws(TemplateError) -> ParsedNode {
        let depth = children.reduce(0) { max($0, $1.depth) } + 1
        guard depth <= maxDepth else {
            throw TemplateError(
                code: .nestingTooDeep,
                message: "expression is nested more than \(maxDepth) levels deep",
                range: expression.range
            )
        }
        return ParsedNode(expression: expression, depth: depth)
    }

    /// `unexpectedEnd` at the end of the expression, `unexpectedToken` anywhere else (ADR 0022 §3).
    private static func unexpected(_ token: Token) -> TemplateError {
        let found: String
        switch token.kind {
        case .end:
            return TemplateError(code: .unexpectedEnd, message: "expression ends too early", range: token.range)
        case let .identifier(name):
            found = "identifier '\(name)'"
        case .number:
            found = "number"
        case .string:
            found = "string"
        case let .symbol(symbol):
            found = "'\(symbol.rawValue)'"
        }
        return TemplateError(code: .unexpectedToken, message: "unexpected \(found)", range: token.range)
    }
}
