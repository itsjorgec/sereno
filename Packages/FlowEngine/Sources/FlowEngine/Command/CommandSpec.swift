// CommandSpec — what a command file's `# sereno:` header declares (ADR 0042 §4).

/// A parsed, valid command header (ADR 0042 §4): the display name, the output mode, the timeout and the typed
/// parameters in argv order. Produced only by ``CommandHeader/parse(_:)``.
public struct CommandSpec: Sendable, Hashable {
    /// The `timeout` when the header has none, in seconds.
    public static let defaultTimeoutSeconds = 120
    /// The allowed `timeout`, in seconds.
    public static let timeoutRange: ClosedRange<Int> = 1 ... 3600
    /// The most parameters a header may declare.
    public static let maxParams = 16
    /// The longest `name`, in characters.
    public static let nameLimit = 60
    /// The longest `description` or `help`, in characters.
    public static let textLimit = 200

    /// `name`: the display name, 1–60 characters.
    public var name: String
    /// `description`, up to 200 characters; `nil` when absent.
    public var description: String?
    /// `output`; `text` when absent.
    public var output: CommandOutputMode
    /// `timeout` in seconds; 120 when absent.
    public var timeoutSeconds: Int
    /// The `param` lines in declaration (argv) order, each with its `help`.
    public var params: [CommandParam]
    /// The interpreter path from line 1 (`/bin/zsh`), always absolute and never `/usr/bin/env`.
    public var interpreter: String
    /// The one interpreter argument from line 1 (`-I`), if any.
    public var interpreterArgument: String?

    public init(
        name: String,
        description: String? = nil,
        output: CommandOutputMode = .text,
        timeoutSeconds: Int = CommandSpec.defaultTimeoutSeconds,
        params: [CommandParam] = [],
        interpreter: String,
        interpreterArgument: String? = nil
    ) {
        self.name = name
        self.description = description
        self.output = output
        self.timeoutSeconds = timeoutSeconds
        self.params = params
        self.interpreter = interpreter
        self.interpreterArgument = interpreterArgument
    }

    /// The parameter with `id`, if declared.
    public func param(_ id: String) -> CommandParam? {
        params.first { $0.id == id }
    }

    /// The effective timeout of a step: the header's, lowered by the step's `timeout_seconds` when that is smaller
    /// and positive, never raised (ADR 0042 §2).
    public func effectiveTimeout(stepTimeoutSeconds: Double?) -> Double {
        let own = Double(timeoutSeconds)
        guard let step = stepTimeoutSeconds, step > 0 else { return own }
        return min(own, step)
    }
}

/// The header's `output` key (ADR 0042 §4, §6).
public enum CommandOutputMode: String, CaseIterable, Sendable, Hashable {
    /// stdout must be one JSON value; emitted parsed.
    case json
    /// stdout as UTF-8 text with one trailing newline removed.
    case text
    /// stdout read and discarded; `output` is `null`.
    case none
}

/// One `# sereno: param` line (ADR 0042 §4).
public struct CommandParam: Sendable, Hashable, Identifiable {
    /// `[a-z][a-z0-9_]{0,31}`.
    public var id: String
    public var type: CommandParamType
    /// `required` (the default) unless `optional` or a `default` was given.
    public var isRequired: Bool
    /// The `default` literal, already typed and checked against the param's own rules.
    public var defaultValue: JSONValue?
    /// `min`: the value range for integer / number, the length for string.
    public var min: Double?
    /// `max`: as `min`.
    public var max: Double?
    /// `flag`; `nil` for a positional parameter.
    public var flag: CommandFlag?
    /// `pattern` (string only), an ICU regular expression matched against the whole value.
    public var pattern: String?
    /// The `help` line for this parameter, if any.
    public var help: String?

    public init(
        id: String,
        type: CommandParamType,
        isRequired: Bool = true,
        defaultValue: JSONValue? = nil,
        min: Double? = nil,
        max: Double? = nil,
        flag: CommandFlag? = nil,
        pattern: String? = nil,
        help: String? = nil
    ) {
        self.id = id
        self.type = type
        self.isRequired = isRequired
        self.defaultValue = defaultValue
        self.min = min
        self.max = max
        self.flag = flag
        self.pattern = pattern
        self.help = help
    }

    /// Whether the parameter has no flag (its value is one bare argv entry).
    public var isPositional: Bool {
        flag == nil
    }
}

/// A parameter's declared type (ADR 0042 §4 `type`).
public enum CommandParamType: Sendable, Hashable {
    case string
    case integer
    case number
    case boolean
    /// `enum(a|b|c)`: 2–32 unique members of `[A-Za-z0-9_.:]{1,64}`.
    case enumeration([String])

    /// The type as the header writes it (`integer`, `enum(fast|full)`); also MCP `list_commands`' `type`.
    public var headerText: String {
        switch self {
        case .string: "string"
        case .integer: "integer"
        case .number: "number"
        case .boolean: "boolean"
        case let .enumeration(members): "enum(" + members.joined(separator: "|") + ")"
        }
    }

    /// The members of an `enum`, else `nil`.
    public var members: [String]? {
        if case let .enumeration(members) = self {
            return members
        }
        return nil
    }
}

/// A parameter's `flag` option (ADR 0042 §4 argv mapping).
public struct CommandFlag: Sendable, Hashable {
    /// The flag without a trailing `=`: `--server-id`, `-v`.
    public var name: String
    /// Written with a trailing `=`: the value joins the flag in one argv entry (`--server-id=1234`).
    public var joined: Bool

    public init(name: String, joined: Bool) {
        self.name = name
        self.joined = joined
    }

    /// The flag as the header writes it.
    public var headerText: String {
        joined ? name + "=" : name
    }
}
