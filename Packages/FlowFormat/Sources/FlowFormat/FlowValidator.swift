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
        flow(from: document).validate()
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
