// WebhookCaptureMasking — what the test listener hides before a capture leaves it (ADR 0046 §6). SecretRedactor's
// pattern masking is deliberately not applied to bodies: alarm and device ids are long hex and would vanish.

import FlowEngine
import Foundation

/// Masks credentials in a captured request (ADR 0046 §6):
/// - `authorization` and `proxy-authorization` keep their scheme (`Bearer •••`);
/// - `cookie`, `set-cookie`, `x-sereno-secret` and any header whose name contains `token`, `secret`, `password` or
///   `api-key` (also `api_key`, `apikey`) are `•••`; the same name rule masks query keys, which covers `?secret=`;
/// - any header value, query value or body string (object keys too) containing the value of a stored credential
///   has that value replaced by `•••`. Values shorter than ``minimumValueLength`` are ignored: they would mask
///   ordinary words.
///
/// The credential values are loaded once at Listen and live only as long as the session.
struct WebhookCaptureMasker: Sendable {
    static let mask = "•••"
    static let minimumValueLength = 8

    private static let maskedNames: Set<String> = ["cookie", "set-cookie", WebhookEvent.secretHeader]
    private static let schemeNames: Set<String> = ["authorization", "proxy-authorization"]
    private static let sensitiveFragments = ["token", "secret", "password", "api-key", "api_key", "apikey"]

    /// Longest first, so a value that contains another is masked whole.
    private let values: [String]

    init(credentialValues: [String]) {
        values = Array(Set(credentialValues.filter { $0.count >= Self.minimumValueLength }))
            .sorted { $0.count > $1.count }
    }

    static func isSensitiveName(_ name: String) -> Bool {
        let lowered = name.lowercased()
        return maskedNames.contains(lowered) || sensitiveFragments.contains { lowered.contains($0) }
    }

    /// One header value, by its (lower-case) name.
    func header(_ name: String, _ value: String) -> String {
        let lowered = name.lowercased()
        if Self.schemeNames.contains(lowered) {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " ") else { return Self.mask }
            return "\(trimmed[..<space]) \(Self.mask)"
        }
        if Self.isSensitiveName(lowered) {
            return Self.mask
        }
        return text(value)
    }

    func headers(_ headers: [String: String]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: headers.map { ($0.key, header($0.key, $0.value)) })
    }

    func query(_ query: [String: String]) -> [String: String] {
        Dictionary(
            query.map { key, value in (text(key), Self.isSensitiveName(key) ? Self.mask : text(value)) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    /// `text` with every stored credential value in it replaced by `•••`.
    func text(_ text: String) -> String {
        var result = text
        for value in values where result.contains(value) {
            result = result.replacingOccurrences(of: value, with: Self.mask)
        }
        return result
    }

    /// Every string (and object key) in `value`, masked by ``text(_:)``.
    func json(_ value: JSONValue) -> JSONValue {
        guard !values.isEmpty else { return value }
        switch value {
        case let .string(string):
            return .string(text(string))
        case let .array(items):
            return .array(items.map(json))
        case let .object(fields):
            var masked: [String: JSONValue] = [:]
            for (key, field) in fields {
                masked[text(key)] = json(field)
            }
            return .object(masked)
        default:
            return value
        }
    }

    /// The T3 event with its `headers`, `query` and `body` masked (the rest carries nothing a sender can choose but
    /// the path, which is the route).
    func event(_ event: JSONValue) -> JSONValue {
        guard case var .object(fields) = event else { return json(event) }
        if case let .object(headers) = fields["headers"] {
            var masked: [String: JSONValue] = [:]
            for (name, value) in headers {
                masked[name] = value.stringValue.map { .string(header(name, $0)) } ?? json(value)
            }
            fields["headers"] = .object(masked)
        }
        if case let .object(query) = fields["query"] {
            var masked: [String: JSONValue] = [:]
            for (key, value) in query {
                masked[text(key)] = Self.isSensitiveName(key) ? .string(Self.mask) : json(value)
            }
            fields["query"] = .object(masked)
        }
        if let body = fields["body"] {
            fields["body"] = json(body)
        }
        return .object(fields)
    }
}
