// CapabilityAliasesDocument — the owner's names for vendor characteristics as a `sereno.capability_aliases` JSON file
// (ADR 0037 §6).
//
// `{ format, format_version, aliases: [ { characteristic, name, unit?, kind, treat_as, writable, hidden } ] }`.
// The document carries characteristic type UUIDs and the owner's own labels, nothing else: no device ids, no device
// names, no values. `writable` is always written `false` and ignored on read, so a shared file can never make a write
// possible on its own (ADR 0037 §3, pin 15); the type has no stored `writable` for that reason.
import FlowEngine
import Foundation

/// A set of capability aliases in the shared export envelope. Encoded like every document: pretty, sorted keys,
/// trailing newline, so the same aliases always encode to the same bytes.
public struct CapabilityAliasesDocument: Sendable, Hashable, Codable {
    /// `format` of every aliases export.
    public static let formatIdentifier = "sereno.capability_aliases"
    /// `format_version` this build writes; readers accept `1...formatVersion`.
    public static let formatVersion = 1

    /// What an alias's value is (ADR 0037 §1). Encoded as an object with exactly one key naming the kind.
    public enum Kind: Sendable, Hashable {
        case toggle
        case number(min: Double?, max: Double?, step: Double?)
        case text
        /// Raw value (as text, "1") to the label shown for it. JSON objects carry no order, so the display order is
        /// the raw values sorted numerically when all parse as numbers, else as text (``orderedList``).
        case list([String: String])

        /// The spelling of the kind in the document: `toggle`, `number`, `text` or `list`.
        public var name: String {
            switch self {
            case .toggle: "toggle"
            case .number: "number"
            case .text: "text"
            case .list: "list"
            }
        }

        /// A list kind's entries in display order; empty for any other kind.
        public var orderedList: [(raw: String, label: String)] {
            guard case let .list(map) = self else { return [] }
            let numeric = map.keys.allSatisfy { Double($0) != nil }
            let keys = map.keys.sorted { lhs, rhs in
                if numeric, let left = Double(lhs), let right = Double(rhs), left != right {
                    return left < right
                }
                return lhs < rhs
            }
            return keys.map { ($0, map[$0] ?? "") }
        }
    }

    /// One named characteristic.
    public struct Alias: Sendable, Hashable {
        /// The characteristic type UUID, upper-cased canonical form (the text inside `custom(…)`).
        public var characteristic: String
        public var name: String
        /// Display unit, up to 8 characters.
        public var unit: String?
        public var kind: Kind
        /// A standard capability slug the alias is treated as, or `nil`.
        public var treatAs: String?
        public var hidden: Bool

        public init(
            characteristic: String,
            name: String,
            unit: String? = nil,
            kind: Kind,
            treatAs: String? = nil,
            hidden: Bool = false
        ) {
            self.characteristic = characteristic
            self.name = name
            self.unit = unit
            self.kind = kind
            self.treatAs = treatAs
            self.hidden = hidden
        }
    }

    /// Must equal ``formatIdentifier``; checked by ``decode(_:)``.
    public var format: String
    /// Checked by ``decode(_:)``.
    public var formatVersion: Int
    public var aliases: [Alias]

    public init(
        format: String = CapabilityAliasesDocument.formatIdentifier,
        formatVersion: Int = CapabilityAliasesDocument.formatVersion,
        aliases: [Alias]
    ) {
        self.format = format
        self.formatVersion = formatVersion
        self.aliases = aliases
    }

    enum CodingKeys: String, CodingKey {
        case format
        case formatVersion = "format_version"
        case aliases
    }
}

// MARK: - Alias coding

extension CapabilityAliasesDocument.Alias: Codable {
    enum CodingKeys: String, CodingKey {
        case characteristic, name, unit, kind
        case treatAs = "treat_as"
        case writable, hidden
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        characteristic = try container.decode(String.self, forKey: .characteristic).uppercased()
        name = try container.decode(String.self, forKey: .name)
        unit = try container.decodeIfPresent(String.self, forKey: .unit)
        kind = try container.decode(CapabilityAliasesDocument.Kind.self, forKey: .kind)
        treatAs = try container.decodeIfPresent(String.self, forKey: .treatAs)
        // `writable` is read and dropped: a document never turns a write on (ADR 0037 §3).
        _ = try container.decodeIfPresent(Bool.self, forKey: .writable)
        hidden = try container.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(characteristic, forKey: .characteristic)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(unit, forKey: .unit)
        try container.encode(kind, forKey: .kind)
        if let treatAs {
            try container.encode(treatAs, forKey: .treatAs)
        } else {
            try container.encodeNil(forKey: .treatAs)
        }
        try container.encode(false, forKey: .writable)
        try container.encode(hidden, forKey: .hidden)
    }
}

extension CapabilityAliasesDocument.Kind: Codable {
    private struct AnyKey: CodingKey {
        var stringValue: String
        var intValue: Int? {
            nil
        }

        init(_ string: String) {
            stringValue = string
        }

        init?(stringValue: String) {
            self.stringValue = stringValue
        }

        init?(intValue _: Int) {
            nil
        }
    }

    private enum NumberKeys: String, CodingKey {
        case min, max, step
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: AnyKey.self)
        guard container.allKeys.count == 1, let key = container.allKeys.first else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "kind must be an object with exactly one key: toggle, number, text or list."
            ))
        }
        switch key.stringValue {
        case "toggle":
            self = .toggle
        case "text":
            self = .text
        case "number":
            let inner = try container.nestedContainer(keyedBy: NumberKeys.self, forKey: key)
            self = try .number(
                min: inner.decodeIfPresent(Double.self, forKey: .min),
                max: inner.decodeIfPresent(Double.self, forKey: .max),
                step: inner.decodeIfPresent(Double.self, forKey: .step)
            )
        case "list":
            self = try .list(container.decode([String: String].self, forKey: key))
        default:
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "Unknown kind \"\(key.stringValue)\"; use toggle, number, text or list."
            ))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: AnyKey.self)
        let key = AnyKey(name)
        switch self {
        case .toggle, .text:
            _ = container.nestedContainer(keyedBy: NumberKeys.self, forKey: key)
        case let .number(min, max, step):
            var inner = container.nestedContainer(keyedBy: NumberKeys.self, forKey: key)
            try inner.encodeIfPresent(min, forKey: .min)
            try inner.encodeIfPresent(max, forKey: .max)
            try inner.encodeIfPresent(step, forKey: .step)
        case let .list(map):
            try container.encode(map, forKey: key)
        }
    }
}

// MARK: - Codec

/// What can go wrong reading an aliases document. Mirrors `DashboardDocumentError`, plus the strict-keys refusal.
public enum CapabilityAliasesDocumentError: Error, Sendable, Hashable, CustomStringConvertible {
    case wrongFormat(found: String)
    case unsupportedVersion(found: Int)
    case unknownKey(path: String)
    case malformedJSON(String)

    public var description: String {
        switch self {
        case let .wrongFormat(found):
            "Expected \"format\": \"\(CapabilityAliasesDocument.formatIdentifier)\", found \"\(found)\"."
        case let .unsupportedVersion(found):
            "Unsupported capability aliases format_version \(found); "
                + "this build reads versions 1...\(CapabilityAliasesDocument.formatVersion)."
        case let .unknownKey(path):
            "Unknown key \"\(path)\"."
        case let .malformedJSON(message):
            "Malformed capability aliases document: \(message)"
        }
    }
}

public extension CapabilityAliasesDocument {
    /// Decodes an aliases document and checks its envelope: `.wrongFormat`, `.unsupportedVersion` (before the body),
    /// `.unknownKey` for any key the format does not define, `.malformedJSON` for anything else. `writable` is
    /// accepted and dropped.
    static func decode(_ data: Data) throws -> CapabilityAliasesDocument {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw CapabilityAliasesDocumentError.malformedJSON("The file is not a JSON object.")
        }
        let format = root["format"] as? String ?? "(missing)"
        guard format == formatIdentifier else { throw CapabilityAliasesDocumentError.wrongFormat(found: format) }
        guard let version = root["format_version"] as? Int, (1 ... formatVersion).contains(version) else {
            let found = (root["format_version"] as? Int) ?? 0
            throw CapabilityAliasesDocumentError.unsupportedVersion(found: found)
        }
        if let path = firstUnknownKey(in: root) {
            throw CapabilityAliasesDocumentError.unknownKey(path: path)
        }
        do {
            return try JSONCoding.decoder.decode(CapabilityAliasesDocument.self, from: data)
        } catch {
            throw CapabilityAliasesDocumentError.malformedJSON(String(describing: error))
        }
    }

    /// Pretty, sorted-key JSON with a trailing newline (like `BackupDocument.encode`).
    static func encode(_ document: CapabilityAliasesDocument) throws -> Data {
        var data = try JSONCoding.encoder.encode(document)
        data.append(UInt8(ascii: "\n"))
        return data
    }

    /// The first key (as a path such as `aliases[0].kind.number.mean`) the format does not define, if any.
    static func firstUnknownKey(in root: [String: Any]) -> String? {
        unknownKeys(in: root).first
    }

    /// Every unknown key, in document order of the arrays and sorted within an object.
    static func unknownKeys(in root: [String: Any]) -> [String] {
        var found = root.keys.filter { !["format", "format_version", "aliases"].contains($0) }.sorted()
        let aliases = root["aliases"] as? [Any] ?? []
        for (index, entry) in aliases.enumerated() {
            guard let alias = entry as? [String: Any] else { continue }
            let prefix = "aliases[\(index)]."
            found += alias.keys.filter { !aliasKeys.contains($0) }.sorted().map { prefix + $0 }
            guard let kind = alias["kind"] as? [String: Any] else { continue }
            found += kind.keys.filter { !kindKeys.contains($0) }.sorted().map { prefix + "kind." + $0 }
            let inner: [(String, Set<String>)] = [("number", ["min", "max", "step"]), ("toggle", []), ("text", [])]
            for (name, allowed) in inner {
                guard let object = kind[name] as? [String: Any] else { continue }
                found += object.keys.filter { !allowed.contains($0) }.sorted().map { prefix + "kind.\(name)." + $0 }
            }
        }
        return found
    }

    private static let aliasKeys: Set = ["characteristic", "name", "unit", "kind", "treat_as", "writable", "hidden"]
    private static let kindKeys: Set = ["toggle", "number", "text", "list"]
}
