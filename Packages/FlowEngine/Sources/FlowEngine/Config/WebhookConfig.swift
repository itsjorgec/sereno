// WebhookConfig — the typed config of the Webhook trigger (PRD §7.1 T3).

/// T3 Webhook: starts a Run when an HTTP request hits `/hooks/<path>` on the local server (PRD §7.1 T3; field
/// kinds from `mockups/shared/sample-flow.js` `ACTION_TYPES.webhook`).
public struct WebhookConfig: ActionConfig {
    /// When the server answers the caller (PRD §7.1 T3 `respond_with`).
    public enum Response: String, CaseIterable, Sendable, Hashable {
        /// `202 Accepted` as soon as the Run is queued.
        case immediately = "202 immediately"
        /// The Flow's return value, or a timeout after 30 s.
        case waitForResult = "wait for flow result"
    }

    public static let actionType = ActionType.webhook

    /// The URL path segment after `/hooks/`: letters, digits, `-`, `_`, `.`, `~` and `/` (PRD §7.1 T3).
    public var path: String
    /// The credential name holding the shared secret checked as `X-Sereno-Secret` or `?secret=`; `nil` means
    /// Sereno generates one, named `webhook.<flow slug>.<trigger slug>`, in Credentials. A secret is always
    /// required (PRD §7.1 T3, §5.5, ADR 0026 §5).
    public var secret: String?
    /// The accepted methods; `[POST]` when absent (PRD §7.1 T3).
    public var methods: [HTTPMethod]
    /// When the server answers; `202 immediately` when absent (mockup default).
    public var respondWith: Response

    public static func issues(in config: [String: JSONValue]) -> [ConfigIssue] {
        ConfigReader.issues(in: config, Self.init(reading:))
    }

    public init?(config: [String: JSONValue]) {
        guard let decoded = ConfigReader.decode(config, Self.init(reading:)) else { return nil }
        self = decoded
    }

    public static let declaredOutputShape: JSONValue = [
        "method": ShapeLeaf.string,
        "path": ShapeLeaf.string,
        "headers": ShapeLeaf.any,
        "query": ShapeLeaf.any,
        "body": ShapeLeaf.any,
        "received_at": ShapeLeaf.string,
    ]

    private init(reading reader: inout ConfigReader) {
        path = reader.string("path", required: true) ?? ""
        if !path.isEmpty, !path.unicodeScalars.allSatisfy(Self.isPathScalar) {
            reader.report("path", "may contain only letters, digits and - _ . ~ /, got \(JSONValue.quote(path)).")
        }
        secret = reader.string("secret")
        respondWith = reader.choice("respond_with", default: .immediately)
        methods = reader.choiceList("methods") ?? [.post]
        reader.rejectEmptyList("methods", noun: "method")
    }

    private static func isPathScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar {
        case "a" ... "z", "A" ... "Z", "0" ... "9", "-", "_", ".", "~", "/": true
        default: false
        }
    }
}
