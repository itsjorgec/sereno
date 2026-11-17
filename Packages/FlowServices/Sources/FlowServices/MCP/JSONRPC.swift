// JSONRPC — the JSON-RPC 2.0 envelope the MCP server reads and writes (ADR 0039 §2 check 6), over `JSONValue`.

import FlowEngine
import Foundation

/// A JSON-RPC 2.0 error object (`code`, `message`).
struct JSONRPCError: Error, Sendable, Hashable {
    static let parseError = -32700
    static let invalidRequest = -32600
    static let methodNotFound = -32601
    static let invalidParams = -32602
    static let internalError = -32603

    var code: Int
    var message: String

    static func parse(_ message: String = "Parse error: the body is not JSON.") -> JSONRPCError {
        JSONRPCError(code: parseError, message: message)
    }

    static func invalid(_ message: String) -> JSONRPCError {
        JSONRPCError(code: invalidRequest, message: message)
    }

    static func unknownMethod(_ method: String) -> JSONRPCError {
        JSONRPCError(code: methodNotFound, message: "Method not found: \(method)")
    }

    static func params(_ message: String) -> JSONRPCError {
        JSONRPCError(code: invalidParams, message: message)
    }

    var json: JSONValue {
        ["code": .number(Double(code)), "message": .string(message)]
    }
}

/// One decoded JSON-RPC 2.0 message from the client.
enum JSONRPCMessage: Sendable, Hashable {
    /// A request: it carries an `id` (string or number) and expects one response.
    case request(id: JSONValue, method: String, params: JSONValue?)
    /// A notification (`method`, no `id`) or a response from the client (`result` / `error`): answered `202`.
    case notification

    /// Decodes `body` as one JSON-RPC 2.0 message: not JSON is `-32700`; a batch (array), a non-object, a wrong
    /// `jsonrpc`, a missing or non-string `method`, or an `id` that is neither a string nor a number is `-32600`.
    static func decode(_ body: Data) throws(JSONRPCError) -> JSONRPCMessage {
        let value: JSONValue
        do {
            value = try JSONDecoder().decode(JSONValue.self, from: body)
        } catch {
            throw .parse()
        }
        if case .array = value {
            throw .invalid("Invalid request: batches are not supported.")
        }
        guard case let .object(members) = value else { throw .invalid("Invalid request: not a JSON object.") }
        guard members["jsonrpc"] == .string("2.0") else { throw .invalid("Invalid request: jsonrpc must be \"2.0\".") }
        guard let method = members["method"] else {
            // A client's response to a server request (this server never sends one): accepted and ignored.
            if members["id"] != nil, members["result"] != nil || members["error"] != nil {
                return .notification
            }
            throw .invalid("Invalid request: method is missing.")
        }
        guard case let .string(name) = method else { throw .invalid("Invalid request: method must be a string.") }
        guard let id = members["id"] else { return .notification }
        switch id {
        case .string, .number: return .request(id: id, method: name, params: members["params"])
        default: throw .invalid("Invalid request: id must be a string or a number.")
        }
    }

    /// The success envelope `{ "jsonrpc": "2.0", "id": id, "result": result }`.
    static func response(id: JSONValue, result: JSONValue) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "result": result]
    }

    /// The error envelope `{ "jsonrpc": "2.0", "id": id, "error": { code, message } }`; `id` is `null` when the
    /// request could not be read.
    static func response(id: JSONValue, error: JSONRPCError) -> JSONValue {
        ["jsonrpc": "2.0", "id": id, "error": error.json]
    }
}
