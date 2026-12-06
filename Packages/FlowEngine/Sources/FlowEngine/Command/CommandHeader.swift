// CommandHeader — reads a command file's bytes as text and parses its `# sereno:` header (ADR 0042 §4).

import Foundation

/// The ADR 0042 §4 parser. Sereno never executes a file to learn about it: it reads at most 256 KiB as UTF-8 text,
/// checks line 1's `#!`, and parses the `# sereno:` lines of the leading comment block. Pure; no logging.
///
/// Checks run in the ADR's order and the first file-level failure stops: size, text, line endings, line 1, then the
/// header lines (every bad line is reported), then the cross-line rules (`name`, `help`, positional order). The
/// owner execute bit is not a header matter; ``CommandStatus/evaluate(file:header:approval:approvalIsValid:)`` checks
/// it
/// after this.
public enum CommandHeader {
    /// The largest command file, in bytes (256 KiB).
    public static let maxFileBytes = 262_144
    /// The most `# sereno:` lines.
    public static let maxHeaderLines = 64
    /// The longest `# sereno:` line, in characters.
    public static let maxHeaderLineLength = 500
    /// The longest `pattern`, in characters.
    public static let maxPatternLength = 200
    /// What every header line starts with, exactly.
    public static let linePrefix = "# sereno:"

    /// The parse result: a valid spec, or the issues in line order.
    public enum Result: Sendable, Hashable {
        case valid(CommandSpec)
        case invalid([CommandHeaderIssue])

        /// The spec when valid.
        public var spec: CommandSpec? {
            if case let .valid(spec) = self {
                return spec
            }
            return nil
        }

        /// The first issue when invalid: what Settings and `command_invalid` show.
        public var firstIssue: CommandHeaderIssue? {
            if case let .invalid(issues) = self {
                return issues.first
            }
            return nil
        }
    }

    // MARK: - File-level messages (D-164)

    static let tooLargeMessage = "Larger than 256 KB. Keep the script small and have it run the real program."
    static let notTextMessage = "Not text. Put a small script here that runs the program."
    static let crlfMessage = "Windows line endings. Save it with LF endings."
    static let shebangMessage = "the first line must be #! and a full path."
    static let envMessage = "use the interpreter's full path, not /usr/bin/env."
    static let shebangArgumentsMessage = "the first line can pass at most one argument to the interpreter."
    static let missingNameMessage = "Missing “# sereno: name = …”."

    /// Parses a command file's bytes.
    public static func parse(_ data: Data) -> Result {
        guard data.count <= maxFileBytes else { return .invalid([CommandHeaderIssue(line: nil, tooLargeMessage)]) }
        guard !isMachO(data), !data.contains(0), let text = String(data: data, encoding: .utf8) else {
            return .invalid([CommandHeaderIssue(line: nil, notTextMessage)])
        }
        let lines = lines(of: text)
        if let crIndex = lines.firstIndex(where: { $0.contains("\r") }) {
            return .invalid([CommandHeaderIssue(line: crIndex + 1, crlfMessage)])
        }
        if let issue = invisibleCharacterIssue(data, lines) {
            return .invalid([issue])
        }
        let interpreter: (path: String, argument: String?)
        switch shebang(lines[0]) {
        case let .success(value): interpreter = value
        case let .failure(issue): return .invalid([issue])
        }
        var parser = LineParser()
        let blockEnd = leadingBlockEnd(lines)
        for index in 1 ..< lines.count where lines[index].hasPrefix(linePrefix) {
            let line = index + 1
            guard index < blockEnd else {
                parser.issue(line, "header lines must come before the first command.")
                continue
            }
            parser.headerLineCount += 1
            if parser.headerLineCount > maxHeaderLines {
                parser.issue(line, "a header has at most \(maxHeaderLines) “# sereno:” lines.")
                continue
            }
            if lines[index].count > maxHeaderLineLength {
                parser.issue(line, "header lines can be at most \(maxHeaderLineLength) characters.")
                continue
            }
            parser.parse(String(lines[index].dropFirst(linePrefix.count)), line: line)
        }
        return parser.finish(interpreter: interpreter.path, argument: interpreter.argument)
    }

    /// The lines of `text`, split on LF only. Splitting by `Character` would keep `"\r\n"` (one grapheme) whole, so
    /// this splits Unicode scalars and a CR stays in its line for the CRLF check.
    static func lines(of text: String) -> [String] {
        text.unicodeScalars.split(separator: "\n", omittingEmptySubsequences: false).map {
            String(String.UnicodeScalarView($0))
        }
    }

    /// The index just past the leading comment block: line 2 onward up to the first line that is neither blank nor
    /// starts with `#` (leading spaces ignored).
    /// Bidi overrides and isolates, zero-width and line/paragraph separators, NEL, BOM and C0 controls other than
    /// tab hide what a script really does from the person approving it, so a file holding any of them is invalid
    /// (and can't be approved). Line feeds are already split out; a CR is reported before this check.
    static func isInvisible(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09: false
        case 0x00 ... 0x1F, 0x85, 0x200B ... 0x200F, 0x2028, 0x2029, 0x202A ... 0x202E, 0x2066 ... 0x2069, 0xFEFF:
            true
        default: false
        }
    }

    static func invisibleCharacterIssue(_ data: Data, _ lines: [String]) -> CommandHeaderIssue? {
        // String(data:encoding:) drops a leading byte-order mark, so look for it in the bytes.
        if data.starts(with: [0xEF, 0xBB, 0xBF]) {
            return CommandHeaderIssue(line: 1, "invisible or direction-changing character (U+FEFF).")
        }
        for (index, line) in lines.enumerated() {
            if let scalar = line.unicodeScalars.first(where: isInvisible) {
                let code = String(scalar.value, radix: 16, uppercase: true)
                let padded = String(repeating: "0", count: max(0, 4 - code.count)) + code
                return CommandHeaderIssue(line: index + 1, "invisible or direction-changing character (U+\(padded)).")
            }
        }
        return nil
    }

    static func leadingBlockEnd(_ lines: [String]) -> Int {
        var index = 1
        while index < lines.count {
            let trimmed = lines[index].drop { $0 == " " || $0 == "\t" }
            guard trimmed.isEmpty || trimmed.hasPrefix("#") else { break }
            index += 1
        }
        return index
    }

    private static func shebang(_ line: String) -> Swift.Result<(path: String, argument: String?), CommandHeaderIssue> {
        guard line.hasPrefix("#!") else { return .failure(CommandHeaderIssue(line: 1, shebangMessage)) }
        let parts = line.dropFirst(2).split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard let path = parts.first, path.hasPrefix("/") else {
            return .failure(CommandHeaderIssue(line: 1, shebangMessage))
        }
        if path == "/usr/bin/env" {
            return .failure(CommandHeaderIssue(line: 1, envMessage))
        }
        guard parts.count <= 2 else { return .failure(CommandHeaderIssue(line: 1, shebangArgumentsMessage)) }
        return .success((path, parts.count == 2 ? parts[1] : nil))
    }

    /// Mach-O and universal binary magic numbers, either byte order.
    private static func isMachO(_ data: Data) -> Bool {
        guard data.count >= 4 else { return false }
        let magic = data.prefix(4).reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        return [0xFEED_FACE, 0xFEED_FACF, 0xCEFA_EDFE, 0xCFFA_EDFE, 0xCAFE_BABE, 0xBEBA_FECA].contains(magic)
    }
}

/// One header problem (ADR 0042 §4), shown in Settings as "Line 5: unknown key “timout”." (D-164).
public struct CommandHeaderIssue: Error, Sendable, Hashable {
    /// The 1-based line, or `nil` for a file-level problem (too large, not text, no `name`).
    public var line: Int?
    /// The message without the line prefix.
    public var message: String

    public init(line: Int?, _ message: String) {
        self.line = line
        self.message = message
    }

    /// The D-164 detail line: "Line 5: …" or the file-level message alone.
    public var text: String {
        line.map { "Line \($0): " + message } ?? message
    }
}

// MARK: - Header lines

/// Accumulates the header lines of one file.
private struct LineParser {
    /// Every line issue, in the order found.
    var issues: [(line: Int, message: String)] = []
    var headerLineCount = 0
    var name: String?
    var description: String?
    var output: CommandOutputMode?
    var timeout: Int?
    var params: [(param: CommandParam, line: Int)] = []
    struct HelpLine {
        var id: String
        var text: String
        var line: Int
    }

    var helps: [HelpLine] = []
    /// Lines whose param failed to parse, so a `help` for it is not also "undeclared".
    var failedParamIDs: Set<String> = []

    mutating func issue(_ line: Int, _ message: String) {
        issues.append((line, message))
    }

    mutating func parse(_ body: String, line: Int) {
        guard let equals = body.firstIndex(of: "=") else {
            issue(line, "expected “key = value”.")
            return
        }
        let key = body[..<equals].trimmingCharacters(in: .whitespaces)
        let value = body[body.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        switch key {
        case "name": setName(value, line)
        case "description": setDescription(value, line)
        case "output": setOutput(value, line)
        case "timeout": setTimeout(value, line)
        case "param", "help": issue(line, "“\(key)” needs an id: \(key) <id> = ….")
        default:
            if let id = suffix(of: key, after: "param") {
                addParam(id: id, value, line)
            } else if let id = suffix(of: key, after: "help") {
                addHelp(id: id, value, line)
            } else {
                issue(line, "unknown key “\(key)”.")
            }
        }
    }

    private func suffix(of key: String, after word: String) -> String? {
        guard key.hasPrefix(word), let next = key.dropFirst(word.count).first, next == " " || next == "\t" else {
            return nil
        }
        return key.dropFirst(word.count).trimmingCharacters(in: .whitespaces)
    }

    private mutating func setName(_ value: String, _ line: Int) {
        guard name == nil else { return issue(line, "“name” is repeated.") }
        guard (1 ... CommandSpec.nameLimit).contains(value.count) else {
            name = ""
            return issue(line, "name must be 1 to \(CommandSpec.nameLimit) characters.")
        }
        name = value
    }

    private mutating func setDescription(_ value: String, _ line: Int) {
        guard description == nil else { return issue(line, "“description” is repeated.") }
        description = value
        if value.count > CommandSpec.textLimit {
            issue(line, "description can be at most \(CommandSpec.textLimit) characters.")
        }
    }

    private mutating func setOutput(_ value: String, _ line: Int) {
        guard output == nil else { return issue(line, "“output” is repeated.") }
        guard let mode = CommandOutputMode(rawValue: value) else {
            output = .text
            return issue(line, "output must be json, text or none.")
        }
        output = mode
    }

    private mutating func setTimeout(_ value: String, _ line: Int) {
        guard timeout == nil else { return issue(line, "“timeout” is repeated.") }
        timeout = CommandSpec.defaultTimeoutSeconds
        guard value.unicodeScalars.allSatisfy({ ("0" ... "9").contains($0) }), let seconds = Int(value),
              CommandSpec.timeoutRange.contains(seconds)
        else {
            return issue(line, "timeout must be a whole number of seconds from 1 to 3600.")
        }
        timeout = seconds
    }

    private mutating func addParam(id: String, _ value: String, _ line: Int) {
        guard CommandParamGrammar.isValidID(id) else {
            return issue(
                line,
                "parameter id “\(id)” must be lowercase letters, digits and _, starting with a letter, "
                    + "at most 32 characters."
            )
        }
        guard !params.contains(where: { $0.param.id == id }), !failedParamIDs.contains(id) else {
            return issue(line, "parameter “\(id)” is declared twice.")
        }
        guard params.count + failedParamIDs.count < CommandSpec.maxParams else {
            failedParamIDs.insert(id)
            return issue(line, "a header declares at most \(CommandSpec.maxParams) parameters.")
        }
        switch CommandParamGrammar.parse(id: id, value) {
        case let .success(param): params.append((param, line))
        case let .failure(error):
            failedParamIDs.insert(id)
            issue(line, error.message)
        }
    }

    private mutating func addHelp(id: String, _ value: String, _ line: Int) {
        guard !helps.contains(where: { $0.id == id }) else { return issue(line, "help for “\(id)” is repeated.") }
        helps.append(HelpLine(id: id, text: value, line: line))
        if value.count > CommandSpec.textLimit {
            issue(line, "help can be at most \(CommandSpec.textLimit) characters.")
        }
    }

    mutating func finish(interpreter: String, argument: String?) -> CommandHeader.Result {
        for help in helps {
            if let index = params.firstIndex(where: { $0.param.id == help.id }) {
                params[index].param.help = help.text.isEmpty ? nil : help.text
            } else if !failedParamIDs.contains(help.id) {
                issue(help.line, "help names an undeclared parameter “\(help.id)”.")
            }
        }
        var optionalPositional: String?
        for (param, line) in params where param.isPositional {
            if param.isRequired, let earlier = optionalPositional {
                issue(
                    line,
                    "required parameter “\(param.id)” can't follow optional parameter “\(earlier)”: "
                        + "put it first or give it a flag."
                )
            } else if !param.isRequired, optionalPositional == nil {
                optionalPositional = param.id
            }
        }
        // Every issue so far has a line; a missing name is the one file-level issue and goes last.
        var all = issues.enumerated().sorted { ($0.element.line, $0.offset) < ($1.element.line, $1.offset) }
            .map { CommandHeaderIssue(line: $0.element.line, $0.element.message) }
        if name == nil {
            all.append(CommandHeaderIssue(line: nil, CommandHeader.missingNameMessage))
        }
        guard all.isEmpty, let name else { return .invalid(all) }
        return .valid(CommandSpec(
            name: name,
            description: description,
            output: output ?? .text,
            timeoutSeconds: timeout ?? CommandSpec.defaultTimeoutSeconds,
            params: params.map(\.param),
            interpreter: interpreter,
            interpreterArgument: argument
        ))
    }
}
