// HTTPResponseEvent — the event an HTTP Request emits (PRD §7.2 A1 "Emits", ADR 0026 §2).

import FlowEngine
import Foundation

/// Builds `{ status, headers, body, duration_ms }` from a transport response (PRD §7.2 A1).
enum HTTPResponseEvent {
    /// `headers` keeps names as received; `body` is parsed JSON when the response is `application/json` or
    /// `…+json` and parses, else the text (UTF-8, or Latin-1 when not UTF-8); an empty body is `""`.
    static func event(for response: HTTPTransportResponse) -> JSONValue {
        .object([
            "status": .number(Double(response.status)),
            "headers": .object(response.headers.mapValues(JSONValue.string)),
            "body": body(response.body, contentType: contentType(in: response.headers)),
            "duration_ms": .number((response.duration * 1000).rounded()),
        ])
    }

    static func body(_ data: Data, contentType: String?) -> JSONValue {
        guard !data.isEmpty else { return "" }
        if let contentType, isJSON(contentType),
           let parsed = try? JSONDecoder().decode(JSONValue.self, from: data)
        {
            return parsed
        }
        // Not UTF-8 (older LAN devices often answer in Latin-1): ISO 8859-1 maps every byte, so nothing is lost.
        return .string(String(bytes: data, encoding: .utf8) ?? String(bytes: data, encoding: .isoLatin1) ?? "")
    }

    /// `application/json` and structured-syntax `+json` types (RFC 6839), parameters ignored.
    static func isJSON(_ contentType: String) -> Bool {
        let mediaType = contentType.split(separator: ";", maxSplits: 1).first
            .map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        return mediaType.hasPrefix("application/json") || mediaType.hasSuffix("+json")
    }

    private static func contentType(in headers: [String: String]) -> String? {
        headers.first { $0.key.caseInsensitiveCompare("Content-Type") == .orderedSame }?.value
    }
}
