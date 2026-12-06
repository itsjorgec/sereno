// CommandHeaderTests — the ADR 0042 §4 header grammar, file-level checks and every invalid case with its line.

import FlowEngine
import Foundation
import Testing

enum CommandFixture {
    /// The ADR 0042 §12 speed-test wrapper, verbatim.
    static let speedtest = """
    #!/bin/zsh
    # sereno: name = Ookla speed test
    # sereno: description = Measures download, upload and ping with Ookla's CLI
    # sereno: output = json
    # sereno: timeout = 120
    # sereno: param server_id = integer, optional, min 1, flag --server-id=
    # sereno: help server_id = An Ookla server number. Leave empty for the nearest server.
    exec /opt/homebrew/bin/speedtest --format=json --accept-license --accept-gdpr "$@"

    """

    /// The D-163 Settings example.
    static let hello = """
    #!/bin/zsh
    # sereno: name = Hello
    # sereno: description = Prints the time as JSON
    # sereno: output = json
    exec /bin/date -u '+{"utc":"%Y-%m-%dT%H:%M:%SZ"}'

    """

    static func data(_ text: String) -> Data {
        Data(text.utf8)
    }

    /// A file whose line 1 is a zsh shebang, then `lines`, then an `exec`.
    static func file(_ lines: [String]) -> Data {
        data((["#!/bin/zsh"] + lines + ["exec /bin/echo hi"]).joined(separator: "\n") + "\n")
    }

    static func parse(_ lines: [String]) -> CommandHeader.Result {
        CommandHeader.parse(file(lines))
    }
}

@Suite("CommandHeader")
struct CommandHeaderTests {
    @Test("The ADR 0042 §12 speed-test wrapper parses to its spec")
    func speedtest() throws {
        let spec = try #require(CommandHeader.parse(CommandFixture.data(CommandFixture.speedtest)).spec)
        #expect(spec.name == "Ookla speed test")
        #expect(spec.description == "Measures download, upload and ping with Ookla's CLI")
        #expect(spec.output == .json)
        #expect(spec.timeoutSeconds == 120)
        #expect(spec.interpreter == "/bin/zsh")
        #expect(spec.interpreterArgument == nil)
        #expect(spec.params == [CommandParam(
            id: "server_id", type: .integer, isRequired: false, min: 1,
            flag: CommandFlag(name: "--server-id", joined: true),
            help: "An Ookla server number. Leave empty for the nearest server."
        )])
    }

    @Test("The Settings example and defaults: output text, timeout 120, no params")
    func helloAndDefaults() throws {
        let hello = try #require(CommandHeader.parse(CommandFixture.data(CommandFixture.hello)).spec)
        #expect(hello.name == "Hello")
        #expect(hello.output == .json)
        let bare = try #require(CommandFixture.parse(["# sereno: name = Bare"]).spec)
        #expect(bare.output == .text)
        #expect(bare.timeoutSeconds == CommandSpec.defaultTimeoutSeconds)
        #expect(bare.params.isEmpty)
        #expect(bare.description == nil)
    }

    @Test("A Python file with -I keeps its one interpreter argument; # sereno: lines are its comments")
    func pythonShebang() throws {
        let text = "#!/opt/homebrew/bin/python3 -I\n# sereno: name = Py\n# sereno: output = text\nprint('hi')\n"
        let spec = try #require(CommandHeader.parse(Data(text.utf8)).spec)
        #expect(spec.interpreter == "/opt/homebrew/bin/python3")
        #expect(spec.interpreterArgument == "-I")
        #expect(spec.output == .text)
    }

    @Test("Every type, option and argv mapping the grammar allows")
    func fullGrammar() throws {
        let spec = try #require(CommandFixture.parse([
            "# sereno: name = Everything",
            "# sereno: timeout = 3600",
            "# sereno: output = none",
            "#   a plain comment line is ignored",
            "",
            "# sereno: param host = string, min 1, max 64, pattern ^[a-z0-9.,-]+$",
            "# sereno: param count = integer, default 3, max 10",
            "# sereno: param ratio = number, optional, min 0.5, max 2.5, flag --ratio",
            "# sereno: param verbose = boolean, optional, flag -v",
            "# sereno: param mode = enum(fast|full|a.b:c_d), default fast, flag --mode=",
            "# sereno:   help   mode   =   How thorough.",
        ]).spec)
        #expect(spec.timeoutSeconds == 3600)
        #expect(spec.output == .none)
        #expect(spec.params.map(\.id) == ["host", "count", "ratio", "verbose", "mode"])
        let host = try #require(spec.param("host"))
        #expect(host.type == .string && host.isRequired && host.min == 1 && host.max == 64)
        #expect(host.pattern == "^[a-z0-9.,-]+$", "pattern takes the rest of the line, commas included")
        let count = try #require(spec.param("count"))
        #expect(!count.isRequired && count.defaultValue == 3 && count.isPositional)
        #expect(spec.param("ratio")?.flag == CommandFlag(name: "--ratio", joined: false))
        #expect(spec.param("verbose")?.flag?.headerText == "-v")
        let mode = try #require(spec.param("mode"))
        #expect(mode.type == .enumeration(["fast", "full", "a.b:c_d"]))
        #expect(mode.type.headerText == "enum(fast|full|a.b:c_d)")
        #expect(mode.type.members == ["fast", "full", "a.b:c_d"])
        #expect(CommandParamType.string.members == nil)
        #expect(mode.defaultValue == "fast")
        #expect(mode.flag?.headerText == "--mode=")
        #expect(mode.help == "How thorough.")
        #expect([CommandParamType.string, .integer, .number, .boolean]
            .map(\.headerText) == ["string", "integer", "number", "boolean"])
    }

    @Test("Defaults for booleans and numbers are typed; a header help with no text is dropped")
    func typedDefaults() throws {
        let spec = try #require(CommandFixture.parse([
            "# sereno: name = D",
            "# sereno: param on = boolean, default true, flag --on",
            "# sereno: param off = boolean, default false",
            "# sereno: param size = number, default 1.5",
            "# sereno: help size =",
        ]).spec)
        #expect(spec.param("on")?.defaultValue == true)
        #expect(spec.param("off")?.defaultValue == false)
        #expect(spec.param("size")?.defaultValue == 1.5)
        #expect(spec.param("size")?.help == nil)
    }

    @Test("Effective timeout: the step may lower the header's, never raise it")
    func effectiveTimeout() throws {
        let spec = try #require(CommandHeader.parse(CommandFixture.data(CommandFixture.speedtest)).spec)
        #expect(spec.effectiveTimeout(stepTimeoutSeconds: nil) == 120)
        #expect(spec.effectiveTimeout(stepTimeoutSeconds: 30) == 30)
        #expect(spec.effectiveTimeout(stepTimeoutSeconds: 600) == 120)
        #expect(spec.effectiveTimeout(stepTimeoutSeconds: 0) == 120)
    }

    // MARK: - File-level failures

    @Test("Too large, not text, Mach-O, NUL and CRLF")
    func fileLevel() {
        let big = Data(repeating: 0x41, count: CommandHeader.maxFileBytes + 1)
        #expect(CommandHeader.parse(big).firstIssue?.text
            == "Larger than 256 KB. Keep the script small and have it run the real program.")
        let notText = "Not text. Put a small script here that runs the program."
        #expect(CommandHeader.parse(Data([0xFF, 0xFE, 0x41])).firstIssue?.text == notText)
        #expect(CommandHeader.parse(Data([0xCF, 0xFA, 0xED, 0xFE, 0x07])).firstIssue?.text == notText)
        #expect(CommandHeader.parse(Data([0xCA, 0xFE, 0xBA, 0xBE])).firstIssue?.text == notText)
        #expect(CommandHeader.parse(Data("#!/bin/sh\n\0".utf8)).firstIssue?.text == notText)
        let crlf = CommandHeader.parse(Data("#!/bin/zsh\r\n# sereno: name = X\r\n".utf8))
        #expect(crlf.firstIssue?.text == "Line 1: Windows line endings. Save it with LF endings.")
        let lateCR = CommandHeader.parse(Data("#!/bin/zsh\n# sereno: name = X\r\n".utf8))
        #expect(lateCR.firstIssue?.line == 2)
        #expect(CommandHeader.parse(Data(repeating: 0x0A, count: CommandHeader.maxFileBytes)).firstIssue?.line == 1)
    }

    @Test(
        "An invisible or direction-changing character anywhere makes the file invalid, naming line and code",
        arguments: [
            "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}", "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}",
            "\u{200B}", "\u{200C}", "\u{200D}", "\u{200E}", "\u{200F}", "\u{2028}", "\u{2029}", "\u{0085}", "\u{FEFF}",
            "\u{01}", "\u{1B}", "\u{1F}", "\u{0B}", "\u{0C}",
        ]
    )
    func invisibleCharacter(character: String) throws {
        let scalar = try #require(character.unicodeScalars.first)
        let code = String(scalar.value, radix: 16, uppercase: true)
        let hex = String(repeating: "0", count: 4 - code.count) + code
        let expected = "invisible or direction-changing character (U+\(hex))."
        let inBody = CommandHeader.parse(CommandFixture.data(
            "#!/bin/zsh\n# sereno: name = X\nexec /bin/echo \"a\(character)b\"\n"
        ))
        #expect(inBody.firstIssue == CommandHeaderIssue(line: 3, expected))
        #expect(inBody.firstIssue?.text == "Line 3: " + expected)
        let inHeader = CommandFixture.parse(["# sereno: name = X\(character)"])
        #expect(inHeader.firstIssue == CommandHeaderIssue(line: 2, expected))
        #expect(CommandHeader.parse(CommandFixture.data(character + "#!/bin/zsh\n")).firstIssue?.line == 1)
    }

    @Test("Tabs and ordinary non-ASCII text stay valid")
    func visibleCharactersStayValid() {
        let result = CommandFixture.parse(["# sereno: name = Café\tbar", "# sereno: description = Très bien – ok"])
        #expect(result.spec?.name == "Café\tbar")
    }

    @Test("Line 1 rules: #! and an absolute path, never /usr/bin/env, at most one argument", arguments: [
        ("echo hi", "Line 1: the first line must be #! and a full path."),
        ("#!", "Line 1: the first line must be #! and a full path."),
        ("#!zsh", "Line 1: the first line must be #! and a full path."),
        ("#!/usr/bin/env zsh", "Line 1: use the interpreter's full path, not /usr/bin/env."),
        ("#!/bin/zsh -e -u", "Line 1: the first line can pass at most one argument to the interpreter."),
        ("", "Line 1: the first line must be #! and a full path."),
    ])
    func shebang(line: String, expected: String) {
        let data = Data((line + "\n# sereno: name = X\n").utf8)
        #expect(CommandHeader.parse(data).firstIssue?.text == expected)
    }

    @Test("Tabs separate a key from its id and an option from its value")
    func tabs() throws {
        let spec = try #require(CommandFixture.parse([
            "# sereno: name = T", "# sereno: param\tp = string, pattern\t[a-z]+", "# sereno: help\tp = h",
        ]).spec)
        #expect(spec.param("p")?.pattern == "[a-z]+")
        #expect(spec.param("p")?.help == "h")
    }

    @Test("A space after #! is allowed")
    func shebangSpace() {
        #expect(CommandHeader.parse(Data("#! /bin/zsh\n# sereno: name = X\n".utf8)).spec?.interpreter == "/bin/zsh")
    }

    @Test("Missing name is a file-level issue")
    func missingName() {
        let result = CommandFixture.parse(["# sereno: output = json"])
        #expect(result.firstIssue == CommandHeaderIssue(line: nil, "Missing “# sereno: name = …”."))
        #expect(result.firstIssue?.text == "Missing “# sereno: name = …”.")
        #expect(result.spec == nil)
    }

    @Test("A # sereno: line after the first command is invalid with its line")
    func afterBlock() {
        let text = "#!/bin/zsh\n# sereno: name = X\necho one\n# sereno: output = json\n"
        let issue = CommandHeader.parse(Data(text.utf8)).firstIssue
        #expect(issue?.text == "Line 4: header lines must come before the first command.")
    }

    @Test("At most 64 header lines of at most 500 characters")
    func headerLimits() {
        let many = ["# sereno: name = X"] + (0 ..< 64).map { "# sereno: help p\($0) = h" }
        let tooMany = CommandFixture.parse(many)
        guard case let .invalid(issues) = tooMany else {
            Issue.record("expected invalid")
            return
        }
        #expect(issues.contains(CommandHeaderIssue(line: 66, "a header has at most 64 “# sereno:” lines.")))
        let long = "# sereno: description = " + String(repeating: "x", count: 480)
        #expect(CommandFixture.parse(["# sereno: name = X", long]).firstIssue?.text
            == "Line 3: header lines can be at most 500 characters.")
    }

    /// One invalid line after a valid `name` on line 2; the issue is on line 3.
    @Test("Every invalid header line reports its line and message", arguments: [
        ("# sereno: timout = 5", "unknown key “timout”."),
        ("# sereno: name", "expected “key = value”."),
        ("# sereno: name = Again", "“name” is repeated."),
        ("# sereno: output = yaml", "output must be json, text or none."),
        ("# sereno: timeout = 0", "timeout must be a whole number of seconds from 1 to 3600."),
        ("# sereno: timeout = 3601", "timeout must be a whole number of seconds from 1 to 3600."),
        ("# sereno: timeout = 1.5", "timeout must be a whole number of seconds from 1 to 3600."),
        ("# sereno: param = string", "“param” needs an id: param <id> = …."),
        ("# sereno: help = text", "“help” needs an id: help <id> = …."),
        (
            "# sereno: param Bad = string",
            "parameter id “Bad” must be lowercase letters, digits and _, starting with a letter, at most 32 characters."
        ),
        ("# sereno: param p = text", "unknown type “text”: use string, integer, number, boolean or enum(a|b)."),
        ("# sereno: param p = enum(a|b", "enum( is missing its “)”."),
        ("# sereno: param p = enum(a)", "enum needs 2 to 32 members."),
        ("# sereno: param p = enum(a|a)", "enum member “a” is repeated."),
        ("# sereno: param p = enum(a|b c)", "enum member “b c” must be 1 to 64 letters, digits, _ . or :."),
        (
            "# sereno: param p = string optional",
            "unknown type “string optional”: use string, integer, number, "
                + "boolean or enum(a|b)."
        ),
        ("# sereno: param p = enum(a|b) x", "expected “,” before “x”."),
        ("# sereno: param p = string, sometimes", "unknown option “sometimes”."),
        ("# sereno: param p = string, required, optional", "give “required” or “optional” once."),
        ("# sereno: param p = integer, min 1, min 2", "option “min” is repeated."),
        ("# sereno: param p = integer, pattern [0-9]+", "“pattern” applies only to a string parameter."),
        ("# sereno: param p = string, pattern ([a-z", "the pattern doesn't compile as a regular expression."),
        ("# sereno: param p = boolean, min 1", "“min” doesn't apply to a boolean parameter."),
        ("# sereno: param p = enum(a|b), max 1", "“max” doesn't apply to an enum parameter."),
        ("# sereno: param p = integer, min 1.5", "“min” must be a whole number for an integer parameter."),
        ("# sereno: param p = string, max -1", "“max” must be a whole number of characters."),
        ("# sereno: param p = number, min x", "“min” must be a number."),
        ("# sereno: param p = number, min 5, max 1", "“min” is larger than “max”."),
        ("# sereno: param p = boolean, flag --on=", "a boolean flag can't end in =."),
        (
            "# sereno: param p = string, flag server",
            "flag “server” must look like --name or -n, optionally ending in =."
        ),
        ("# sereno: param p = string, flag ---x", "flag “---x” must look like --name or -n, optionally ending in =."),
        ("# sereno: param p = string, flag --a, flag --b", "option “flag” is repeated."),
        ("# sereno: param p = integer, default 3, required", "a parameter with a default can't be required."),
        ("# sereno: param p = integer, default 3, default 4", "option “default” is repeated."),
        (
            "# sereno: param p = integer, max 5, default 9",
            "the default doesn't pass the parameter's rules: Must be 5 or less."
        ),
        (
            "# sereno: param p = integer, default -1",
            "the default doesn't pass the parameter's rules: Can't start with “-”."
        ),
        (
            "# sereno: param p = boolean, default yes",
            "the default doesn't pass the parameter's rules: Must be true or false."
        ),
        (
            "# sereno: param p = enum(a|b), default c",
            "the default doesn't pass the parameter's rules: Must be one of a, b."
        ),
        (
            "# sereno: param p = integer, default x",
            "the default doesn't pass the parameter's rules: Must be a whole number."
        ),
        ("# sereno: help nobody = Who?", "help names an undeclared parameter “nobody”."),
        ("# sereno: paramx = string", "unknown key “paramx”."),
        ("# sereno: param p = string, , required", "unknown option “”."),
        ("# sereno: param p = string, patternx", "unknown option “patternx”."),
    ])
    func invalidLine(line: String, expected: String) {
        let issue = CommandFixture.parse(["# sereno: name = X", line]).firstIssue
        #expect(issue == CommandHeaderIssue(line: 3, expected), "\(line)")
    }

    @Test("name, description, help and pattern length limits")
    func textLimits() {
        let long = String(repeating: "x", count: 201)
        #expect(CommandFixture.parse(["# sereno: name = " + String(repeating: "n", count: 61)]).firstIssue?.text
            == "Line 2: name must be 1 to 60 characters.")
        #expect(CommandFixture.parse(["# sereno: name ="]).firstIssue?
            .text == "Line 2: name must be 1 to 60 characters.")
        #expect(CommandFixture.parse(["# sereno: name = X", "# sereno: description = " + long]).firstIssue?.text
            == "Line 3: description can be at most 200 characters.")
        #expect(CommandFixture.parse([
            "# sereno: name = X", "# sereno: param p = string", "# sereno: help p = " + long,
        ]).firstIssue?.text == "Line 4: help can be at most 200 characters.")
        #expect(CommandFixture.parse(["# sereno: name = X", "# sereno: param p = string, pattern ", "#"])
            .firstIssue?.message == "unknown option “pattern”.")
        #expect(CommandFixture.parse(["# sereno: name = X", "# sereno: param p = string, pattern " + long])
            .firstIssue?.message == "the pattern can be at most 200 characters.")
        #expect(CommandFixture.parse(["# sereno: name = X", "# sereno: param p = string, pattern \t"])
            .firstIssue?.message == "unknown option “pattern”.")
    }

    @Test("Repeated keys and params, a repeated help, more than 16 params")
    func repeats() {
        for key in ["description = a", "output = json", "timeout = 5"] {
            let result = CommandFixture.parse(["# sereno: name = X", "# sereno: " + key, "# sereno: " + key])
            #expect(result.firstIssue?.line == 4, "\(key)")
            #expect(result.firstIssue?.message.hasSuffix("is repeated.") == true)
        }
        #expect(CommandFixture.parse(["# sereno: name = X", "# sereno: param p = string", "# sereno: param p = string"])
            .firstIssue?.text == "Line 4: parameter “p” is declared twice.")
        #expect(CommandFixture.parse([
            "# sereno: name = X", "# sereno: param p = string", "# sereno: help p = a", "# sereno: help p = b",
        ]).firstIssue?.text == "Line 5: help for “p” is repeated.")
        let seventeen = ["# sereno: name = X"] + (0 ..< 17).map { "# sereno: param p\($0) = string, optional" }
        #expect(CommandFixture.parse(seventeen).firstIssue?.text == "Line 19: a header declares at most 16 parameters.")
    }

    @Test("A help for a param whose line failed is not also undeclared; a repeat of a failed id is")
    func helpForFailedParam() {
        let result = CommandFixture.parse([
            "# sereno: name = X", "# sereno: param p = text", "# sereno: help p = h", "# sereno: param p = string",
        ])
        guard case let .invalid(issues) = result else {
            Issue.record("expected invalid")
            return
        }
        #expect(issues.map(\.line) == [3, 5])
    }

    @Test("A required positional parameter cannot follow an optional positional one")
    func positionalOrder() {
        let bad = CommandFixture.parse([
            "# sereno: name = X",
            "# sereno: param first = string, optional",
            "# sereno: param flagged = string, flag --x",
            "# sereno: param second = string",
        ])
        #expect(bad.firstIssue?.text == "Line 5: required parameter “second” can't follow optional parameter "
            + "“first”: put it first or give it a flag.")
        let fine = CommandFixture.parse([
            "# sereno: name = X",
            "# sereno: param first = string",
            "# sereno: param second = string, optional",
            "# sereno: param third = string, optional",
        ])
        #expect(fine.spec != nil)
    }

    @Test("Several bad lines are all reported in line order, file-level issues last")
    func severalIssues() {
        let result = CommandFixture.parse(["# sereno: colour = red", "# sereno: output = xml"])
        guard case let .invalid(issues) = result else {
            Issue.record("expected invalid")
            return
        }
        #expect(issues.map(\.text) == [
            "Line 2: unknown key “colour”.", "Line 3: output must be json, text or none.",
            "Missing “# sereno: name = …”.",
        ])
    }
}
