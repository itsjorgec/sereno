// JSONTextParser — strict JSON parser that reports line/column for errors (Raw JSON mode).

import FlowEngine
import Foundation

public struct JSONParseError: Error, Equatable, Sendable {
    public let message: String
    public let line: Int
    public let column: Int

    public var description: String {
        "Line \(line), column \(column): \(message)"
    }
}

public enum JSONTextParser {
    public static let maxDepth = 64

    public static func parse(_ text: String) -> Result<JSONValue, JSONParseError> {
        var parser = Parser(scalars: Array(text.unicodeScalars))
        do {
            parser.skipWhitespace()
            let value = try parser.parseValue(depth: 0)
            parser.skipWhitespace()
            if !parser.atEnd {
                throw parser.error("Unexpected character after the JSON value")
            }
            return .success(value)
        } catch let error as JSONParseError {
            return .failure(error)
        } catch {
            return .failure(JSONParseError(message: "\(error)", line: 1, column: 1))
        }
    }

    private struct Parser {
        static let simpleEscapes: [Unicode.Scalar: Unicode.Scalar] = [
            "\"": "\"", "\\": "\\", "/": "/", "b": "\u{08}", "f": "\u{0C}", "n": "\n", "r": "\r", "t": "\t",
        ]

        let scalars: [Unicode.Scalar]
        var position = 0

        init(scalars: [Unicode.Scalar]) {
            self.scalars = scalars
        }

        var atEnd: Bool {
            position >= scalars.count
        }

        func error(_ message: String, at offset: Int? = nil) -> JSONParseError {
            let target = min(offset ?? position, scalars.count)
            var line = 1
            var column = 1
            for scalar in scalars[0 ..< target] {
                if scalar == "\n" {
                    line += 1
                    column = 1
                } else {
                    column += 1
                }
            }
            return JSONParseError(message: message, line: line, column: column)
        }

        mutating func skipWhitespace() {
            while !atEnd, [" ", "\n", "\t", "\r"].contains(scalars[position]) {
                position += 1
            }
        }

        mutating func parseValue(depth: Int) throws -> JSONValue {
            guard !atEnd else { throw error("Unexpected end of input") }
            guard depth <= JSONTextParser.maxDepth else { throw error("Nesting is too deep") }
            switch scalars[position] {
            case "{": return try parseObject(depth: depth)
            case "[": return try parseArray(depth: depth)
            case "\"": return try .string(parseString())
            case "t": return try literal("true", .bool(true))
            case "f": return try literal("false", .bool(false))
            case "n": return try literal("null", .null)
            case "-", "0" ... "9": return try parseNumber()
            default: throw error("Unexpected character '\(scalars[position])'")
            }
        }

        mutating func literal(_ word: String, _ value: JSONValue) throws -> JSONValue {
            let expected = Array(word.unicodeScalars)
            guard position + expected.count <= scalars.count,
                  Array(scalars[position ..< position + expected.count]) == expected
            else { throw error("Invalid literal, expected '\(word)'") }
            position += expected.count
            return value
        }

        mutating func parseNumber() throws -> JSONValue {
            let start = position
            func digits() -> Int {
                var count = 0
                while !atEnd, scalars[position] >= "0", scalars[position] <= "9" {
                    position += 1
                    count += 1
                }
                return count
            }
            if scalars[position] == "-" {
                position += 1
            }
            if !atEnd, scalars[position] == "0" {
                position += 1
            } else if digits() == 0 {
                throw error("Invalid number", at: start)
            }
            if !atEnd, scalars[position] == "." {
                position += 1
                if digits() == 0 {
                    throw error("Expected digits after the decimal point")
                }
            }
            if !atEnd, scalars[position] == "e" || scalars[position] == "E" {
                position += 1
                if !atEnd, scalars[position] == "+" || scalars[position] == "-" {
                    position += 1
                }
                if digits() == 0 {
                    throw error("Expected digits in the exponent")
                }
            }
            var text = ""
            text.unicodeScalars.append(contentsOf: scalars[start ..< position])
            guard let number = Double(text), number.isFinite else { throw error("Invalid number", at: start) }
            return .number(number)
        }

        mutating func parseString() throws -> String {
            position += 1
            var out = String.UnicodeScalarView()
            while true {
                guard !atEnd else { throw error("Unterminated string") }
                let scalar = scalars[position]
                switch scalar {
                case "\"":
                    position += 1
                    return String(out)
                case "\\":
                    position += 1
                    try out.append(parseEscape())
                default:
                    if scalar.value < 0x20 {
                        throw error("Control character in string")
                    }
                    out.append(scalar)
                    position += 1
                }
            }
        }

        mutating func parseEscape() throws -> Unicode.Scalar {
            guard !atEnd else { throw error("Unterminated escape") }
            let escape = scalars[position]
            position += 1
            if let simple = Self.simpleEscapes[escape] {
                return simple
            }
            guard escape == "u" else { throw error("Invalid escape '\\\(escape)'", at: position - 1) }
            return try parseUnicodeEscape()
        }

        mutating func hex4() throws -> UInt32 {
            guard position + 4 <= scalars.count else { throw error("Incomplete \\u escape") }
            var text = ""
            text.unicodeScalars.append(contentsOf: scalars[position ..< position + 4])
            guard let value = UInt32(text, radix: 16) else { throw error("Invalid \\u escape") }
            position += 4
            return value
        }

        mutating func parseUnicodeEscape() throws -> Unicode.Scalar {
            let first = try hex4()
            if (0xD800 ... 0xDBFF).contains(first) {
                guard position + 1 < scalars.count, scalars[position] == "\\", scalars[position + 1] == "u" else {
                    throw error("Unpaired surrogate")
                }
                position += 2
                let second = try hex4()
                guard (0xDC00 ... 0xDFFF).contains(second),
                      let scalar = Unicode.Scalar(0x10000 + ((first - 0xD800) << 10) + (second - 0xDC00))
                else { throw error("Invalid surrogate pair") }
                return scalar
            }
            guard let scalar = Unicode.Scalar(first) else { throw error("Invalid \\u escape") }
            return scalar
        }

        mutating func parseArray(depth: Int) throws -> JSONValue {
            position += 1
            var elements: [JSONValue] = []
            skipWhitespace()
            if !atEnd, scalars[position] == "]" {
                position += 1
                return .array(elements)
            }
            while true {
                skipWhitespace()
                try elements.append(parseValue(depth: depth + 1))
                skipWhitespace()
                guard !atEnd else { throw error("Unterminated array") }
                if scalars[position] == "," {
                    position += 1
                } else if scalars[position] == "]" {
                    position += 1
                    return .array(elements)
                } else {
                    throw error("Expected ',' or ']'")
                }
            }
        }

        mutating func parseObject(depth: Int) throws -> JSONValue {
            position += 1
            var members: [String: JSONValue] = [:]
            skipWhitespace()
            if !atEnd, scalars[position] == "}" {
                position += 1
                return .object(members)
            }
            while true {
                skipWhitespace()
                guard !atEnd, scalars[position] == "\"" else { throw error("Expected a string key") }
                let key = try parseString()
                skipWhitespace()
                guard !atEnd, scalars[position] == ":" else { throw error("Expected ':' after the key") }
                position += 1
                skipWhitespace()
                members[key] = try parseValue(depth: depth + 1)
                skipWhitespace()
                guard !atEnd else { throw error("Unterminated object") }
                if scalars[position] == "," {
                    position += 1
                } else if scalars[position] == "}" {
                    position += 1
                    return .object(members)
                } else {
                    throw error("Expected ',' or '}'")
                }
            }
        }
    }
}
