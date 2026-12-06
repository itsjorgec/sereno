// RunCommandConfig — the typed config of the Run Command action (ADR 0042 §2, A10).

/// A10 Run Command: runs one approved script from Sereno's scripts folder with parameters its header declares
/// (ADR 0042 §2). The config knows no folder: it checks the slug rule, the parameter ids and value kinds, and that
/// no value references a credential. Catalog findings (`command_unknown`, `command_not_ready`, parameter
/// mismatches) are the app validator's, from FlowServices' catalog. `timeout_seconds`, `on_error` and `retry` are
/// the common fields, read by `Action`.
public struct RunCommandConfig: ActionConfig {
    public static let actionType = ActionType.runCommand

    /// The command slug: the file name in the scripts folder (``CommandFileName/isValidSlug(_:)``).
    public var command: String
    /// Parameter id → a literal or a template (string, number or boolean); empty when absent.
    public var params: [String: JSONValue]

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    /// The event emitted on success (ADR 0042 §2 "Emits"); `output` is open (its shape comes from the last Test,
    /// PRD D4).
    public static let declaredOutputShape: JSONValue = [
        "command": ShapeLeaf.string,
        "params": ShapeLeaf.any,
        "exit_code": ShapeLeaf.number,
        "output": ShapeLeaf.any,
        "stderr": ShapeLeaf.string,
        "stderr_truncated": ShapeLeaf.boolean,
        "duration_ms": ShapeLeaf.number,
        "started_at": ShapeLeaf.string,
        "file_sha256": ShapeLeaf.string,
    ]

    /// The message of the config issue for a credential in a parameter: FlowFormat's validator reports these
    /// fields with the code `credential_misuse` (ADR 0042 §10, ADR 0026 §4).
    public static let credentialMessage = "a credential can't be passed to a script."

    /// The `params["id"]` field paths whose value references a credential (`{{ credentials.x }}` or
    /// `$credential:x`), sorted. The executor re-checks rendered values (``CommandArguments/check(_:for:)``).
    public static func credentialFields(in config: [String: JSONValue]) -> [String] {
        guard let params = config["params"]?.objectValue else { return [] }
        return params.keys.sorted().filter { key in
            params[key]?.stringValue.map { !CredentialReferenceScanner.references(in: $0).isEmpty } ?? false
        }.map { "params[" + JSONValue.quote($0) + "]" }
    }

    private init(reading reader: inout ConfigReader) {
        command = reader.string("command", required: true) ?? ""
        if !command.isEmpty, !command.allSatisfy(\.isWhitespace), !CommandFileName.isValidSlug(command) {
            reader.report(
                "command",
                "must be a script name: lowercase letters, digits and _, starting with a letter, at most "
                    + "\(CommandFileName.maxLength) characters; got \(JSONValue.quote(command))."
            )
        }
        params = Self.params(&reader)
    }

    private static func params(_ reader: inout ConfigReader) -> [String: JSONValue] {
        guard let members = reader.object("params") else { return [:] }
        var result: [String: JSONValue] = [:]
        for (id, value) in members.sorted(by: { $0.key < $1.key }) {
            let field = reader.memberPath("params", id)
            guard CommandParamGrammar.isValidID(id) else {
                reader.report(
                    field: field,
                    "parameter ids are lowercase letters, digits and _, starting with a letter, at most 32 characters."
                )
                continue
            }
            switch value {
            case .null:
                continue
            case let .string(text) where !CredentialReferenceScanner.references(in: text).isEmpty:
                reader.report(field: field, credentialMessage)
            case .string, .number, .bool:
                result[id] = value
            case .array, .object:
                reader.report(field: field, "expected a string, number or boolean, got \(value.typeName).")
            }
        }
        return result
    }
}
