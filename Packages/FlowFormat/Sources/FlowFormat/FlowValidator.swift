// FlowValidator — structural validation of a decoded `.flow.json` document (PRD §10, DESIGN §8).
//
// PRD §10: "Import validates schema, unknown action types, template syntax, and cycles". "Schema" is
// `FlowFormat.decode(_:)` (envelope + `additionalProperties: false`), "unknown action types" is
// `ActionType` being a closed, `Decodable` enum (an unrecognised `type` string fails to decode, which
// surfaces as `FlowFormatError.malformedJSON`), and "template syntax" and "cycles" (plus everything
// else `Flow.validate()` checks, ADR 0022 §6) are this file.
import FlowEngine
import Foundation

/// Validates a `.flow.json` document against the same rules `Flow.validate()` enforces (PRD §10,
/// schema description: the uniqueness and graph-reachability invariants JSON Schema itself cannot
/// express — duplicate slugs, dangling/invalid-port/duplicate edges, edges into triggers, self-edges,
/// an unknown `return_action`, and cycles) plus template syntax, template references and reserved
/// slugs (ADR 0022 §6).
public enum FlowValidator {
    /// Every problem found in `document`.
    ///
    /// Converts it to a `Flow` first, without a device mapping — `Flow.validate()` only reads config
    /// strings containing `{{`, so a document's `$device.<ref>` strings (mapped or not) cannot change
    /// the result.
    public static func validate(_ document: FlowDocument) -> [FlowIssue] {
        validate(document, commands: nil)
    }

    /// ``validate(_:)`` plus, when the app passes this Mac's command catalog, the Run Command findings that need it
    /// (``FlowCommands/issues(in:catalog:)``: `command_unknown`, `command_not_ready`, `command_param_unknown`,
    /// `command_param_missing`, `command_param_invalid` for literals; all warnings, ADR 0042 §10). With `nil` (or an
    /// unavailable catalog) the result equals ``validate(_:)``; `sereno-validate` never passes one.
    public static func validate(_ document: FlowDocument, commands: CommandCatalogSnapshot?) -> [FlowIssue] {
        let flow = flow(from: document)
        return runCommandCredentialIssues(flow.validate(), in: flow) + rawDeviceIDIssues(document)
            + waitedApprovalIssues([document]) + FlowCommands.issues(in: flow.actions, catalog: commands)
    }

    /// Gives a credential in a Run Command parameter its ADR 0042 §2 code: FlowEngine's config check reports it as an
    /// `invalid_config` error at `params["<id>"]`; the issue stays an error with that code (FlowEngine has no case for
    /// it) and its message gains the `credential_misuse: ` prefix, as `approval_in_waited_flow` does.
    static func runCommandCredentialIssues(_ issues: [FlowIssue], in flow: Flow) -> [FlowIssue] {
        var credentialFields: [Slug: Set<String>] = [:]
        for action in flow.actions where action.type == .runCommand {
            let fields = RunCommandConfig.credentialFields(in: action.config)
            if !fields.isEmpty {
                credentialFields[action.slug] = Set(fields)
            }
        }
        guard !credentialFields.isEmpty else { return issues }
        return issues.map { issue in
            guard issue.code == .invalidConfig, let action = issue.action, let field = issue.field,
                  credentialFields[action]?.contains(field) == true else { return issue }
            var marked = issue
            marked.message = FlowCommands.credentialMisuseCode + ": " + issue.message
            return marked
        }
    }

    /// The machine-readable name of the ADR 0040 §9 warning. `FlowIssue.Code` belongs to FlowEngine and has no case
    /// for it, so the issue carries `.invalidConfig` and the message starts with this name.
    public static let approvalInWaitedFlowCode = "approval_in_waited_flow"

    /// Warns, per `send_to_flow` in `wait` mode, when the target Flow (found among `documents` by slug) contains an
    /// Approval: the caller blocks for up to the approval's timeout, and the target's run goes `waiting`, not done.
    /// A single document is checked on its own (a Flow that waits on itself); a backup passes all its Flows.
    public static func waitedApprovalIssues(_ documents: [FlowDocument]) -> [FlowIssue] {
        let withApproval = Set(documents.filter { $0.actions.contains { $0.type == .approval } }
            .map(\.flow.slug.rawValue))
        guard !withApproval.isEmpty else { return [] }
        var issues: [FlowIssue] = []
        for document in documents {
            for entry in document.actions where entry.type == .sendToFlow {
                guard let config = SendToFlowConfig(config: entry.config), config.mode == .wait,
                      withApproval.contains(config.targetFlow) else { continue }
                issues.append(FlowIssue(
                    severity: .warning,
                    code: .invalidConfig,
                    message: "\(approvalInWaitedFlowCode): Action \"\(entry.slug)\" waits for Flow "
                        + "\"\(config.targetFlow)\", which contains an Approval; the wait can last as long as the "
                        + "approval's timeout. Use fire_and_forget, or move the Approval to the calling Flow.",
                    action: entry.slug,
                    field: "target_flow"
                ))
            }
        }
        return issues
    }

    /// The device fields that name a device (`device_id`, `device_ids[]` of a Device Event or a Device Action).
    static let deviceFields = ["device_id", "device_ids"]

    /// Whether a device field's string is a raw device id: not a `$device.<ref>`, not `"any"`, not a `{{ }}`
    /// template, not empty.
    public static func isRawDeviceID(_ text: String) -> Bool {
        !text.isEmpty && !text.hasPrefix(DeviceReference.prefix) && text != DeviceEventConfig.anyDevice
            && !Template.containsExpression(text)
    }

    /// One warning per device field that holds a raw device id. An export never writes one (it maps them to
    /// `$device.<ref>`), so a document carrying one was written by hand or by another tool, and `FlowImporter`
    /// keeps it verbatim: the Flow would control that device, if it exists here, without the mapping sheet ever
    /// asking about it. A warning, not an error, so such a document still imports (disabled, like every import).
    /// The code is `invalid_config` because FlowEngine's codes have no closer one.
    static func rawDeviceIDIssues(_ document: FlowDocument) -> [FlowIssue] {
        var issues: [FlowIssue] = []
        for entry in document.actions where entry.type == .deviceEvent || entry.type == .deviceAction {
            for field in deviceFields {
                let texts: [String] = switch entry.config[field] {
                case let .string(text)?: [text]
                case let .array(elements)?: elements.compactMap(\.stringValue)
                default: []
                }
                guard let raw = texts.first(where: isRawDeviceID) else { continue }
                issues.append(FlowIssue(
                    severity: .warning,
                    code: .invalidConfig,
                    message: "Action \"\(entry.slug)\", field \(field): names a device by its id "
                        + "(\"\(FlowFormat.displayFragment(raw))\") instead of a device reference, so import cannot "
                        + "ask which of your devices it means; the Flow uses that device if it is in this Home.",
                    action: entry.slug,
                    field: field
                ))
            }
        }
        return issues
    }

    /// Reads and validates the `.flow.json` file at `url`.
    ///
    /// Throws whatever `FlowFormat.decode(_:)` throws for a malformed file or a wrong-envelope one.
    public static func validateFile(at url: URL) throws -> [FlowIssue] {
        let data = try Data(contentsOf: url)
        let document = try FlowFormat.decode(data)
        return validate(document)
    }

    /// The `Flow` view of `document` used only to run `Flow.validate()` — no device mapping and no
    /// id worth preserving (`FlowImporter` builds the Flow that actually gets kept).
    static func flow(from document: FlowDocument) -> Flow {
        Flow(
            slug: document.flow.slug,
            name: document.flow.name,
            description: document.flow.description ?? "",
            tags: document.flow.tags ?? [],
            actions: document.actions.map { entry in
                Action(
                    slug: entry.slug,
                    type: entry.type,
                    name: entry.name,
                    config: entry.config,
                    position: entry.position,
                    notes: entry.notes ?? "",
                    enabled: entry.enabled ?? true
                )
            },
            edges: document.edges,
            returnAction: document.flow.returnAction
        )
    }
}
