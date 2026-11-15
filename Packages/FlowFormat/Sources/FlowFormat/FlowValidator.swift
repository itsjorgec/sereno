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
        flow(from: document).validate() + rawDeviceIDIssues(document)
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
    private static func flow(from document: FlowDocument) -> Flow {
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
