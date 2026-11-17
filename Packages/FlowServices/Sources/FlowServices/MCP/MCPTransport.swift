// MCPTransport — Streamable HTTP for one request (ADR 0039 §1, §2): the six request checks in their order, each
// with its status, then the JSON-RPC envelope. Pure over an `HTTPRequest` value, so every check is a test without
// a socket.

import FlowEngine
import Foundation

extension HTTPStatus {
    static let forbidden = HTTPStatus(code: 403, reason: "Forbidden")
    static let unsupportedMediaType = HTTPStatus(code: 415, reason: "Unsupported Media Type")
}

/// How one request was answered.
struct MCPTransportOutcome: Sendable {
    var response: HTTPResponse
    /// The request failed a check of ADR 0039 §2 (1 to 5): logged as `mcp: refused <status>`.
    var refused: Bool
}

enum MCPTransport {
    /// The one endpoint (ADR 0039 §1).
    static let endpoint = "/mcp"

    /// Runs the checks of ADR 0039 §2 in order, then the method.
    ///
    /// - Parameters:
    ///   - port: the port the listener is bound to; the `Host` header must name it.
    ///   - token: the token in memory now; `nil` refuses every request.
    static func respond(
        to request: HTTPRequest,
        port: UInt16,
        token: String?,
        protocol mcp: MCPProtocol,
        onToolCall: @Sendable (MCPToolCallRecord) async -> Void = { _ in }
    ) async -> MCPTransportOutcome {
        if let refusal = refusal(of: request, port: port, token: token) {
            return MCPTransportOutcome(response: refusal, refused: true)
        }
        let message: JSONRPCMessage
        do throws(JSONRPCError) {
            message = try JSONRPCMessage.decode(request.body)
        } catch {
            let body = JSONRPCMessage.response(id: .null, error: error)
            return MCPTransportOutcome(response: HTTPResponse(status: .badRequest, json: body), refused: false)
        }
        switch message {
        case .notification:
            return MCPTransportOutcome(response: HTTPResponse(status: .accepted), refused: false)
        case let .request(id, method, params):
            let body = switch await mcp.handle(method: method, params: params, onToolCall: onToolCall) {
            case let .success(result): JSONRPCMessage.response(id: id, result: result)
            case let .failure(error): JSONRPCMessage.response(id: id, error: error)
            }
            return MCPTransportOutcome(response: HTTPResponse(status: .ok, json: body), refused: false)
        }
    }

    /// The first failed check of ADR 0039 §2 (1 to 5), as its response; `nil` when the request passes them all.
    static func refusal(of request: HTTPRequest, port: UInt16, token: String?) -> HTTPResponse? {
        // 1. The DNS-rebinding guard: the host must be the loopback name and the bound port.
        guard isAllowedHost(request.header("host"), port: port) else { return HTTPResponse(status: .forbidden) }
        // 2. No browser is a legitimate client: any Origin at all is refused.
        guard request.header("origin") == nil else { return HTTPResponse(status: .forbidden) }
        // 3. The bearer token, before routing reveals anything.
        guard isAuthorized(request.header("authorization"), token: token) else {
            return HTTPResponse(status: .unauthorized, headers: [.init(name: "WWW-Authenticate", value: "Bearer")])
        }
        // 4. POST /mcp with a JSON body.
        guard request.target == endpoint else { return HTTPResponse(status: .notFound) }
        guard request.method == "POST" else {
            return HTTPResponse(status: .methodNotAllowed, headers: [.init(name: "Allow", value: "POST")])
        }
        guard isJSON(request.header("content-type")) else { return HTTPResponse(status: .unsupportedMediaType) }
        // 5. A revision this server speaks; an empty 400 tells a newer-era client to fall back to `initialize`.
        if let version = request.header("mcp-protocol-version"),
           !MCPProtocol.supportedVersions.contains(version.trimmingCharacters(in: .whitespaces))
        {
            return HTTPResponse(status: .badRequest)
        }
        return nil
    }

    /// `127.0.0.1:<port>` or `localhost:<port>` (ADR 0039 §2 check 1).
    static func isAllowedHost(_ host: String?, port: UInt16) -> Bool {
        guard let host = host?.lowercased() else { return false }
        return host == "127.0.0.1:\(port)" || host == "localhost:\(port)"
    }

    /// `Bearer <token>` compared in constant time; any other form, or no token in memory, is refused.
    static func isAuthorized(_ header: String?, token: String?) -> Bool {
        let prefix = "bearer "
        let supplied: String? = header.flatMap { value in
            value.lowercased().hasPrefix(prefix) ? String(value.dropFirst(prefix.count)) : nil
        }
        // Compared even when something is missing, against a decoy of the same shape, so timing says nothing.
        let matches = MCPToken.matches(supplied ?? "", token ?? decoyToken)
        return matches && supplied != nil && token != nil
    }

    /// What a request is compared with when no token is in memory.
    private static let decoyToken = MCPToken.generate()

    /// `application/json`, parameters allowed (`; charset=utf-8`).
    static func isJSON(_ contentType: String?) -> Bool {
        guard let contentType else { return false }
        let media = contentType.split(separator: ";", maxSplits: 1).first.map(String.init) ?? ""
        return media.trimmingCharacters(in: .whitespaces).lowercased() == "application/json"
    }
}
