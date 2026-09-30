// HTTPMethod — the request methods HTTP Request sends and Webhook accepts (PRD §7.1 T3, §7.2 A1).

/// An HTTP method, spelled upper-case as in the config (`mockups/shared/sample-flow.js`
/// `ACTION_TYPES.http_request.method`, `ACTION_TYPES.webhook.methods`).
public enum HTTPMethod: String, CaseIterable, Sendable, Hashable {
    case get = "GET"
    case post = "POST"
    case put = "PUT"
    case patch = "PATCH"
    case delete = "DELETE"
    case head = "HEAD"
}
