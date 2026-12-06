// CommandArgumentsTests — the ADR 0042 §4 argv table and the §5 value rules.

import FlowEngine
import Foundation
import Testing

@Suite("CommandArguments")
struct CommandArgumentsTests {
    private static func spec(_ params: [CommandParam]) -> CommandSpec {
        CommandSpec(name: "T", params: params, interpreter: "/bin/zsh")
    }

    private static func argv(_ param: CommandParam, _ value: JSONValue) throws -> [String] {
        try CommandArguments.build(spec: spec([param]), values: [param.id: value]).argv
    }

    private static func rule(_ param: CommandParam, _ value: JSONValue) -> CommandParamRule? {
        if case let .failure(rule) = CommandArguments.check(value, for: param) {
            return rule
        }
        return nil
    }

    @Test("The speed test: empty params give an empty argv; 1234 gives --server-id=1234")
    func speedtest() throws {
        let spec = try #require(CommandHeader.parse(CommandFixture.data(CommandFixture.speedtest)).spec)
        #expect(try CommandArguments.build(spec: spec, values: [:]).argv == [])
        #expect(try CommandArguments.build(spec: spec, values: ["server_id": ""]).argv == [])
        #expect(try CommandArguments.build(spec: spec, values: ["server_id": .null]).argv == [])
        let built = try CommandArguments.build(spec: spec, values: ["server_id": 1234])
        #expect(built.argv == ["--server-id=1234"])
        #expect(built.params == ["server_id": 1234])
        #expect(try CommandArguments.build(spec: spec, values: ["server_id": "1234"]).argv == ["--server-id=1234"])
        #expect(throws: CommandArgumentError(parameter: "server_id", rule: .below(1))) {
            try CommandArguments.build(spec: spec, values: ["server_id": 0])
        }
    }

    @Test("The argv table: positional, flag + value, joined flag, boolean flag, boolean positional")
    func argvTable() throws {
        #expect(try Self.argv(CommandParam(id: "v", type: .string), "x") == ["x"])
        let separate = CommandParam(id: "v", type: .integer, flag: CommandFlag(name: "--server-id", joined: false))
        #expect(try Self.argv(separate, 7) == ["--server-id", "7"])
        let joined = CommandParam(id: "v", type: .integer, flag: CommandFlag(name: "--server-id", joined: true))
        #expect(try Self.argv(joined, 7) == ["--server-id=7"])
        let flag = CommandParam(id: "v", type: .boolean, flag: CommandFlag(name: "--verbose", joined: false))
        #expect(try Self.argv(flag, true) == ["--verbose"])
        #expect(try Self.argv(flag, false) == [])
        #expect(try Self.argv(flag, "true") == ["--verbose"])
        let positional = CommandParam(id: "v", type: .boolean)
        #expect(try Self.argv(positional, true) == ["true"])
        #expect(try Self.argv(positional, "false") == ["false"])
    }

    @Test("Declaration order, defaults applied and reported, undeclared keys ignored and listed")
    func orderDefaultsAndIgnored() throws {
        let spec = Self.spec([
            CommandParam(id: "b", type: .string),
            CommandParam(id: "a", type: .integer, isRequired: false, defaultValue: 3, flag: CommandFlag(
                name: "-n", joined: false
            )),
            CommandParam(id: "c", type: .enumeration(["x", "y"]), isRequired: false),
        ])
        let built = try CommandArguments.build(spec: spec, values: ["zz": 1, "b": "host", "yy": true])
        #expect(built.argv == ["host", "-n", "3"])
        #expect(built.params == ["b": "host", "a": 3])
        #expect(built.ignoredKeys == ["yy", "zz"])
    }

    @Test("A required parameter with no value is Required by the script")
    func required() {
        let spec = Self.spec([CommandParam(id: "host", type: .string)])
        #expect(throws: CommandArgumentError(parameter: "host", rule: .required)) {
            try CommandArguments.build(spec: spec, values: [:])
        }
        let error = CommandArgumentError(parameter: "host", rule: .required)
        #expect(error.message == "host: Required by the script.")
        #expect(error.code == .paramInvalid)
    }

    @Test("Every type: scalar, no control characters, at most 1,024 bytes, never a leading dash")
    func everyType() {
        let string = CommandParam(id: "s", type: .string, max: 2000, pattern: ".*")
        #expect(Self.rule(string, ["a"]) == .notScalar)
        #expect(Self.rule(string, ["k": "v"]) == .notScalar)
        #expect(Self.rule(string, .null) == .notScalar)
        #expect(Self.rule(string, "a\nb") == .controlCharacter)
        #expect(Self.rule(string, "a\u{7F}") == .controlCharacter)
        #expect(Self.rule(string, "a\u{0}") == .controlCharacter)
        #expect(Self.rule(string, .string(String(repeating: "é", count: 513))) == .tooLong)
        #expect(Self.rule(string, .string(String(repeating: "a", count: 1024))) == nil)
        #expect(Self.rule(string, "-rf") == .leadingDash)
        #expect(Self.rule(CommandParam(id: "n", type: .integer), -5) == .leadingDash)
        #expect(Self.rule(CommandParam(id: "n", type: .number), "-1.5") == .leadingDash)
        #expect(Self.rule(string, "x$credential:0123:name") == .credential)
        #expect(Self.rule(string, 12) == nil, "a number for a string parameter is passed as its text")
        #expect(Self.rule(string, true) == nil)
    }

    @Test("A leading dash is judged on the bytes, and a leading mark or format character is refused", arguments: [
        ("-\u{301}rf", CommandParamRule.leadingDash),
        ("-\u{200D}x", .leadingDash),
        ("-", .leadingDash),
        ("\u{301}rf", .leadingMark),
        ("\u{200D}x", .leadingMark),
        ("\u{200B}x", .leadingMark),
        ("\u{FEFF}x", .leadingMark),
        ("\u{202E}x", .leadingMark),
        ("\u{903}x", .leadingMark),
        ("\u{20DD}x", .leadingMark),
        ("e\u{301}", nil),
        ("x-y", nil),
    ] as [(String, CommandParamRule?)])
    func leadingBytes(value: String, expected: CommandParamRule?) {
        let any = CommandParam(id: "s", type: .string, max: 2000, pattern: "(?s).*")
        #expect(Self.rule(any, .string(value)) == expected)
    }

    @Test("A credential placeholder is credential_misuse, naming no value")
    func credential() {
        let spec = Self.spec([CommandParam(id: "token", type: .string, pattern: ".*")])
        let placeholder = CredentialPlaceholder.placeholder(for: "api")
        #expect(throws: CommandArgumentError(parameter: "token", rule: .credential)) {
            try CommandArguments.build(spec: spec, values: ["token": placeholder])
        }
        let error = CommandArgumentError(parameter: "token", rule: .credential)
        #expect(error.code == .credentialMisuse)
        #expect(error.message == "A credential can't be passed to a script.")
    }

    @Test("string: pattern anchored implicitly, else the default pattern; length within min/max (default 256)")
    func strings() throws {
        let patterned = CommandParam(id: "h", type: .string, pattern: "[a-z]+")
        #expect(Self.rule(patterned, "abc") == nil)
        #expect(Self.rule(patterned, "abc1") == .patternMismatch)
        #expect(Self.rule(patterned, "1abc") == .patternMismatch)
        let plain = CommandParam(id: "h", type: .string)
        #expect(Self.rule(plain, "speed.test-01:a/b@c+d e_f") == nil)
        #expect(Self.rule(plain, "a;b") == .defaultPatternMismatch)
        #expect(Self.rule(plain, "$(rm)") == .defaultPatternMismatch)
        #expect(Self.rule(plain, .string(String(repeating: "a", count: 257))) == .lengthAbove(256))
        let bounded = CommandParam(id: "h", type: .string, min: 2, max: 3)
        #expect(Self.rule(bounded, "a") == .lengthBelow(2))
        #expect(Self.rule(bounded, "abcd") == .lengthAbove(3))
        #expect(Self.rule(CommandParam(id: "h", type: .string, pattern: "(["), "a") == .patternMismatch)
        #expect(try Self.argv(plain, "two words") == ["two words"], "one value is one argv entry, spaces and all")
    }

    @Test("integer: whole JSON numbers or digit strings, in range, decimal text")
    func integers() throws {
        let param = CommandParam(id: "n", type: .integer, min: 1, max: 100)
        #expect(try Self.argv(param, 42) == ["42"])
        #expect(try Self.argv(param, 42.0) == ["42"])
        #expect(try Self.argv(param, "007") == ["7"])
        #expect(Self.rule(param, 4.5) == .notWholeNumber)
        #expect(Self.rule(param, "4.5") == .notWholeNumber)
        #expect(Self.rule(param, "1e2") == .notWholeNumber)
        #expect(Self.rule(param, "") == .notWholeNumber)
        #expect(Self.rule(param, true) == .notWholeNumber)
        #expect(Self.rule(param, 0) == .below(1))
        #expect(Self.rule(param, 101) == .above(100))
        #expect(Self.rule(CommandParam(id: "n", type: .integer), 1e17) == .notWholeNumber)
        #expect(Self.rule(CommandParam(id: "n", type: .integer), .string(String(repeating: "9", count: 400)))
            == .notWholeNumber)
    }

    @Test("number: finite, in range, shortest decimal without exponent")
    func numbers() throws {
        let param = CommandParam(id: "x", type: .number, min: 0, max: 1e20)
        #expect(try Self.argv(param, 0.25) == ["0.25"])
        #expect(try Self.argv(param, "12.50") == ["12.5"])
        #expect(try Self.argv(param, 3) == ["3"])
        #expect(try Self.argv(param, 0.00001) == ["0.00001"])
        #expect(try Self.argv(param, 1e16) == ["10000000000000000"])
        #expect(try Self.argv(param, 1.5e16) == ["15000000000000000"])
        #expect(try Self.argv(param, 123_456_789.125) == ["123456789.125"])
        #expect(Self.rule(param, "1e5") == .notNumber)
        #expect(Self.rule(param, "abc") == .notNumber)
        #expect(Self.rule(param, "1.") == .notNumber)
        #expect(Self.rule(param, "1.2.3") == .notNumber)
        #expect(Self.rule(param, .string(String(repeating: "9", count: 400))) == .notNumber)
        #expect(Self.rule(param, false) == .notNumber)
        #expect(Self.rule(param, .number(.infinity)) == .notFinite)
        #expect(Self.rule(param, 1e21) == .above(1e20))
        #expect(Self.rule(CommandParam(id: "x", type: .number, min: 0.5), 0.25) == .below(0.5))
    }

    @Test("decimalText covers small, large and negative values without an exponent")
    func decimalText() {
        #expect(CommandArguments.decimalText(0) == "0")
        #expect(CommandArguments.decimalText(-2) == "-2")
        #expect(CommandArguments.decimalText(1.25e-7) == "0.000000125")
        #expect(CommandArguments.decimalText(-1.25e-7) == "-0.000000125")
        #expect(CommandArguments.decimalText(1.2345e17) == "123450000000000000")
        #expect(CommandArguments.decimalText(1e15) == "1000000000000000")
        #expect(CommandArguments.decimalText(1.5) == "1.5")
        #expect(CommandArguments.decimalText(1.5e15) == "1500000000000000")
        #expect(CommandArguments.decimalText(2.5e-5) == "0.000025")
        #expect(CommandArguments.decimalText(1.0000000000000002e16) == "10000000000000002")
        #expect(CommandArguments.decimalText(1.5e300).count == 301)
        #expect(CommandArguments.decimalText(-1e20) == "-100000000000000000000")
    }

    @Test("boolean and enum")
    func booleansAndEnums() {
        let flag = CommandParam(id: "b", type: .boolean)
        #expect(Self.rule(flag, "yes") == .notBoolean)
        #expect(Self.rule(flag, 1) == .notBoolean)
        let choice = CommandParam(id: "m", type: .enumeration(["fast", "full", "2"]))
        #expect(Self.rule(choice, "fast") == nil)
        #expect(Self.rule(choice, "Fast") == .notMember(["fast", "full", "2"]))
        #expect(Self.rule(choice, 2) == nil, "a number matches a member written the same way")
    }

    @Test("Rule messages are the D-166 sentences and never contain the value")
    func messages() {
        let expected: [(CommandParamRule, String)] = [
            (.required, "Required by the script."),
            (.notScalar, "Must be text, a number or true/false."),
            (.controlCharacter, "Can't contain control characters or line breaks."),
            (.tooLong, "Must be at most 1024 bytes."),
            (.leadingDash, "Can't start with “-”."),
            (.leadingMark, "Can't start with an accent or an invisible character."),
            (.credential, "A credential can't be passed to a script."),
            (.patternMismatch, "Doesn't match the script's pattern."),
            (.defaultPatternMismatch, "Use letters, digits, spaces and . _ : / @ + - only."),
            (.lengthBelow(2), "Must be at least 2 characters."),
            (.lengthAbove(256), "Must be at most 256 characters."),
            (.notWholeNumber, "Must be a whole number."),
            (.notNumber, "Must be a number."),
            (.notFinite, "Must be a number."),
            (.below(1), "Must be 1 or more."),
            (.above(2.5), "Must be 2.5 or less."),
            (.notBoolean, "Must be true or false."),
            (.notMember(["fast", "full"]), "Must be one of fast, full."),
        ]
        for (rule, message) in expected {
            #expect(rule.message == message)
        }
        #expect(CommandArgumentError(parameter: "server_id", rule: .below(1))
            .message == "server_id: Must be 1 or more.")
    }

    @Test("fullyMatches anchors the whole value")
    func fullyMatches() {
        #expect(CommandArguments.fullyMatches("abc", pattern: "a.c"))
        #expect(!CommandArguments.fullyMatches("abcd", pattern: "a.c"))
        #expect(!CommandArguments.fullyMatches("abc", pattern: "("))
        #expect(CommandArguments.fullyMatches("a|b", pattern: "a\\|b"))
        #expect(CommandArguments.fullyMatches("ab", pattern: "a|ab|c"))
    }
}
