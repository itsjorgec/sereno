// HTTPRequestResolution — send-time credential resolution and the `URLRequest` it produces (PRD §7.2 A1,
// §5.5; ADR 0026 §2; ADR 0019).
//
// This is one of the two places a secret value exists in process memory (the other is the Webhook secret
// check). The resolved request lives only for the duration of one `execute` call: it is never stored, logged,
// or copied into an event or an error message.

import FlowEngine
import Foundation

extension RenderedHTTPRequest {
    /// Replaces `$credential:` placeholders in header values, query values and body strings with their
    /// secrets (ADR 0026 §2) and builds the request. An unknown name is `credential_unknown`; a header value
    /// that resolves to a line break is `invalid_header`.
    func urlRequest(resolvingWith store: any SecretStore) async throws -> URLRequest {
        let headers = try await Self.resolve(headers, using: store)
        let query = try await Self.resolve(query, using: store)
        let body = try await resolvedBody(using: store)
        for header in headers where header.value.contains(where: \.isNewline) {
            throw ActionError(
                code: HTTPRequestExecutor.ErrorCode.invalidHeader,
                message: "headers[\"\(header.name)\"] must not contain a line break."
            )
        }
        var components = url
        if !query.isEmpty {
            let encoded = query.map { "\(HTTPFormEncoding.encode($0.name))=\(HTTPFormEncoding.encode($0.value))" }
            let existing = components.percentEncodedQuery.map { $0.isEmpty ? [] : [$0] } ?? []
            components.percentEncodedQuery = (existing + encoded).joined(separator: "&")
        }
        guard let resolvedURL = components.url else {
            throw ActionError(
                code: HTTPRequestExecutor.ErrorCode.invalidURL,
                message: "url did not render to an http or https URL."
            )
        }
        var request = URLRequest(url: resolvedURL)
        request.httpMethod = method.rawValue
        for header in headers {
            request.setValue(header.value, forHTTPHeaderField: header.name)
        }
        if let body {
            request.httpBody = body.data
            if !headers.contains(where: { $0.name.caseInsensitiveCompare("Content-Type") == .orderedSame }) {
                request.setValue(body.contentType, forHTTPHeaderField: "Content-Type")
            }
        }
        return request
    }

    // MARK: - Resolution

    private func resolvedBody(using store: any SecretStore) async throws -> (data: Data, contentType: String)? {
        switch body {
        case nil:
            return nil
        case let .json(document):
            let resolved = try await Self.resolve(document, using: store)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            return try (encoder.encode(resolved), "application/json")
        case let .form(fields):
            let resolved = try await Self.resolve(fields, using: store)
            let text = resolved.map { "\(HTTPFormEncoding.encode($0.name))=\(HTTPFormEncoding.encode($0.value))" }
            return (Data(text.joined(separator: "&").utf8), "application/x-www-form-urlencoded")
        case let .raw(text):
            return try await (Data(Self.resolve(text, using: store).utf8), "text/plain; charset=utf-8")
        }
    }

    private static func resolve(_ fields: [HTTPField], using store: any SecretStore) async throws -> [HTTPField] {
        var resolved: [HTTPField] = []
        for field in fields {
            try await resolved.append(HTTPField(name: field.name, value: resolve(field.value, using: store)))
        }
        return resolved
    }

    /// String leaves anywhere in the document; keys were checked placeholder-free when rendering.
    private static func resolve(_ value: JSONValue, using store: any SecretStore) async throws -> JSONValue {
        switch value {
        case let .string(text):
            return try await .string(resolve(text, using: store))
        case let .array(elements):
            var resolved: [JSONValue] = []
            for element in elements {
                try await resolved.append(resolve(element, using: store))
            }
            return .array(resolved)
        case let .object(members):
            var resolved: [String: JSONValue] = [:]
            for (key, member) in members {
                resolved[key] = try await resolve(member, using: store)
            }
            return .object(resolved)
        case .null, .bool, .number:
            return value
        }
    }

    private static func resolve(_ text: String, using store: any SecretStore) async throws -> String {
        do {
            return try await CredentialResolver.resolve(text, using: store)
        } catch let CredentialResolver.Failure.unknownCredential(name) {
            throw ActionError(
                code: HTTPRequestExecutor.ErrorCode.credentialUnknown,
                message: "No credential is named \"\(name)\"; add it in Settings › Credentials."
            )
        }
    }
}

/// Percent-encoding for query strings and form bodies: everything outside RFC 3986's unreserved set is
/// escaped, so `&`, `=`, `+` and `#` in a value can never split or end a field.
enum HTTPFormEncoding {
    private static let unreserved = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"
    )

    static func encode(_ text: String) -> String {
        text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
    }
}
