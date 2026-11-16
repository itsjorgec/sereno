// CapabilityAliasesValidator — structural and semantic checks of a `sereno.capability_aliases` document (ADR 0037 §6):
// UUID shape, the name rules of §1, Kind and Treat-as agreement of §2, `treat_as` one of the 49 standard slugs.
import FlowEngine
import Foundation

/// One finding about an aliases document.
public struct CapabilityAliasesIssue: Sendable, Hashable {
    public enum Severity: String, Sendable, Hashable {
        case error
        case warning
    }

    public var severity: Severity
    /// `format`, `format_version`, `aliases[<n>].<field>` or `document`.
    public var path: String
    public var message: String

    public init(severity: Severity, path: String, message: String) {
        self.severity = severity
        self.path = path
        self.message = message
    }
}

/// The outcome of ``CapabilityAliasesValidator/validate(data:)``.
public struct CapabilityAliasesValidation: Sendable, Hashable {
    public var issues: [CapabilityAliasesIssue]
    /// The decoded document, when the bytes decoded (errors may still be present).
    public var document: CapabilityAliasesDocument?

    public var errors: [CapabilityAliasesIssue] {
        issues.filter { $0.severity == .error }
    }

    public var isValid: Bool {
        errors.isEmpty
    }

    public init(issues: [CapabilityAliasesIssue] = [], document: CapabilityAliasesDocument? = nil) {
        self.issues = issues
        self.document = document
    }
}

/// The 49 standard capabilities as far as an alias cares: slug, display name and whether a Toggle or a Number alias
/// may be treated as it. Mirrors `DeviceKit.Capability` (`stringValue`, `displayName`, `valueKind`) by hand because
/// FlowFormat imports only FlowEngine; a DeviceKit test cannot see this file, so a change to the standard set changes
/// both (ADR 0034).
enum StandardCapabilityTable {
    enum Shape: Equatable {
        case boolean
        /// A number reading or control with its stored unit.
        case number(unit: String)
        /// Enumerations, objects and events: nothing an alias can be treated as.
        case other
    }

    struct Entry {
        var slug: String
        var displayName: String
        var shape: Shape
    }

    static let entries: [Entry] = [
        .init(slug: "on_off", displayName: "On / off", shape: .boolean),
        .init(slug: "brightness", displayName: "Brightness", shape: .number(unit: "%")),
        .init(slug: "color_temperature", displayName: "Color temperature", shape: .number(unit: "K")),
        .init(slug: "color_hsb", displayName: "Color", shape: .other),
        .init(slug: "temperature", displayName: "Temperature", shape: .number(unit: "°C")),
        .init(slug: "humidity", displayName: "Humidity", shape: .number(unit: "%")),
        .init(slug: "motion", displayName: "Motion", shape: .boolean),
        .init(slug: "contact", displayName: "Contact", shape: .other),
        .init(slug: "occupancy", displayName: "Occupancy", shape: .boolean),
        .init(slug: "lock", displayName: "Lock", shape: .other),
        .init(slug: "target_position", displayName: "Target position", shape: .other),
        .init(slug: "current_position", displayName: "Current position", shape: .other),
        .init(slug: "battery", displayName: "Battery", shape: .number(unit: "%")),
        .init(slug: "power_state", displayName: "Power state", shape: .other),
        .init(slug: "air_quality", displayName: "Air quality", shape: .other),
        .init(slug: "co2", displayName: "CO₂", shape: .number(unit: "ppm")),
        .init(slug: "light_level", displayName: "Light level", shape: .number(unit: "lux")),
        .init(slug: "leak", displayName: "Leak", shape: .boolean),
        .init(slug: "smoke", displayName: "Smoke", shape: .boolean),
        .init(slug: "button", displayName: "Button", shape: .other),
        .init(slug: "fan_speed", displayName: "Fan speed", shape: .number(unit: "%")),
        .init(slug: "fan_direction", displayName: "Fan direction", shape: .other),
        .init(slug: "oscillate", displayName: "Oscillate", shape: .boolean),
        .init(slug: "fan_mode", displayName: "Fan mode", shape: .other),
        .init(slug: "target_temperature", displayName: "Target temperature", shape: .number(unit: "°C")),
        .init(slug: "thermostat_mode", displayName: "Thermostat mode", shape: .other),
        .init(slug: "thermostat_state", displayName: "Thermostat state", shape: .other),
        .init(slug: "heating_threshold", displayName: "Heating threshold", shape: .number(unit: "°C")),
        .init(slug: "cooling_threshold", displayName: "Cooling threshold", shape: .number(unit: "°C")),
        .init(slug: "target_humidity", displayName: "Target humidity", shape: .number(unit: "%")),
        .init(slug: "humidifier_threshold", displayName: "Humidifier threshold", shape: .number(unit: "%")),
        .init(slug: "dehumidifier_threshold", displayName: "Dehumidifier threshold", shape: .number(unit: "%")),
        .init(slug: "humidifier_mode", displayName: "Humidifier mode", shape: .other),
        .init(slug: "humidifier_state", displayName: "Humidifier state", shape: .other),
        .init(slug: "position", displayName: "Position", shape: .number(unit: "%")),
        .init(slug: "percent_open", displayName: "Percent open", shape: .number(unit: "%")),
        .init(slug: "position_state", displayName: "Position state", shape: .other),
        .init(slug: "obstruction_detected", displayName: "Obstruction detected", shape: .boolean),
        .init(slug: "security_system", displayName: "Security system", shape: .other),
        .init(slug: "carbon_monoxide", displayName: "Carbon monoxide", shape: .boolean),
        .init(slug: "carbon_monoxide_level", displayName: "Carbon monoxide level", shape: .number(unit: "ppm")),
        .init(slug: "co2_detected", displayName: "CO₂ detected", shape: .boolean),
        .init(slug: "tampered", displayName: "Tampered", shape: .boolean),
        .init(slug: "fault", displayName: "Fault", shape: .boolean),
        .init(slug: "low_battery", displayName: "Low battery", shape: .boolean),
        .init(slug: "in_use", displayName: "In use", shape: .boolean),
        .init(slug: "pm2_5", displayName: "PM2.5", shape: .number(unit: "µg/m³")),
        .init(slug: "pm10", displayName: "PM10", shape: .number(unit: "µg/m³")),
        .init(slug: "voc", displayName: "VOC", shape: .number(unit: "µg/m³")),
    ]

    static func entry(slug: String) -> Entry? {
        entries.first { $0.slug == slug }
    }
}

public enum CapabilityAliasesValidator {
    /// The longest alias name, in characters (ADR 0037 §1).
    public static let maxNameLength = 64
    /// The longest unit, in characters (ADR 0037 §1).
    public static let maxUnitLength = 8
    /// The longest list label (an empty one is allowed), the longest raw list key, the most rows in a list and the
    /// most aliases in a document; DeviceKit's `CapabilityAlias.problems` enforces the same numbers.
    public static let maxLabelLength = 64
    public static let maxRawLength = 64
    public static let maxListValues = 256
    public static let maxAliases = 1000

    /// The 49 standard capability slugs a `treat_as` may name.
    public static var standardSlugs: [String] {
        StandardCapabilityTable.entries.map(\.slug)
    }

    public static func validate(data: Data) -> CapabilityAliasesValidation {
        let document: CapabilityAliasesDocument
        do {
            document = try CapabilityAliasesDocument.decode(data)
        } catch let error as CapabilityAliasesDocumentError {
            let path = switch error {
            case .wrongFormat: "format"
            case .unsupportedVersion: "format_version"
            case let .unknownKey(path): path
            case .malformedJSON: "document"
            }
            let issue = CapabilityAliasesIssue(severity: .error, path: path, message: error.description)
            // Every unknown key is reported, not just the first.
            if case .unknownKey = error, let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                let all = CapabilityAliasesDocument.unknownKeys(in: root).map {
                    CapabilityAliasesIssue(severity: .error, path: $0, message: "Unknown key \"\($0)\".")
                }
                return CapabilityAliasesValidation(issues: all)
            }
            return CapabilityAliasesValidation(issues: [issue])
        } catch {
            return CapabilityAliasesValidation(issues: [
                .init(severity: .error, path: "document", message: String(describing: error)),
            ])
        }
        return CapabilityAliasesValidation(issues: issues(in: document), document: document)
    }

    /// Every rule violation in `document`; used by the app before saving an import as well.
    public static func issues(in document: CapabilityAliasesDocument) -> [CapabilityAliasesIssue] {
        var issues: [CapabilityAliasesIssue] = []
        var seenIDs: Set<String> = []
        var seenNames: [String: Int] = [:]
        if document.aliases.count > maxAliases {
            issues.append(.init(
                severity: .error, path: "aliases", message: "A document holds at most \(maxAliases) aliases."
            ))
        }
        // Name comparisons differ on purpose: Unicode case-insensitive in DeviceKit, `lowercased()` here, ASCII
        // `COLLATE NOCASE` in SQLite.
        for (index, alias) in document.aliases.enumerated() {
            let path = "aliases[\(index)]"
            func error(_ field: String, _ message: String) {
                issues.append(.init(severity: .error, path: "\(path).\(field)", message: message))
            }
            if UUID(uuidString: alias.characteristic) == nil {
                error("characteristic", "\"\(alias.characteristic)\" is not a characteristic type UUID.")
            } else if !seenIDs.insert(alias.characteristic).inserted {
                error("characteristic", "\"\(alias.characteristic)\" appears more than once.")
            }
            let name = alias.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty || name.count > maxNameLength {
                error("name", "A name is 1 to \(maxNameLength) characters.")
            } else {
                if let first = seenNames[name.lowercased()] {
                    error("name", "\"\(name)\" is already used by aliases[\(first)]; names are unique ignoring case.")
                } else {
                    seenNames[name.lowercased()] = index
                }
                if let clash = StandardCapabilityTable.entries.first(where: {
                    $0.displayName.lowercased() == name.lowercased()
                }), clash.slug != alias.treatAs {
                    error(
                        "name",
                        "\"\(name)\" is the name of the standard capability \(clash.slug); "
                            + "use another name, or treat the alias as \(clash.slug)."
                    )
                }
            }
            if let unit = alias.unit?.trimmingCharacters(in: .whitespacesAndNewlines), unit.count > maxUnitLength {
                error("unit", "A unit is at most \(maxUnitLength) characters.")
            }
            issues += kindIssues(alias.kind, path: "\(path).kind")
            issues += treatAsIssues(alias, path: "\(path).treat_as")
        }
        return issues
    }

    private static func kindIssues(_ kind: CapabilityAliasesDocument.Kind, path: String) -> [CapabilityAliasesIssue] {
        func error(_ message: String) -> [CapabilityAliasesIssue] {
            [.init(severity: .error, path: path, message: message)]
        }
        switch kind {
        case .toggle, .text:
            return []
        case let .number(min, max, step):
            if let min, let max, min > max {
                return error("number min must not be above max.")
            }
            if let step, !(step > 0) {
                return error("number step must be above 0.")
            }
            return []
        case let .list(map):
            if map.isEmpty {
                return error("A list needs at least one value.")
            }
            var found: [CapabilityAliasesIssue] = []
            if map.count > maxListValues {
                found += error("A list holds at most \(maxListValues) values.")
            }
            if map.keys.contains(where: { $0.trimmingCharacters(in: .whitespacesAndNewlines).count > maxRawLength }) {
                found += error("List raw values are at most \(maxRawLength) characters.")
            }
            if map.values.contains(where: {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).count > maxLabelLength
            }) {
                found += error("List labels are at most \(maxLabelLength) characters (empty is allowed).")
            }
            return found
        }
    }

    private static func treatAsIssues(_ alias: CapabilityAliasesDocument.Alias, path: String)
        -> [CapabilityAliasesIssue]
    {
        guard let slug = alias.treatAs else { return [] }
        func error(_ message: String) -> [CapabilityAliasesIssue] {
            [.init(severity: .error, path: path, message: message)]
        }
        guard let entry = StandardCapabilityTable.entry(slug: slug) else {
            return error("\"\(slug)\" is not one of the standard capabilities.")
        }
        switch (alias.kind, entry.shape) {
        case (.toggle, .boolean):
            return []
        case let (.number, .number(unit)):
            return alias.unit == unit
                ? [] : error("\(slug) reads in \"\(unit)\"; a number alias treated as it must use the same unit.")
        case (.list, _):
            return error("A list alias cannot be treated as a standard capability.")
        case (.text, _):
            return error("A text alias cannot be treated as a standard capability.")
        default:
            return error("A \(alias.kind.name) alias cannot be treated as \(slug).")
        }
    }
}
