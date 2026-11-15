// HTTPResponseWriter — the bytes the Webhook listener answers with (PRD §7.1 T3, ADR 0020, ADR 0026 §3).

import FlowEngine
import Foundation

/// The status codes the Webhook listener answers with (ADR 0020, ADR 0026 §3).
struct HTTPStatus: Sendable, Hashable, CustomStringConvertible {
    var code: Int
    var reason: String

    static let ok = HTTPStatus(code: 200, reason: "OK")
    static let accepted = HTTPStatus(code: 202, reason: "Accepted")
    static let badRequest = HTTPStatus(code: 400, reason: "Bad Request")
    static let unauthorized = HTTPStatus(code: 401, reason: "Unauthorized")
    static let notFound = HTTPStatus(code: 404, reason: "Not Found")
    static let methodNotAllowed = HTTPStatus(code: 405, reason: "Method Not Allowed")
    static let contentTooLarge = HTTPStatus(code: 413, reason: "Content Too Large")
    static let tooManyRequests = HTTPStatus(code: 429, reason: "Too Many Requests")
    static let headerFieldsTooLarge = HTTPStatus(code: 431, reason: "Request Header Fields Too Large")
    static let internalServerError = HTTPStatus(code: 500, reason: "Internal Server Error")
    static let notImplemented = HTTPStatus(code: 501, reason: "Not Implemented")
    static let gatewayTimeout = HTTPStatus(code: 504, reason: "Gateway Timeout")

    var description: String {
        "\(code)"
    }
}

/// One response: a status, extra header fields and a body. Every response closes the connection
/// (one request per connection, ADR 0026 §3).
struct HTTPResponse: Sendable, Hashable {
    var status: HTTPStatus
    /// Extra fields beyond `Content-Type`, `Content-Length` and `Connection` (e.g. `Allow` on a `405`).
    var headers: [HTTPHeaderField]
    var body: Data

    init(status: HTTPStatus, headers: [HTTPHeaderField] = [], body: Data = Data()) {
        self.status = status
        self.headers = headers
        self.body = body
    }

    /// A response whose body is `json`, serialized with sorted keys.
    init(status: HTTPStatus, json: JSONValue, headers: [HTTPHeaderField] = []) {
        self.init(status: status, headers: headers, body: HTTPResponseWriter.encode(json))
    }
}

/// Serializes an ``HTTPResponse`` as HTTP/1.1 bytes (ADR 0026 §3). No `Server` or `Date` banner is ever written
/// (ADR 0026 "Hardening (2026-11-15)").
enum HTTPResponseWriter {
    /// The response bytes: status line, `Content-Type` (only with a body), `Content-Length`, `Connection: close`,
    /// the extra fields, a blank line, then the body — omitted for `HEAD`, whose `Content-Length` still
    /// describes it (RFC 9110 §9.3.2).
    static func bytes(for response: HTTPResponse, omitBody: Bool = false) -> Data {
        var head = "HTTP/1.1 \(response.status.code) \(response.status.reason)\r\n"
        if !response.body.isEmpty {
            head += "Content-Type: application/json; charset=utf-8\r\n"
        }
        head += "Content-Length: \(response.body.count)\r\n"
        head += "Connection: close\r\n"
        for field in response.headers {
            head += "\(field.name): \(field.value)\r\n"
        }
        head += "\r\n"
        var data = Data(head.utf8)
        if !omitBody {
            data.append(response.body)
        }
        return data
    }

    /// `value` as compact JSON with sorted keys; `{}` if it cannot be encoded.
    static func encode(_ value: JSONValue) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(value)) ?? Data("{}".utf8)
    }
}
