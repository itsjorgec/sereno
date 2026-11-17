// MCPTool — one tool of the MCP server: its listing (name, title, description, input schema) and its handler, plus
// the argument reading every tool shares (ADR 0039 §2 `tools/list`, §4).

import FlowEngine
import FlowStore
import Foundation

/// What a tool answers (ADR 0039 §4): `structuredContent` plus one `text` entry with the same JSON serialised
/// compactly, or, for a failure the model can act on, `isError: true` with one text entry naming the cause.
struct MCPToolResult: Sendable, Hashable {
    var structured: JSONValue?
    var text: String
    var isError: Bool

    static func ok(_ structured: JSONValue) -> MCPToolResult {
        MCPToolResult(structured: structured, text: structured.description, isError: false)
    }

    static func error(_ message: String, details: JSONValue? = nil) -> MCPToolResult {
        MCPToolResult(structured: details, text: message, isError: true)
    }

    /// The `tools/call` result object.
    var json: JSONValue {
        var result: [String: JSONValue] = [
            "content": [["type": "text", "text": .string(text)]],
            "isError": .bool(isError),
        ]
        if let structured {
            result["structuredContent"] = structured
        }
        return .object(result)
    }
}

/// A failure a tool reports as `isError` (bad arguments, unknown ids, refused saves).
struct MCPToolFailure: Error, Sendable, Hashable {
    var message: String
    var details: JSONValue?

    init(_ message: String, details: JSONValue? = nil) {
        self.message = message
        self.details = details
    }
}

/// One tool (ADR 0039 §4).
struct MCPTool: Sendable {
    var name: String
    var title: String
    var description: String
    /// JSON Schema 2020-12, `additionalProperties: false`, every property described.
    var inputSchema: JSONValue
    var handler: @Sendable (MCPArguments) async throws(MCPToolFailure) -> JSONValue

    /// The `tools/list` entry.
    var listing: JSONValue {
        [
            "name": .string(name),
            "title": .string(title),
            "description": .string(description),
            "inputSchema": inputSchema,
        ]
    }

    /// Reads `arguments` against the schema's property names and runs the handler; any failure is `isError`.
    func call(_ arguments: JSONValue) async -> MCPToolResult {
        do throws(MCPToolFailure) {
            let allowed = Set(inputSchema["properties"]?.objectValue?.keys.map(\.self) ?? [])
            let parsed = try MCPArguments(arguments, allowed: allowed)
            return try await .ok(handler(parsed))
        } catch {
            return .error(error.message, details: error.details)
        }
    }

    /// An object schema over `properties` (name → schema), with `required` names.
    static func schema(_ properties: [String: JSONValue] = [:], required: [String] = []) -> JSONValue {
        var schema: [String: JSONValue] = [
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "type": "object",
            "properties": .object(properties),
            "additionalProperties": false,
        ]
        if !required.isEmpty {
            schema["required"] = .array(required.map(JSONValue.string))
        }
        return .object(schema)
    }

    /// `{ "type": type, "description": description }` plus `extra`.
    static func property(_ type: String, _ description: String, _ extra: [String: JSONValue] = [:]) -> JSONValue {
        .object(extra.merging(["type": .string(type), "description": .string(description)]) { $1 })
    }

    /// An object of string values: a `device_map` (`{ ref: device_id }`).
    static func stringMap(_ description: String) -> JSONValue {
        property("object", description, ["additionalProperties": ["type": "string"]])
    }
}

/// A tool's arguments, checked against the schema's property names: anything else is `isError`.
struct MCPArguments: Sendable {
    let values: [String: JSONValue]

    init(_ arguments: JSONValue, allowed: Set<String>) throws(MCPToolFailure) {
        guard case let .object(values) = arguments else { throw MCPToolFailure("The arguments must be an object.") }
        if let unknown = values.keys.sorted().first(where: { !allowed.contains($0) }) {
            let known = allowed.isEmpty ? "none" : allowed.sorted().joined(separator: ", ")
            throw MCPToolFailure("Unknown argument \"\(unknown)\"; this tool takes: \(known).")
        }
        self.values = values
    }

    /// The string `key`, `nil` when absent or `null`.
    func string(_ key: String) throws(MCPToolFailure) -> String? {
        switch values[key] {
        case nil, .null?: return nil
        case let .string(text)?: return text
        default: throw MCPToolFailure("\(key) must be a string.")
        }
    }

    /// The whole number `key` clamped into `range`, `fallback` when absent.
    func integer(_ key: String, in range: ClosedRange<Int>, default fallback: Int) throws(MCPToolFailure) -> Int {
        switch values[key] {
        case nil, .null?: return fallback
        case let .number(number)?:
            guard number.rounded() == number, number.isFinite else {
                throw MCPToolFailure("\(key) must be a whole number.")
            }
            return Int(min(max(number, Double(range.lowerBound)), Double(range.upperBound)))
        default: throw MCPToolFailure("\(key) must be a whole number.")
        }
    }

    /// The object `key`, `nil` when absent.
    func object(_ key: String) throws(MCPToolFailure) -> [String: JSONValue]? {
        switch values[key] {
        case nil, .null?: return nil
        case let .object(members)?: return members
        default: throw MCPToolFailure("\(key) must be an object.")
        }
    }

    /// The `{ ref: device_id }` map `key`, `nil` when absent; a key that is not a slug or a value that is not a
    /// string is `isError`.
    func deviceMap(_ key: String) throws(MCPToolFailure) -> [Slug: String]? {
        guard let members = try object(key) else { return nil }
        var map: [Slug: String] = [:]
        for (ref, value) in members {
            guard let slug = Slug(rawValue: ref) else {
                throw MCPToolFailure("\(key): \"\(ref)\" is not a device ref (lowercase letters, digits, _).")
            }
            guard case let .string(id) = value
            else { throw MCPToolFailure("\(key).\(ref) must be a device id string.") }
            map[slug] = id
        }
        return map
    }
}

/// ISO-8601 UTC text as the store keeps it (`2026-11-17T09:30:00.000Z`).
enum MCPTime {
    static func string(_ date: Date?) -> JSONValue {
        date.map { .string(StoreTimestamp.string(from: $0)) } ?? .null
    }
}

extension JSONValue {
    /// `.string(text)` or `.null`.
    static func optional(_ text: String?) -> JSONValue {
        text.map(JSONValue.string) ?? .null
    }

    /// `.number(value)` or `.null`.
    static func optional(_ value: Int?) -> JSONValue {
        value.map { .number(Double($0)) } ?? .null
    }

    /// `value` as JSON through its `Encodable` conformance (ISO-8601 dates), `null` if it cannot be encoded.
    static func encoding(_ value: some Encodable) -> JSONValue {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var container = encoder.singleValueContainer()
            try container.encode(StoreTimestamp.string(from: date))
        }
        guard let data = try? encoder.encode(value) else { return .null }
        return (try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null
    }

    /// Bytes of the compact JSON text.
    var byteCount: Int {
        description.utf8.count
    }
}
