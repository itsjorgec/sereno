// JSONValue — the immutable JSON event type that flows between actions (PRD §6, ADR 0003).
//
// Design notes (ADR 0016/0017):
// - A closed enum so every value is `Sendable` and `Hashable` for free under Swift 6.
// - Numbers are `Double`; whole numbers encode without a fractional part so `60` round-trips as `60`.
// - Objects are unordered; encoding sorts keys so exports and snapshots are deterministic.
// - No Foundation dependency in this file; `Codable` conformance is pure Swift.

public enum JSONValue: Sendable, Hashable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])
}

// MARK: - Literals

extension JSONValue: ExpressibleByNilLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral,
    ExpressibleByFloatLiteral, ExpressibleByStringLiteral, ExpressibleByArrayLiteral,
    ExpressibleByDictionaryLiteral
{
    public init(nilLiteral: ()) {
        self = .null
    }

    public init(booleanLiteral value: Bool) {
        self = .bool(value)
    }

    public init(integerLiteral value: Int) {
        self = .number(Double(value))
    }

    public init(floatLiteral value: Double) {
        self = .number(value)
    }

    public init(stringLiteral value: String) {
        self = .string(value)
    }

    public init(arrayLiteral elements: JSONValue...) {
        self = .array(elements)
    }

    public init(dictionaryLiteral elements: (String, JSONValue)...) {
        self = .object(.init(elements, uniquingKeysWith: { _, last in last }))
    }
}

// MARK: - Typed accessors

public extension JSONValue {
    var isNull: Bool {
        if case .null = self {
            true
        } else {
            false
        }
    }

    var boolValue: Bool? {
        if case let .bool(value) = self {
            value
        } else {
            nil
        }
    }

    var doubleValue: Double? {
        if case let .number(value) = self {
            value
        } else {
            nil
        }
    }

    var stringValue: String? {
        if case let .string(value) = self {
            value
        } else {
            nil
        }
    }

    var arrayValue: [JSONValue]? {
        if case let .array(value) = self {
            value
        } else {
            nil
        }
    }

    var objectValue: [String: JSONValue]? {
        if case let .object(value) = self {
            value
        } else {
            nil
        }
    }

    /// The number as an `Int` when it is whole and representable; `nil` otherwise.
    var intValue: Int? {
        guard case let .number(value) = self, value.isFinite, value == value.rounded(),
              value >= Double(Int.min), value <= Double(Int.max) else { return nil }
        return Int(value)
    }

    /// The JSON type name used by the UI type badges and by template error messages (PRD §8, DESIGN §8).
    var typeName: String {
        switch self {
        case .null: "null"
        case .bool: "boolean"
        case .number: "number"
        case .string: "string"
        case .array: "array"
        case .object: "object"
        }
    }

    /// Object member lookup; `nil` for non-objects or missing keys (PRD §8: unknown path → `null`).
    subscript(key: String) -> JSONValue? {
        guard case let .object(members) = self else { return nil }
        return members[key]
    }

    /// Array element lookup; `nil` for non-arrays or out-of-range indices.
    subscript(index: Int) -> JSONValue? {
        guard case let .array(elements) = self, elements.indices.contains(index) else { return nil }
        return elements[index]
    }
}

// MARK: - Structural mapping

public extension JSONValue {
    /// The value with `transform` applied to every string it contains, recursing through arrays and
    /// object members. Object *keys* are left alone: they are config field names, not data.
    ///
    /// Used by slug renames to rewrite `{{ … }}` references inside an action's config (D-12).
    func mappingStrings(_ transform: (String) -> String) -> JSONValue {
        switch self {
        case let .string(value): .string(transform(value))
        case let .array(elements): .array(elements.map { $0.mappingStrings(transform) })
        case let .object(members): .object(members.mapValues { $0.mappingStrings(transform) })
        case .null, .bool, .number: self
        }
    }
}

// MARK: - Codable

extension JSONValue: Codable {
    /// Deepest array/object nesting the decoder accepts; 64 nested levels decode, 65 throw
    /// `DecodingError.dataCorrupted`.
    ///
    /// `parse_json` and (slice 5) HTTP response parsing hand untrusted text to `JSONDecoder`, and a
    /// pathological `[[[[…]]]]` would otherwise overflow the stack in this recursive initializer. This is
    /// the slice-2 security follow-up in docs/PLAN.md ("Open items surfaced in slice 2") and the nesting
    /// cap called for in ADR 0022 §7. Encoding is not capped; `JSONValue` trees built in memory are
    /// bounded by their producers.
    public static let maxDecodingDepth = 64

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else {
            // Containers are the only recursive case. `codingPath.count` is the number of containers
            // already open above this value, so a container at count `maxDecodingDepth` would be nesting
            // level `maxDecodingDepth + 1`. The check sits here, not at the top, so scalars never trip it,
            // and type mismatches are caught narrowly so the depth error is not swallowed.
            guard decoder.codingPath.count < Self.maxDecodingDepth else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "JSON nesting exceeds the maximum depth of \(Self.maxDecodingDepth)"
                )
            }
            do {
                self = try .array(container.decode([JSONValue].self))
            } catch DecodingError.typeMismatch {
                do {
                    self = try .object(container.decode([String: JSONValue].self))
                } catch DecodingError.typeMismatch {
                    throw DecodingError.dataCorruptedError(in: container, debugDescription: "Not a JSON value")
                }
            }
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .number(value):
            if let whole = intValue, Swift.abs(value) < 1e15 {
                try container.encode(whole)
            } else {
                try container.encode(value)
            }
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            // Sorted keys keep exports, snapshots and clipboard JSON deterministic.
            var keyed = encoder.container(keyedBy: StringCodingKey.self)
            for (key, member) in value.sorted(by: { $0.key < $1.key }) {
                try keyed.encode(member, forKey: StringCodingKey(key))
            }
        }
    }
}

struct StringCodingKey: CodingKey {
    let stringValue: String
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

// MARK: - Description

extension JSONValue: CustomStringConvertible {
    /// Compact, deterministic JSON text (no whitespace, sorted keys). Suitable for logs and tests.
    public var description: String {
        switch self {
        case .null: "null"
        case let .bool(value): value ? "true" : "false"
        case let .number(value):
            if let whole = intValue, Swift.abs(value) < 1e15 {
                String(whole)
            } else {
                String(value)
            }
        case let .string(value): JSONValue.quote(value)
        case let .array(value): "[" + value.map(\.description).joined(separator: ",") + "]"
        case let .object(value):
            "{" + value.sorted(by: { $0.key < $1.key })
                .map { JSONValue.quote($0.key) + ":" + $0.value.description }
                .joined(separator: ",") + "}"
        }
    }

    static func quote(_ string: String) -> String {
        var out = "\""
        for scalar in string.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            case _ where scalar.value < 0x20:
                let hex = String(scalar.value, radix: 16, uppercase: false)
                out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default: out.unicodeScalars.append(scalar)
            }
        }
        return out + "\""
    }
}
