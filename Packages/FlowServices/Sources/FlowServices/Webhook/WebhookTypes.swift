// WebhookTypes — the values the Webhook listener takes and hands out (PRD §7.1 T3, ADR 0020, ADR 0026 §3).

import FlowEngine
import Foundation

/// Settings › Webhook server (ADR 0020, DESIGN §10): bind address, port, "always on", and the request limits
/// ADR 0026 §3 fixes.
public struct WebhookServerConfiguration: Sendable, Hashable {
    /// The default port, stable and documented (ADR 0020, PRD §5.4).
    public static let defaultPort: UInt16 = 8642

    /// The TCP port; `0` asks the system for an ephemeral one (tests), reported through
    /// ``WebhookServerState/listening(port:)``.
    public var port: UInt16
    /// `false` binds `127.0.0.1`; `true` binds `0.0.0.0` (LAN, opt-in with a warning, ADR 0020).
    public var bindLAN: Bool
    /// Keep the listener up with no Webhook trigger registered (Settings "always on", ADR 0026 §3).
    public var alwaysOn: Bool
    /// The largest accepted body; a larger `Content-Length` is `413` (ADR 0020).
    public var maxBodyBytes: Int
    /// The largest accepted header block (request line and fields); larger is `431` (ADR 0026 §3).
    public var maxHeaderBytes: Int
    /// Seconds a connection has to deliver one whole request before it is closed (ADR 0026 §3).
    public var readTimeout: TimeInterval
    /// Seconds a `wait for flow result` trigger waits for the Run before answering `504` (PRD §7.1 T3).
    public var waitTimeout: TimeInterval
    /// Connections served at once; one arriving while this many are open is closed straight away (the caller sees
    /// a reset). Bounds LAN-mode resource use (ADR 0020, ADR 0026 "Hardening (2026-11-15)").
    public var maxConnections: Int
    /// The most header fields one request may carry; more is `431` (ADR 0026 "Hardening (2026-11-15)").
    public var maxHeaderCount: Int
    /// Requests one remote address may make in any 60 s window while the listener is on the LAN; more is `429`.
    /// Loopback callers are never limited (ADR 0026 "Hardening (2026-11-15)").
    public var rateLimitPerMinute: Int

    public init(
        port: UInt16 = WebhookServerConfiguration.defaultPort,
        bindLAN: Bool = false,
        alwaysOn: Bool = false,
        maxBodyBytes: Int = 1 << 20,
        maxHeaderBytes: Int = 16 << 10,
        readTimeout: TimeInterval = 10,
        waitTimeout: TimeInterval = 30,
        maxConnections: Int = 32,
        maxHeaderCount: Int = 100,
        rateLimitPerMinute: Int = 60
    ) {
        self.port = port
        self.bindLAN = bindLAN
        self.alwaysOn = alwaysOn
        self.maxBodyBytes = maxBodyBytes
        self.maxHeaderBytes = maxHeaderBytes
        self.readTimeout = readTimeout
        self.waitTimeout = waitTimeout
        self.maxConnections = maxConnections
        self.maxHeaderCount = maxHeaderCount
        self.rateLimitPerMinute = rateLimitPerMinute
    }
}

/// Whether the listener is up (ADR 0026 §3).
public enum WebhookServerState: Sendable, Hashable {
    case stopped
    /// Accepting connections on `port` (the bound port, also when the configuration asked for `0`).
    case listening(port: UInt16)
    /// The listener could not start or died (e.g. the port is taken); the message is for Settings.
    case failed(String)
}

/// One registered Webhook trigger, as Settings and the inspector show it (DESIGN §10).
public struct WebhookRegistration: Sendable, Hashable {
    public var flowID: FlowID
    public var actionID: ActionID
    public var flowSlug: Slug
    public var slug: Slug
    /// The path after `/hooks/` (PRD §7.1 T3).
    public var path: String
    public var methods: [HTTPMethod]
    /// The credential holding the shared secret (ADR 0026 §5: `webhook.<flow slug>.<action slug>` when
    /// generated).
    public var credentialName: String
    public var respondWith: WebhookConfig.Response
}

/// One request that passed routing, method and secret checks, handed to the server's handler, which starts the
/// Run (PRD §7.1 T3; the same shape as `ScheduleFire`).
public struct WebhookFire: Sendable, Hashable {
    public var flowID: FlowID
    public var actionID: ActionID
    public var slug: Slug
    /// Whether the caller waits for the Run's result (the handler then returns ``WebhookOutcome/result(_:)``).
    public var respondWith: WebhookConfig.Response
    /// The T3 event `{ method, path, headers, query, body, received_at }` (PRD §7.1 T3 "Emits"): `headers` with
    /// lower-case names and the secret header removed; `query` with the last value of a repeated key and
    /// `secret` removed; `body` parsed for `application/json`, else the UTF-8 text, else `""`; `received_at`
    /// ISO-8601 UTC.
    public var event: JSONValue
    /// Set when a test listener watches the path (ADR 0046 §3): the handler reports the run it starts under this
    /// id, so the capture can link to it.
    public var captureID: UUID?

    public init(
        flowID: FlowID,
        actionID: ActionID,
        slug: Slug,
        respondWith: WebhookConfig.Response,
        event: JSONValue,
        captureID: UUID? = nil
    ) {
        self.flowID = flowID
        self.actionID = actionID
        self.slug = slug
        self.respondWith = respondWith
        self.event = event
        self.captureID = captureID
    }
}

/// What the handler did with a ``WebhookFire`` (PRD §7.1 T3 `respond_with`).
public enum WebhookOutcome: Sendable, Hashable {
    /// The Run is queued: `202 {"run_id": …}` (`202 immediately`).
    case accepted(runID: String)
    /// The Run finished with this return value: `200` with the JSON, `{}` for `nil` (`wait for flow result`).
    case result(JSONValue?)
    /// No Run could be started or it failed: `500 {"error": message}`. The message must not carry secrets.
    case failed(String)
}

/// Why a Webhook trigger could not be registered; surfaces as `invalid_config` (ADR 0026 §3).
public enum WebhookRegistrationError: Error, Sendable, Hashable {
    /// The config does not decode as a ``WebhookConfig``.
    case invalidConfig([ConfigIssue])
    /// Another trigger already owns `path`; both are named `<flow slug>.<action slug>`.
    case duplicatePath(path: String, existing: String, new: String)
    /// The generated secret could not be stored.
    case secretStoreFailed(credential: String)
}
