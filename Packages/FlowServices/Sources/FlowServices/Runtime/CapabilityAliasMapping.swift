// CapabilityAliasMapping — the one place that converts a custom capability alias between its three shapes (ADR 0037
// §5 to §7): FlowStore's `CapabilityAliasRecord` (plain strings, `list_values` JSON text), DeviceKit's
// `CapabilityAlias` (the model the hub applies) and FlowFormat's `CapabilityAliasesDocument.Alias` (the shared file
// and the backup). FlowStore and FlowFormat cannot see DeviceKit, so FlowServices owns the conversions.
//
// List order: a JSON object carries no order, so the display order everywhere is
// `CapabilityAliasesDocument.Kind.orderedList` (numeric when every raw value parses as a number, else text).
// DeviceKit's `[CapabilityAlias.ListValue]` is an ordered array that could hold any order; every conversion here
// normalises it to that order, and `list_values` is written in it, so the hub, the store and the document agree.

import DeviceKit
import FlowEngine
import FlowFormat
import FlowStore
import Foundation

/// Why a stored or shared alias could not be turned into DeviceKit's model. Names the field, never the owner's text.
public enum CapabilityAliasMappingError: Error, Sendable, Hashable, CustomStringConvertible {
    /// `treat_as` is not one of the 49 standard slugs.
    case treatAsNotStandard(characteristic: String)
    /// `list_values` is missing or is not a JSON object of strings.
    case listValuesUnreadable(characteristic: String)

    public var description: String {
        switch self {
        case let .treatAsNotStandard(characteristic):
            "The custom capability \(characteristic) is treated as something that is not a standard capability."
        case let .listValuesUnreadable(characteristic):
            "The values of the custom capability \(characteristic) could not be read."
        }
    }
}

enum CapabilityAliasMapping {
    // MARK: - Record ↔ alias

    /// The stored row as DeviceKit's alias.
    /// - Throws: ``CapabilityAliasMappingError``.
    static func alias(from record: CapabilityAliasRecord) throws -> CapabilityAlias {
        let characteristic = CapabilityAlias.canonical(record.characteristic)
        let kind: CapabilityAlias.Kind = switch record.kind {
        case .toggle: .toggle
        case .text: .text
        case .number: .number(min: record.numberMin, max: record.numberMax, step: record.numberStep)
        case .list: try .list(listValues(fromJSON: record.listValues, characteristic: characteristic))
        }
        return try CapabilityAlias(
            characteristic: characteristic,
            name: record.name,
            unit: record.unit,
            kind: kind,
            treatAs: treatAs(record.treatAs, characteristic: characteristic),
            writable: record.writable,
            hidden: record.hidden
        )
    }

    /// DeviceKit's alias as a row to store, stamped `createdAt` / `updatedAt`.
    static func record(from alias: CapabilityAlias, createdAt: Date, updatedAt: Date) -> CapabilityAliasRecord {
        var record = CapabilityAliasRecord(
            characteristic: alias.characteristic,
            name: alias.name,
            unit: alias.unit,
            kind: .text,
            treatAs: alias.treatAs?.stringValue,
            writable: alias.writable,
            hidden: alias.hidden,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
        switch alias.kind {
        case .toggle:
            record.kind = .toggle
        case .text:
            record.kind = .text
        case let .number(min, max, step):
            record.kind = .number
            record.numberMin = min
            record.numberMax = max
            record.numberStep = step
        case let .list(values):
            record.kind = .list
            record.listValues = listValuesJSON(ordered(values))
        }
        return record
    }

    // MARK: - Document ↔ alias

    /// A shared or backed-up alias as DeviceKit's alias, **Writable off**: a document never turns a write on
    /// (ADR 0037 §3, §6). The document type has no `writable` to read, and this never reads one.
    /// - Throws: ``CapabilityAliasMappingError/treatAsNotStandard(characteristic:)``.
    static func alias(from entry: CapabilityAliasesDocument.Alias) throws -> CapabilityAlias {
        let characteristic = CapabilityAlias.canonical(entry.characteristic)
        let kind: CapabilityAlias.Kind = switch entry.kind {
        case .toggle: .toggle
        case .text: .text
        case let .number(min, max, step): .number(min: min, max: max, step: step)
        case .list: .list(entry.kind.orderedList.map { CapabilityAlias.ListValue(raw: $0.raw, label: $0.label) })
        }
        return try CapabilityAlias(
            characteristic: characteristic,
            name: entry.name,
            unit: entry.unit,
            kind: kind,
            treatAs: treatAs(entry.treatAs, characteristic: characteristic),
            writable: false,
            hidden: entry.hidden
        )
    }

    /// DeviceKit's alias as a document entry (the document writes `"writable": false` whatever the alias says).
    static func documentAlias(from alias: CapabilityAlias) -> CapabilityAliasesDocument.Alias {
        let kind: CapabilityAliasesDocument.Kind = switch alias.kind {
        case .toggle: .toggle
        case .text: .text
        case let .number(min, max, step): .number(min: min, max: max, step: step)
        case let .list(values):
            .list(Dictionary(values.map { ($0.raw, $0.label) }, uniquingKeysWith: { first, _ in first }))
        }
        return CapabilityAliasesDocument.Alias(
            characteristic: alias.characteristic,
            name: alias.name,
            unit: alias.unit,
            kind: kind,
            treatAs: alias.treatAs?.stringValue,
            hidden: alias.hidden
        )
    }

    // MARK: - Normalisation

    /// `alias` with its list in display order (``ordered(_:)``); any other kind unchanged.
    static func normalized(_ alias: CapabilityAlias) -> CapabilityAlias {
        guard case let .list(values) = alias.kind else { return alias }
        var copy = alias
        copy.kind = .list(ordered(values))
        return copy
    }

    /// `values` in `CapabilityAliasesDocument.Kind.orderedList` order; a repeated raw value keeps its first label.
    static func ordered(_ values: [CapabilityAlias.ListValue]) -> [CapabilityAlias.ListValue] {
        var map: [String: String] = [:]
        for value in values where map[value.raw] == nil {
            map[value.raw] = value.label
        }
        return CapabilityAliasesDocument.Kind.list(map).orderedList.map {
            CapabilityAlias.ListValue(raw: $0.raw, label: $0.label)
        }
    }

    // MARK: - Helpers

    private static func treatAs(_ slug: String?, characteristic: String) throws -> Capability? {
        guard let slug else { return nil }
        guard let capability = Capability(string: slug), !capability.isVendor else {
            throw CapabilityAliasMappingError.treatAsNotStandard(characteristic: characteristic)
        }
        return capability
    }

    /// `list_values` text read as raw → label and put in display order (the stored order is not relied on).
    private static func listValues(
        fromJSON text: String?, characteristic: String
    ) throws -> [CapabilityAlias.ListValue] {
        guard let text, let map = try? JSONDecoder().decode([String: String].self, from: Data(text.utf8)) else {
            throw CapabilityAliasMappingError.listValuesUnreadable(characteristic: characteristic)
        }
        return CapabilityAliasesDocument.Kind.list(map).orderedList.map {
            CapabilityAlias.ListValue(raw: $0.raw, label: $0.label)
        }
    }

    /// A JSON object written by hand so its keys keep `values`' order (`JSONEncoder` sorts or scrambles them).
    static func listValuesJSON(_ values: [CapabilityAlias.ListValue]) -> String {
        let pairs = values.map { "\(jsonString($0.raw)):\(jsonString($0.label))" }
        return "{" + pairs.joined(separator: ",") + "}"
    }

    private static func jsonString(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        // A String always encodes; the fallback is unreachable and would fail `json_valid` rather than store junk.
        return (try? encoder.encode(text)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
    }
}
