// Lexer — hand-written, linear scanner over UTF-16 code units (ADR 0022 §1).
//
// Working in UTF-16 keeps every `SourceRange` in the unit the editor uses (ADR 0022 §3) without an offset
// map. All grammar characters are ASCII, so a surrogate pair is never split except when reporting an
// unexpected character, where the whole scalar is covered.

/// Tokenizes one expression: either the body of a `{{ … }}` (ending at `}}`) or the inner source of a
/// `map:`/`filter:` string argument (ending at the end of the string) (ADR 0022 §1).
struct Lexer {
    /// Where the expression ends (ADR 0022 §1).
    enum Terminator {
        /// At `}}`; reaching the end of the source first is `unterminatedExpression` for the `{{` at `openedAt`.
        case close(openedAt: Int)
        /// At the end of the source (the inner expression of `map:`/`filter:`).
        case endOfSource
    }

    private let units: [UInt16]
    /// The offset of the next unread code unit; after `tokenize()` on a `.close` lexer, the offset after `}}`.
    private(set) var position: Int
    private let terminator: Terminator
    /// When set, every token and error takes this range: inner `map:`/`filter:` expressions report positions
    /// on the outer string literal (ADR 0022 §1).
    private let override: SourceRange?

    init(units: [UInt16], position: Int, terminator: Terminator, override: SourceRange? = nil) {
        self.units = units
        self.position = position
        self.terminator = terminator
        self.override = override
    }

    /// Every token of the expression, the last one always `.end` (ADR 0022 §1).
    mutating func tokenize() throws(TemplateError) -> [Token] {
        var tokens: [Token] = []
        while true {
            skipWhitespace()
            guard position < units.count else { return try tokens + [endOfSource()] }
            if isAtClose {
                tokens.append(Token(kind: .end, range: range(position, position + 2)))
                position += 2
                return tokens
            }
            try tokens.append(nextToken())
        }
    }

    // MARK: - Tokens

    private var isAtClose: Bool {
        guard case .close = terminator, position + 1 < units.count else { return false }
        return units[position] == ASCII.rightBrace && units[position + 1] == ASCII.rightBrace
    }

    private func endOfSource() throws(TemplateError) -> Token {
        switch terminator {
        case let .close(openedAt):
            throw TemplateError(
                code: .unterminatedExpression,
                message: "'{{' is not closed by '}}'",
                range: range(openedAt, units.count)
            )
        case .endOfSource:
            return Token(kind: .end, range: range(units.count, units.count))
        }
    }

    private mutating func nextToken() throws(TemplateError) -> Token {
        let unit = units[position]
        if ASCII.isIdentifierStart(unit) {
            return identifier()
        }
        if ASCII.isDigit(unit) {
            return try number()
        }
        if unit == ASCII.singleQuote || unit == ASCII.doubleQuote {
            return try string(quote: unit)
        }
        return try symbol()
    }

    private mutating func identifier() -> Token {
        let start = position
        while position < units.count, ASCII.isIdentifierContinue(units[position]) {
            position += 1
        }
        return Token(kind: .identifier(text(start, position)), range: range(start, position))
    }

    /// `digit+ ( "." digit+ )? ( ( "e" | "E" ) ( "+" | "-" )? digit+ )?` (ADR 0022 §1).
    private mutating func number() throws(TemplateError) -> Token {
        let start = position
        skipDigits()
        if unit(at: position) == ASCII.dot, ASCII.isDigit(unit(at: position + 1)) {
            position += 1
            skipDigits()
        }
        if unit(at: position) | 0x20 == ASCII.lowercaseE {
            var look = position + 1
            if unit(at: look) == ASCII.plus || unit(at: look) == ASCII.minus {
                look += 1
            }
            if ASCII.isDigit(unit(at: look)) {
                position = look
                skipDigits()
            }
        }
        guard let value = Double(text(start, position)) else { throw unexpectedCharacter(at: start) }
        return Token(kind: .number(value), range: range(start, position))
    }

    /// A `'…'` or `"…"` literal with the escapes `\\ \' \" \n \r \t` (ADR 0022 §1).
    private mutating func string(quote: UInt16) throws(TemplateError) -> Token {
        let start = position
        position += 1
        var content: [UInt16] = []
        while position < units.count {
            let unit = units[position]
            if unit == quote {
                position += 1
                return Token(kind: .string(String(decoding: content, as: UTF16.self)), range: range(start, position))
            }
            if unit == ASCII.backslash, position + 1 < units.count {
                try content.append(escape())
            } else {
                content.append(unit)
                position += 1
            }
        }
        throw TemplateError(
            code: .unterminatedString,
            message: "string literal is not closed",
            range: range(start, units.count)
        )
    }

    private mutating func escape() throws(TemplateError) -> UInt16 {
        let start = position
        guard let unit = ASCII.escapes[units[position + 1]] else {
            let end = position + 1 + scalarLength(at: position + 1)
            throw TemplateError(
                code: .unexpectedCharacter,
                message: "invalid escape '\(text(start, end))' in string literal",
                range: range(start, end)
            )
        }
        position += 2
        return unit
    }

    /// The longest symbol at the cursor (two characters before one), or `unexpectedCharacter`.
    private mutating func symbol() throws(TemplateError) -> Token {
        let start = position
        let length = start + 1 < units.count && Symbol(rawValue: text(start, start + 2)) != nil ? 2 : 1
        guard let symbol = Symbol(rawValue: text(start, start + length)) else {
            throw unexpectedCharacter(at: start)
        }
        position += length
        return Token(kind: .symbol(symbol), range: range(start, position))
    }

    private func unexpectedCharacter(at start: Int) -> TemplateError {
        let end = start + scalarLength(at: start)
        return TemplateError(
            code: .unexpectedCharacter,
            message: "unexpected character '\(text(start, end))'",
            range: range(start, end)
        )
    }

    // MARK: - Helpers

    private mutating func skipWhitespace() {
        while position < units.count, ASCII.isWhitespace(units[position]) {
            position += 1
        }
    }

    private mutating func skipDigits() {
        while ASCII.isDigit(unit(at: position)) {
            position += 1
        }
    }

    /// The code unit at `index`, or 0 past the end (0 matches no grammar character).
    private func unit(at index: Int) -> UInt16 {
        index < units.count ? units[index] : 0
    }

    private func scalarLength(at index: Int) -> Int {
        UTF16.isLeadSurrogate(units[index]) && index + 1 < units.count ? 2 : 1
    }

    private func text(_ start: Int, _ end: Int) -> String {
        String(decoding: units[start ..< end], as: UTF16.self)
    }

    private func range(_ start: Int, _ end: Int) -> SourceRange {
        override ?? SourceRange(start: start, end: end)
    }
}

/// The ASCII code units the grammar is written in (ADR 0022 §1).
enum ASCII {
    static let tab: UInt16 = 0x09
    static let lineFeed: UInt16 = 0x0A
    static let carriageReturn: UInt16 = 0x0D
    static let space: UInt16 = 0x20
    static let doubleQuote: UInt16 = 0x22
    static let singleQuote: UInt16 = 0x27
    static let plus: UInt16 = 0x2B
    static let minus: UInt16 = 0x2D
    static let dot: UInt16 = 0x2E
    static let backslash: UInt16 = 0x5C
    static let underscore: UInt16 = 0x5F
    static let lowercaseE: UInt16 = 0x65
    static let leftBrace: UInt16 = 0x7B
    static let rightBrace: UInt16 = 0x7D

    /// Escape character → the code unit it stands for (ADR 0022 §1).
    static let escapes: [UInt16: UInt16] = [
        backslash: backslash,
        singleQuote: singleQuote,
        doubleQuote: doubleQuote,
        0x6E: lineFeed, // n
        0x72: carriageReturn, // r
        0x74: tab, // t
    ]

    static func isDigit(_ unit: UInt16) -> Bool {
        (0x30 ... 0x39).contains(unit)
    }

    static func isLetter(_ unit: UInt16) -> Bool {
        (0x41 ... 0x5A).contains(unit) || (0x61 ... 0x7A).contains(unit)
    }

    static func isIdentifierStart(_ unit: UInt16) -> Bool {
        isLetter(unit) || unit == underscore
    }

    static func isIdentifierContinue(_ unit: UInt16) -> Bool {
        isIdentifierStart(unit) || isDigit(unit)
    }

    /// Whether `text` matches `[A-Za-z_][A-Za-z0-9_]*` (ADR 0022 §1).
    static func isIdentifier(_ text: String) -> Bool {
        guard let first = text.utf16.first, isIdentifierStart(first) else { return false }
        return text.utf16.allSatisfy(isIdentifierContinue)
    }

    static func isWhitespace(_ unit: UInt16) -> Bool {
        unit == space || unit == tab || unit == lineFeed || unit == carriageReturn
    }
}
