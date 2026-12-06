// FlowCommands — what a Flow's Run Command steps need from this Mac's scripts folder (ADR 0042 §10, D-168).
//
// FlowFormat knows no folder: the catalog is passed in by the app (inspector, import sheet, MCP `validate_flow`).
// Without a catalog nothing here reports anything, so `sereno-validate` checks only the document rules.
import FlowEngine

/// One Run Command step and how its `params` fit the script's header.
public struct FlowCommandStep: Sendable, Hashable {
    /// One literal parameter value that fails the script's rules: the parameter and the D-166 rule sentence (never
    /// the value).
    public struct InvalidValue: Sendable, Hashable {
        public var parameter: String
        public var message: String

        public init(parameter: String, message: String) {
            self.parameter = parameter
            self.message = message
        }
    }

    /// The step's slug.
    public var action: Slug
    /// `params` keys the header does not declare, sorted. Ignored at run time (ADR 0042 §5).
    public var undeclaredParams: [String]
    /// Required parameters with no value and no default, in declaration order.
    public var missingParams: [String]
    /// Literal values (not `{{ }}` templates) that fail the parameter's rules, in declaration order.
    public var invalidValues: [InvalidValue]

    public init(
        action: Slug,
        undeclaredParams: [String] = [],
        missingParams: [String] = [],
        invalidValues: [InvalidValue] = []
    ) {
        self.action = action
        self.undeclaredParams = undeclaredParams
        self.missingParams = missingParams
        self.invalidValues = invalidValues
    }

    /// Whether the step's parameters fit the header (or there was no header to compare with).
    public var paramsMatch: Bool {
        undeclaredParams.isEmpty && missingParams.isEmpty && invalidValues.isEmpty
    }
}

/// One distinct command a Flow names, for the import sheet's "Commands" section (D-168): the slug, its status on this
/// Mac and the steps that run it. Nothing in it blocks an import; the Flow arrives disabled as always.
public struct FlowCommandUse: Sendable, Hashable, Identifiable {
    /// The command slug (the file name in the scripts folder).
    public var command: String
    /// The status on this Mac; `nil` when no catalog was given or the catalog is unavailable (an old bridge).
    public var status: CommandStatus?
    /// The header's display name, when the folder has a file with a header that parses.
    public var displayName: String?
    /// Every step that runs this command, in Flow order. Parameter findings are empty without a header.
    public var steps: [FlowCommandStep]

    public init(command: String, status: CommandStatus?, displayName: String?, steps: [FlowCommandStep]) {
        self.command = command
        self.status = status
        self.displayName = displayName
        self.steps = steps
    }

    public var id: String {
        command
    }
}

/// Reads a Flow's Run Command steps against a catalog snapshot (ADR 0042 §10).
public enum FlowCommands {
    /// `command_unknown`: no command file with that slug on this Mac.
    public static let unknownCode = "command_unknown"
    /// `command_not_ready`: the file is there but cannot run yet (needs approval, changed, not executable, invalid).
    public static let notReadyCode = "command_not_ready"
    /// `command_param_unknown`: a `params` key the header does not declare.
    public static let paramUnknownCode = "command_param_unknown"
    /// `command_param_missing`: a required parameter has no value.
    public static let paramMissingCode = "command_param_missing"
    /// `command_param_invalid`: a literal value fails the parameter's rules.
    public static let paramInvalidCode = RunCommandErrorCode.paramInvalid.rawValue
    /// `credential_misuse`: a credential in a parameter (ADR 0026 §4); reported by ``FlowValidator`` as an error.
    public static let credentialMisuseCode = RunCommandErrorCode.credentialMisuse.rawValue

    /// Whether `issue` is one of ``issues(in:catalog:)``'s catalog findings (never `credential_misuse`, which the
    /// document alone decides). A surface that already lists them per command (the import sheet's "Commands"
    /// section, D-168) filters them out of its generic warnings so each finding shows once.
    public static func isCatalogFinding(_ issue: FlowIssue) -> Bool {
        guard issue.severity == .warning, issue.code == .invalidConfig else { return false }
        return [unknownCode, notReadyCode, paramUnknownCode, paramMissingCode, paramInvalidCode]
            .contains { issue.message.hasPrefix($0 + ": ") }
    }

    /// ``uses(in:catalog:)`` for a pasted or imported document, before any device mapping (commands do not depend on
    /// it). The import sheet's "Commands" section reads this (D-168).
    public static func uses(in document: FlowDocument, catalog: CommandCatalogSnapshot?) -> [FlowCommandUse] {
        uses(in: FlowValidator.flow(from: document).actions, catalog: catalog)
    }

    /// The distinct commands `actions` name, in first-use order. A step whose `command` is empty or not a valid slug
    /// is skipped (the config validation reports it).
    public static func uses(in actions: [Action], catalog: CommandCatalogSnapshot?) -> [FlowCommandUse] {
        let usable = catalog.flatMap { $0.available ? $0 : nil }
        var order: [String] = []
        var steps: [String: [FlowCommandStep]] = [:]
        for action in actions where action.type == .runCommand {
            guard let command = action.config["command"]?.stringValue, CommandFileName.isValidSlug(command) else {
                continue
            }
            if steps[command] == nil {
                order.append(command)
            }
            let spec = usable?.command(command)?.spec
            steps[command, default: []].append(step(action, spec: spec))
        }
        return order.map { command in
            let listing = usable?.command(command)
            return FlowCommandUse(
                command: command,
                status: usable.map { $0.status(of: command) },
                displayName: listing?.spec?.name,
                steps: steps[command] ?? []
            )
        }
    }

    /// The catalog findings for `actions`, all warnings (ADR 0042 §10: catalogs are per Mac and a document travels),
    /// in action order. Empty when `catalog` is `nil` or unavailable. The issue code is `invalid_config` (FlowEngine
    /// has no case for these) and the message starts with the ADR's code and a colon, as ``FlowValidator`` does for
    /// `approval_in_waited_flow`.
    public static func issues(in actions: [Action], catalog: CommandCatalogSnapshot?) -> [FlowIssue] {
        guard let catalog, catalog.available else { return [] }
        var issues: [FlowIssue] = []
        let uses = uses(in: actions, catalog: catalog)
        let byCommand = Dictionary(uniqueKeysWithValues: uses.map { ($0.command, $0) })
        for action in actions where action.type == .runCommand {
            guard let command = action.config["command"]?.stringValue, let use = byCommand[command],
                  let step = use.steps.first(where: { $0.action == action.slug }) else { continue }
            if let sentence = statusSentence(use.status) {
                let code = use.status == .missing ? unknownCode : notReadyCode
                issues.append(warning(code, action, field: "command", "runs \"\(command)\". " + sentence))
            }
            for id in step.undeclaredParams {
                issues.append(warning(
                    paramUnknownCode, action, field: paramField(id),
                    "sets “\(id)”, which the script doesn't declare. It is ignored."
                ))
            }
            for id in step.missingParams {
                issues.append(warning(
                    paramMissingCode, action, field: "params",
                    "doesn't set “\(id)”, which the script requires."
                ))
            }
            for invalid in step.invalidValues {
                issues.append(warning(
                    paramInvalidCode, action, field: paramField(invalid.parameter),
                    invalid.parameter + ": " + invalid.message
                ))
            }
        }
        return issues
    }

    /// The D-168 sentence for a status that is not Ready; `nil` for Ready or no status.
    public static func statusSentence(_ status: CommandStatus?) -> String? {
        switch status {
        case nil, .ready?: nil
        case .missing?: "Not in the scripts folder. The step fails until you add the script and approve it."
        case .needsApproval?: "Needs your approval in Settings › Commands."
        case .changedSinceApproval?: "Changed since approval."
        case let status?: "Can't run: " + (status.detail ?? status.word) + "."
        }
    }

    /// The config field path of one parameter, as the config reader writes it: `params["server_id"]`.
    static func paramField(_ id: String) -> String {
        "params[" + JSONValue.string(id).description + "]"
    }

    private static func step(_ action: Action, spec: CommandSpec?) -> FlowCommandStep {
        guard let spec else { return FlowCommandStep(action: action.slug) }
        let params = action.config["params"]?.objectValue ?? [:]
        let declared = Set(spec.params.map(\.id))
        var result = FlowCommandStep(
            action: action.slug,
            undeclaredParams: params.keys.filter { !declared.contains($0) }.sorted()
        )
        for param in spec.params {
            let given: JSONValue? = params[param.id].flatMap(presentValue)
            guard let value = given else {
                if param.isRequired, param.defaultValue == nil {
                    result.missingParams.append(param.id)
                }
                continue
            }
            if case let .string(text) = value, Template.containsExpression(text) {
                continue
            }
            if case let .failure(rule) = CommandArguments.check(value, for: param), rule != .credential {
                result.invalidValues.append(.init(parameter: param.id, message: rule.message))
            }
        }
        return result
    }

    /// `nil` for a value that counts as not set (`null`, the empty string), as ``CommandArguments/build(spec:values:)``
    /// treats it.
    private static func presentValue(_ value: JSONValue) -> JSONValue? {
        switch value {
        case .null, .string(""): nil
        default: value
        }
    }

    private static func warning(_ code: String, _ action: Action, field: String, _ text: String) -> FlowIssue {
        FlowIssue(
            severity: .warning,
            code: .invalidConfig,
            message: "\(code): Action \"\(action.slug)\" " + text,
            action: action.slug,
            field: field
        )
    }
}
