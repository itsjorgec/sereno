// WebhookEvent — the T3 event, the secret check and the generated secret (PRD §7.1 T3, ADR 0020, ADR 0026 §3,
// §5).

import FlowEngine
import Foundation

enum WebhookEvent {
    /// The header carrying the shared secret (PRD §7.1 T3).
    static let secretHeader = "x-sereno-secret"
    /// The query parameter carrying the shared secret (PRD §7.1 T3).
    static let secretQueryKey = "secret"

    /// Thrown when a request declares `application/json` but its body is not JSON.
    struct InvalidJSON: Error {}

    /// The query parameters of `raw` (`a=1&b=x+y`), percent-decoded with `+` as a space; a repeated key keeps
    /// its last value, a key without `=` maps to `""` (PRD §7.1 T3 and ADR 0026 §3 are silent on
    /// repeated keys).
    static func query(_ raw: String?) -> [String: String] {
        guard let raw, !raw.isEmpty else { return [:] }
        var result: [String: String] = [:]
        for pair in raw.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            let key = decode(parts[0])
            guard !key.isEmpty else { continue }
            result[key] = parts.count > 1 ? decode(parts[1]) : ""
        }
        return result
    }

    private static func decode(_ text: Substring) -> String {
        let spaced = text.replacingOccurrences(of: "+", with: " ")
        return spaced.removingPercentEncoding ?? spaced
    }

    /// The secret the caller supplied: the header wins over the query parameter.
    static func suppliedSecret(_ request: HTTPRequest, query: [String: String]) -> String? {
        request.header(secretHeader) ?? query[secretQueryKey]
    }

    /// Builds the T3 event (PRD §7.1 T3 "Emits"). The secret header and query parameter are removed so the
    /// secret never reaches the Run's stored event (PRD §5.5).
    static func event(for request: HTTPRequest, query: [String: String], receivedAt: Date) throws(InvalidJSON)
        -> JSONValue
    {
        var headers: [String: JSONValue] = [:]
        for field in request.headers where field.name != secretHeader {
            headers[field.name] = request.header(field.name).map(JSONValue.string)
        }
        var visibleQuery = query
        visibleQuery[secretQueryKey] = nil
        return try [
            "method": .string(request.method),
            "path": .string(request.path),
            "headers": .object(headers),
            "query": .object(visibleQuery.mapValues(JSONValue.string)),
            "body": body(of: request),
            "received_at": .string(receivedAt.formatted(Date.ISO8601FormatStyle(timeZone: .gmt))),
        ]
    }

    /// The body as JSON for `application/json` (media type before any `;`, case-insensitive), else the UTF-8
    /// text, else `""` (PRD §7.1 T3).
    static func body(of request: HTTPRequest) throws(InvalidJSON) -> JSONValue {
        guard !request.body.isEmpty else { return "" }
        let mediaType = request.header("content-type")?
            .split(separator: ";", maxSplits: 1).first?
            .trimmingCharacters(in: .whitespaces).lowercased()
        if mediaType == "application/json" {
            do {
                return try JSONDecoder().decode(JSONValue.self, from: request.body)
            } catch {
                throw InvalidJSON()
            }
        }
        return String(data: request.body, encoding: .utf8).map(JSONValue.string) ?? ""
    }

    /// Compares `supplied` with `expected` in time that depends only on their lengths, never on where they
    /// first differ (ADR 0020 "constant-time comparison").
    static func constantTimeEquals(_ supplied: [UInt8], _ expected: [UInt8]) -> Bool {
        var difference: UInt8 = supplied.count == expected.count ? 0 : 1
        for index in expected.indices {
            let byte = index < supplied.count ? supplied[index] : 0
            difference |= byte ^ expected[index]
        }
        return difference == 0
    }

    /// The credential name of a generated secret: `webhook.<flow slug>.<action slug>` (ADR 0026 §5), or
    /// `webhook.<flow slug>.<action slug>.<scope>` when the runtime scopes it to a home (ADR 0041 §3: the same Flow
    /// slug in two homes must not share one secret).
    static func credentialName(flowSlug: Slug, slug: Slug, scope: String? = nil) -> String {
        "webhook.\(flowSlug.rawValue).\(slug.rawValue)" + (scope.map { ".\($0)" } ?? "")
    }

    /// 32 bytes from the system CSPRNG, base64url without padding (43 characters).
    static func generateSecret() -> String {
        var generator = SystemRandomNumberGenerator()
        let bytes = (0 ..< 32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
