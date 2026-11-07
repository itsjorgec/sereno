// FlowFormatError — errors thrown by the `.flow.json` codec, importer and exporter (PRD §10).
import FlowEngine

/// Everything that can go wrong decoding, importing or exporting a `.flow.json` document (PRD §10).
public enum FlowFormatError: Error, Sendable, Hashable, CustomStringConvertible {
    /// The top-level `format` field is not `FlowFormat.formatIdentifier`.
    case wrongFormat(found: String)
    /// The top-level `format_version` field is outside `1...FlowFormat.formatVersion`.
    case unsupportedVersion(found: Int)
    /// A JSON object carried a key the schema does not allow there (every object in
    /// `flow.v1.schema.json` sets `"additionalProperties": false`). `path` names the offending key,
    /// qualified by its position — e.g. `"actions[2].foo"`, `"device_refs.living_room_lamp.foo"`.
    case unknownKey(path: String)
    /// The document decoded and its envelope checked out, but `FlowValidator.validate(_:)` (which
    /// `FlowImporter` calls before building a `Flow`) found one or more problems.
    case invalidDocument([FlowIssue])
    /// Decoding failed for any reason other than the two above: invalid JSON syntax, a value of the
    /// wrong shape, or a string that fails the `Slug` grammar. The underlying error's description is
    /// carried along for diagnostics.
    case malformedJSON(String)
    /// `FlowExporter` found a raw device id in an action's config that its `deviceRefs` closure could
    /// not map to a symbolic reference — exporting it would leak a raw device id (PRD §10).
    case unmappedDevice(id: String)
    /// `requires.app_min_version` names a newer app than the one importing (ADR 0034 §8): an older build would
    /// fail at run time on capabilities it does not know. `required` is the document's version as parsed
    /// (`FlowFormat.displayAppVersion`: `MAJOR.MINOR.PATCH`, never the document's string unbounded).
    case requiresNewerApp(required: String)

    public var description: String {
        switch self {
        case let .wrongFormat(found):
            "Expected \"format\": \"\(FlowFormat.formatIdentifier)\", found \"\(found)\"."
        case let .unsupportedVersion(found):
            "Unsupported format_version \(found); this build reads versions 1...\(FlowFormat.formatVersion)."
        case let .unknownKey(path):
            "Unknown key at \"\(path)\"; the schema does not allow additional properties there."
        case let .invalidDocument(issues):
            "The Flow is invalid: " + issues.map(\.message).joined(separator: " ")
        case let .malformedJSON(message):
            "Malformed .flow.json: \(message)"
        case let .unmappedDevice(id):
            "Cannot export raw device id \"\(id)\": no symbolic reference was provided for it."
        case let .requiresNewerApp(required):
            "This Flow needs Sereno \(FlowFormat.displayAppVersion(required)) or newer."
        }
    }
}
