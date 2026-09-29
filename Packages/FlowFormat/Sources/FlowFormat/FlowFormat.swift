// FlowFormat — the `.flow.json` export/import contract (PRD §10, ADR 0009).
import FlowEngine
import Foundation

public enum FlowFormat {
    /// `format` field of every export.
    public static let formatIdentifier = "APP_NAME.flow"
    /// `format_version` produced by this build; readers accept `1...formatVersion`.
    public static let formatVersion = 1

    /// The minimum app version every export declares in `requires.app_min_version` (PRD §10 example).
    public static let exportedAppMinVersion = "0.1.0"
    /// The backend list every export declares in `requires.backends` (PRD §10 example; HomeKit is
    /// the only backend the MVP ships).
    public static let exportedBackends = ["homekit"]

    /// Decodes a `.flow.json` document and checks its envelope.
    ///
    /// Throws `FlowFormatError.unknownKey` for any `"additionalProperties": false` violation (schema),
    /// `.wrongFormat` when `format` is not `formatIdentifier`, `.unsupportedVersion` when
    /// `format_version` is outside `1...formatVersion`, and `.malformedJSON` for anything else that
    /// goes wrong while decoding — invalid JSON syntax, a value of the wrong shape, or a string that
    /// fails the `Slug` grammar.
    public static func decode(_ data: Data) throws -> FlowDocument {
        let document: FlowDocument
        do {
            document = try decoder.decode(FlowDocument.self, from: data)
        } catch let error as FlowFormatError {
            throw error
        } catch {
            throw FlowFormatError.malformedJSON(String(describing: error))
        }
        guard document.format == formatIdentifier else {
            throw FlowFormatError.wrongFormat(found: document.format)
        }
        guard (1 ... formatVersion).contains(document.formatVersion) else {
            throw FlowFormatError.unsupportedVersion(found: document.formatVersion)
        }
        return document
    }

    /// Encodes `document` as pretty, deterministic JSON with a trailing newline (PRD §10).
    ///
    /// Uses `JSONEncoder.sortedKeys`, so object keys come out alphabetically — this differs from the
    /// listing order in PRD §10's example, which is fine since the schema does not constrain key
    /// order, and determinism (byte-equal output for the same document, every time) matters more here
    /// than matching that example's ordering.
    public static func encode(_ document: FlowDocument) throws -> Data {
        var data = try encoder.encode(document)
        data.append(UInt8(ascii: "\n"))
        return data
    }

    /// The decoder `decode(_:)` uses.
    static let decoder = JSONDecoder()

    /// The encoder `encode(_:)` uses: pretty-printed, alphabetically sorted keys, unescaped slashes —
    /// deterministic across runs and platforms.
    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return encoder
    }()

    /// The published JSON Schema for `format_version` 1 (PRD §10), bundled as a resource by
    /// `Package.swift`'s `.copy("Schema")`.
    public static let schemaURL: URL = {
        guard let url = Bundle.module.url(
            forResource: "flow.v1.schema",
            withExtension: "json",
            subdirectory: "Schema"
        ) else {
            preconditionFailure("FlowFormat resource bundle is missing Schema/flow.v1.schema.json")
        }
        return url
    }()

    /// The raw bytes of the published JSON Schema (PRD §10).
    public static func schemaData() throws -> Data {
        try Data(contentsOf: schemaURL)
    }
}
