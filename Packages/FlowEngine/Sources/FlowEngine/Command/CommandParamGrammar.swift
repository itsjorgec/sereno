// CommandParamGrammar — one `# sereno: param <id> = <type>, <option>…` value (ADR 0042 §4).

import Foundation

/// Parses the value of a `param` header line: `type *("," option)`, where `pattern` must be the last option and
/// takes the rest of the line (ADR 0042 §4).
enum CommandParamGrammar {
    struct Failure: Error, Equatable {
        var message: String
    }

    static func isValidID(_ id: String) -> Bool {
        guard let first = id.unicodeScalars.first, ("a" ... "z").contains(first), id.unicodeScalars.count <= 32 else {
            return false
        }
        return id.unicodeScalars.allSatisfy { ("a" ... "z").contains($0) || ("0" ... "9").contains($0) || $0 == "_" }
    }

    static func isValidMember(_ member: Substring) -> Bool {
        (1 ... 64).contains(member.unicodeScalars.count) && member.unicodeScalars.allSatisfy {
            ("A" ... "Z").contains($0) || ("a" ... "z").contains($0) || ("0" ... "9").contains($0)
                || $0 == "_" || $0 == "." || $0 == ":"
        }
    }

    static func isValidFlag(_ flag: String) -> Bool {
        var body = Substring(flag)
        if body.hasSuffix("=") {
            body = body.dropLast()
        }
        if body.hasPrefix("--") {
            body = body.dropFirst(2)
        } else if body.hasPrefix("-") {
            body = body.dropFirst()
        } else {
            return false
        }
        guard let first = body.unicodeScalars.first, isAlphanumeric(first) else { return false }
        return body.unicodeScalars.allSatisfy { isAlphanumeric($0) || $0 == "-" }
    }

    private static func isAlphanumeric(_ scalar: Unicode.Scalar) -> Bool {
        ("A" ... "Z").contains(scalar) || ("a" ... "z").contains(scalar) || ("0" ... "9").contains(scalar)
    }

    static func parse(id: String, _ value: String) -> Result<CommandParam, Failure> {
        var rest = Substring(value)
        let type: CommandParamType
        switch parseType(&rest) {
        case let .success(parsed): type = parsed
        case let .failure(failure): return .failure(failure)
        }
        var param = CommandParam(id: id, type: type)
        var options = Options()
        while true {
            rest = rest.drop { $0 == " " || $0 == "\t" }
            guard !rest.isEmpty else { break }
            guard rest.first == "," else { return .failure(Failure(message: "expected “,” before “\(rest)”.")) }
            rest = rest.dropFirst().drop { $0 == " " || $0 == "\t" }
            if rest.hasPrefix("pattern"), let next = rest.dropFirst(7).first, next == " " || next == "\t" {
                // `pattern` takes the rest of the line, so it is always the last option and never repeats.
                param.pattern = rest.dropFirst(7).trimmingCharacters(in: .whitespaces)
                break
            }
            let end = rest.firstIndex(of: ",") ?? rest.endIndex
            let option = rest[..<end].trimmingCharacters(in: .whitespaces)
            rest = rest[end...]
            if let failure = options.apply(option, to: &param) {
                return .failure(failure)
            }
        }
        if let failure = options.finish(&param) {
            return .failure(failure)
        }
        return .success(param)
    }

    private static func parseType(_ rest: inout Substring) -> Result<CommandParamType, Failure> {
        rest = rest.drop { $0 == " " || $0 == "\t" }
        if rest.hasPrefix("enum(") {
            return parseEnumeration(&rest)
        }
        let end = rest.firstIndex(of: ",") ?? rest.endIndex
        let name = rest[..<end].trimmingCharacters(in: .whitespaces)
        rest = rest[end...]
        switch name {
        case "string": return .success(.string)
        case "integer": return .success(.integer)
        case "number": return .success(.number)
        case "boolean": return .success(.boolean)
        default:
            return .failure(Failure(
                message: "unknown type “\(name)”: use string, integer, number, boolean or enum(a|b)."
            ))
        }
    }

    private static func parseEnumeration(_ rest: inout Substring) -> Result<CommandParamType, Failure> {
        guard let close = rest.firstIndex(of: ")") else {
            return .failure(Failure(message: "enum( is missing its “)”."))
        }
        let inner = rest[rest.index(rest.startIndex, offsetBy: 5) ..< close]
        rest = rest[rest.index(after: close)...]
        let members = inner.split(separator: "|", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard (2 ... 32).contains(members.count) else {
            return .failure(Failure(message: "enum needs 2 to 32 members."))
        }
        var seen: Set<String> = []
        for member in members {
            guard isValidMember(Substring(member)) else {
                return .failure(
                    Failure(message: "enum member “\(member)” must be 1 to 64 letters, digits, _ . or :.")
                )
            }
            guard seen.insert(member).inserted else {
                return .failure(Failure(message: "enum member “\(member)” is repeated."))
            }
        }
        return .success(.enumeration(members))
    }
}

/// The options of one `param` line, applied in order and checked together at the end.
private struct Options {
    var keys: Set<String> = []
    var requiredness: Bool?
    var defaultText: String?

    mutating func seen(_ key: String) -> CommandParamGrammar.Failure? {
        keys.insert(key).inserted ? nil : CommandParamGrammar.Failure(message: "option “\(key)” is repeated.")
    }

    mutating func apply(_ option: String, to param: inout CommandParam) -> CommandParamGrammar.Failure? {
        let parts = option.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
        let key = parts.first.map(String.init) ?? ""
        let argument = parts.count > 1 ? parts[1].trimmingCharacters(in: .whitespaces) : nil
        switch (key, argument) {
        case ("required", nil), ("optional", nil):
            if requiredness != nil {
                return CommandParamGrammar.Failure(message: "give “required” or “optional” once.")
            }
            requiredness = key == "required"
            return nil
        case let ("default", text?):
            defaultText = text
            return seen("default")
        case let ("min", text?), let ("max", text?):
            if let failure = seen(key) {
                return failure
            }
            return bound(key, text, &param)
        case let ("flag", text?):
            if let failure = seen("flag") {
                return failure
            }
            guard CommandParamGrammar.isValidFlag(text) else {
                return CommandParamGrammar.Failure(
                    message: "flag “\(text)” must look like --name or -n, optionally ending in =."
                )
            }
            let joined = text.hasSuffix("=")
            if joined, param.type == .boolean {
                return CommandParamGrammar.Failure(message: "a boolean flag can't end in =.")
            }
            param.flag = CommandFlag(name: joined ? String(text.dropLast()) : text, joined: joined)
            return nil
        default:
            return CommandParamGrammar.Failure(message: "unknown option “\(option)”.")
        }
    }

    private func bound(_ key: String, _ text: String, _ param: inout CommandParam) -> CommandParamGrammar.Failure? {
        let unsigned = text.hasPrefix("-") ? String(text.dropFirst()) : text
        guard CommandArguments.isDecimalLiteral(unsigned), let number = Double(text) else {
            return CommandParamGrammar.Failure(message: "“\(key)” must be a number.")
        }
        switch param.type {
        case .boolean, .enumeration:
            let kind = param.type == .boolean ? "a boolean" : "an enum"
            return CommandParamGrammar.Failure(message: "“\(key)” doesn't apply to \(kind) parameter.")
        case .integer where number != number.rounded():
            return CommandParamGrammar.Failure(message: "“\(key)” must be a whole number for an integer parameter.")
        case .string where number != number.rounded() || number < 0:
            return CommandParamGrammar.Failure(message: "“\(key)” must be a whole number of characters.")
        default:
            break
        }
        if key == "min" {
            param.min = number
        } else {
            param.max = number
        }
        return nil
    }

    func finish(_ param: inout CommandParam) -> CommandParamGrammar.Failure? {
        if let min = param.min, let max = param.max, min > max {
            return CommandParamGrammar.Failure(message: "“min” is larger than “max”.")
        }
        if let pattern = param.pattern {
            if let failure = patternFailure(pattern, type: param.type) {
                return failure
            }
        }
        param.isRequired = requiredness ?? (defaultText == nil)
        guard let defaultText else { return nil }
        if requiredness == true {
            return CommandParamGrammar.Failure(message: "a parameter with a default can't be required.")
        }
        let literal = Self.literal(defaultText, type: param.type)
        switch CommandArguments.check(literal, for: param) {
        case let .success(checked):
            param.defaultValue = checked.value
            return nil
        case let .failure(rule):
            return CommandParamGrammar
                .Failure(message: "the default doesn't pass the parameter's rules: " + rule.message)
        }
    }

    private func patternFailure(_ pattern: String, type: CommandParamType) -> CommandParamGrammar.Failure? {
        guard type == .string else {
            return CommandParamGrammar.Failure(message: "“pattern” applies only to a string parameter.")
        }
        guard pattern.count <= CommandHeader.maxPatternLength else {
            return CommandParamGrammar.Failure(
                message: "the pattern can be at most \(CommandHeader.maxPatternLength) characters."
            )
        }
        guard (try? NSRegularExpression(pattern: pattern)) != nil else {
            return CommandParamGrammar.Failure(message: "the pattern doesn't compile as a regular expression.")
        }
        return nil
    }

    /// The `default` literal as a typed value for ``CommandArguments/check(_:for:)``.
    private static func literal(_ text: String, type: CommandParamType) -> JSONValue {
        switch type {
        case .integer, .number:
            let unsigned = text.hasPrefix("-") ? String(text.dropFirst()) : text
            if CommandArguments.isDecimalLiteral(unsigned), let number = Double(text) {
                return .number(number)
            }
            return .string(text)
        case .boolean:
            return text == "true" ? .bool(true) : text == "false" ? .bool(false) : .string(text)
        case .string, .enumeration:
            return .string(text)
        }
    }
}
