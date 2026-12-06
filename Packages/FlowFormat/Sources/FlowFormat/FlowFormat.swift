// FlowFormat — the `.flow.json` export/import contract (PRD §10, ADR 0009).
import FlowEngine
import Foundation

public enum FlowFormat {
    /// `format` field of every export.
    public static let formatIdentifier = "sereno.flow"
    /// `format_version` produced by this build; readers accept `1...formatVersion`.
    public static let formatVersion = 1

    /// The minimum app version an export declares in `requires.app_min_version` (PRD §10 example): the floor, for
    /// Flows that use no capability newer than it (``appMinVersion(for:)``).
    public static let exportedAppMinVersion = "0.1.0"
    /// `requires.app_min_version` of an export whose Flows use a capability set v2 slug (ADR 0034 §8): the first
    /// version that ships ADR 0034 (0.2.0, chosen because no version was declared before). An older build parses
    /// those slugs as unknown.
    public static let capabilitySetV2AppMinVersion = "0.2.0"
    /// `requires.app_min_version` of an export whose Flows use ADR 0040 (an `approval` action, or a Device Event with
    /// `ignore_flow_writes: true`); it wins over the others. A 0.2.0 build refuses such a document with "This Flow
    /// needs Sereno 0.3.0 or newer." instead of failing to decode it.
    public static let approvalsAppMinVersion = "0.3.0"
    /// `requires.app_min_version` of an export whose templates read the Flow's home (`flow.home`, `flow.home_id` or
    /// `trigger.device.home`, ADR 0041 §5, §9); it wins over every other floor. An older build would render those
    /// paths as `null`, so it says "needs a newer Sereno" instead. `"any"` per home needs no bump: an older build
    /// reads it as every device, which was its meaning there.
    public static let multiHomeAppMinVersion = "0.4.0"
    /// `requires.app_min_version` of an export whose Flows contain a `run_command` action (ADR 0042 §10, "the next
    /// minor app version"); it wins over every other floor. An older build cannot decode the type at all, so it
    /// says "This Flow needs Sereno 0.5.0 or newer." instead.
    public static let runCommandAppMinVersion = "0.5.0"
    /// The version of the app this build of FlowFormat ships in, which ``FlowImporter`` compares a document's
    /// `requires.app_min_version` with (ADR 0034 §8). No app version is declared anywhere else yet (no release has
    /// shipped), so this constant is the one source; it is the version that ships Run Command (ADR 0042 §10).
    /// Bump it with the app's release version.
    public static let currentAppVersion = "0.5.0"
    /// The 29 capability slugs ADR 0034 §3 added, frozen with this version. FlowFormat does not depend on DeviceKit;
    /// `LegacyAliasParityTests` in FlowServices checks this list against `Capability.standard`.
    public static let capabilitySetV2Slugs: Set<String> = [
        "fan_speed", "fan_direction", "oscillate", "fan_mode",
        "target_temperature", "thermostat_mode", "thermostat_state", "heating_threshold", "cooling_threshold",
        "target_humidity", "humidifier_threshold", "dehumidifier_threshold", "humidifier_mode", "humidifier_state",
        "position", "percent_open", "position_state", "obstruction_detected",
        "security_system", "carbon_monoxide", "carbon_monoxide_level", "co2_detected", "tampered", "fault",
        "low_battery", "in_use", "pm2_5", "pm10", "voc",
    ]

    /// The `requires.app_min_version` an export of `flows` declares: ``runCommandAppMinVersion`` when any action is a
    /// `run_command`, else ``multiHomeAppMinVersion`` when a template reads the Flow's home (``readsHome(_:)``), else
    /// ``approvalsAppMinVersion`` when any action is an `approval` or a Device Event sets `ignore_flow_writes: true`,
    /// else ``capabilitySetV2AppMinVersion`` when a Device Event or Device Action names a capability set v2 slug, else
    /// ``exportedAppMinVersion``.
    public static func appMinVersion(for flows: [Flow]) -> String {
        if flows.contains(where: { flow in flow.actions.contains { $0.type == .runCommand } }) {
            return runCommandAppMinVersion
        }
        if flows.contains(where: { readsHome($0) }) {
            return multiHomeAppMinVersion
        }
        let usesV2 = flows.contains { flow in
            flow.actions.contains { action in
                guard action.type == .deviceEvent || action.type == .deviceAction,
                      let slug = action.config["capability"]?.stringValue else { return false }
                return capabilitySetV2Slugs.contains(slug)
            }
        }
        let usesApprovals = flows.contains { flow in
            flow.actions.contains { action in
                action.type == .approval
                    || (action.type == .deviceEvent && action.config["ignore_flow_writes"] == .bool(true))
            }
        }
        if usesApprovals {
            return approvalsAppMinVersion
        }
        return usesV2 ? capabilitySetV2AppMinVersion : exportedAppMinVersion
    }

    /// Whether a template in `flow`'s configs reads `flow.home`, `flow.home_id` or `trigger.device.home` (ADR 0041
    /// §5). A config string that does not parse is skipped: validation reports it, and it cannot render a home.
    public static func readsHome(_ flow: Flow) -> Bool {
        flow.actions.contains { action in templateStrings(in: .object(action.config)).contains { readsHome($0) } }
    }

    /// Whether the template `source` reads one of the home paths.
    static func readsHome(_ source: String) -> Bool {
        guard Template.containsExpression(source), let program = try? Template.parse(source) else { return false }
        return Template.references(in: program).contains { reference in
            switch (reference.root, reference.path.first, reference.path.dropFirst().first) {
            case ("flow", .key("home")?, _), ("flow", .key("home_id")?, _): true
            case ("trigger", .key("device")?, .key("home")?): true
            default: false
            }
        }
    }

    /// Every string in `value` that contains `{{`, depth first.
    private static func templateStrings(in value: JSONValue) -> [String] {
        switch value {
        case let .string(text): Template.containsExpression(text) ? [text] : []
        case let .array(items): items.flatMap(templateStrings)
        case let .object(members): members.values.flatMap(templateStrings)
        default: []
        }
    }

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

// MARK: - App versions

public extension FlowFormat {
    /// A `MAJOR.MINOR.PATCH` version as numbers (`"0.2"` is `0.2.0`); `nil` when `text` is not one. A pre-release or
    /// build suffix (`-beta`, `+5`) is ignored. One to three non-negative integer components.
    static func appVersion(_ text: String) -> [Int]? {
        let core = text.trimmingCharacters(in: .whitespaces)
            .split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)[0]
        let parts = core.split(separator: ".", omittingEmptySubsequences: false)
        guard (1 ... 3).contains(parts.count) else { return nil }
        var numbers: [Int] = []
        for part in parts {
            guard !part.isEmpty, part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber), let number = Int(part) else {
                return nil
            }
            numbers.append(number)
        }
        return numbers + Array(repeating: 0, count: 3 - numbers.count)
    }

    /// A version from a document, safe to show: the parsed `MAJOR.MINOR.PATCH` (`"9.0.0-<50 KB>"` is `"9.0.0"`), else
    /// at most 16 characters of `text` with control characters dropped. Never echoes an unbounded document string.
    static func displayAppVersion(_ text: String) -> String {
        if let numbers = appVersion(text) {
            return numbers.map(String.init).joined(separator: ".")
        }
        let printable = text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        return String(String.UnicodeScalarView(printable.prefix(16)))
    }

    /// Whether an app at `appVersion` may import a document requiring `required`. An unparsable version on either
    /// side is accepted: the document's other checks still run, and a capability the app does not know fails at run
    /// time as it did before `app_min_version` was read (the safe side for documents written by hand).
    static func appVersion(_ appVersion: String, satisfies required: String) -> Bool {
        guard let app = Self.appVersion(appVersion), let needed = Self.appVersion(required) else { return true }
        return !app.lexicographicallyPrecedes(needed)
    }
}
