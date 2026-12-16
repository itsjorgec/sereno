// WebhookCapture — the values the Webhook test listener hands the inspector: a session, its captured requests and
// the true reason for each answer (ADR 0046 §1, §4; D-180). Memory only: none of these is stored, logged, exported,
// put in diagnostics or offered over MCP.

import FlowEngine
import Foundation

/// One listening session on a Webhook trigger's path (ADR 0046 §1), as `AppRuntime.startWebhookListening` returns it
/// and as ``WebhookCaptureUpdate/session(_:)`` reports its changes.
public struct WebhookListenSession: Sendable, Hashable, Identifiable {
    /// Whether the session is listening, and how.
    public enum State: Sendable, Hashable {
        /// Requests to the path are captured. `watching` is `true` when the Flow is enabled and its own trigger owns
        /// the path: each request runs the Flow as usual (ADR 0046 §3); `false` for the test route of a Flow that is
        /// off or unsaved, where a request that passes is answered `200 {"captured": true}` and runs nothing.
        case listening(watching: Bool)
        /// Listen armed nothing (ADR 0046 §3).
        case refused(WebhookListenProblem)
        /// The session ended; its captures are released by the runtime (the UI keeps the list it was sent).
        case stopped(WebhookListenStop)
    }

    public let id: UUID
    public var flowID: FlowID
    public var actionID: ActionID
    /// The path after `/hooks/`, as the open document holds it.
    public var path: String
    /// The methods in force.
    public var methods: [HTTPMethod]
    /// The name of the credential a sender must supply; `nil` when the session was refused before it was resolved.
    public var credentialName: String?
    /// The secret is the generated `webhook.<flow>.<trigger>` one, whose value Sereno never shows (ADR 0019).
    public var secretIsGenerated: Bool
    public var startedAt: Date
    /// When the session stops by itself (ten minutes from Listen or from the last extension).
    public var expiresAt: Date
    /// The webhook server binds `127.0.0.1` only, so devices on the network cannot reach it (D-180 warning).
    public var bindsLoopbackOnly: Bool
    public var state: State

    public init(
        id: UUID,
        flowID: FlowID,
        actionID: ActionID,
        path: String,
        methods: [HTTPMethod],
        credentialName: String?,
        secretIsGenerated: Bool,
        startedAt: Date,
        expiresAt: Date,
        bindsLoopbackOnly: Bool,
        state: State
    ) {
        self.id = id
        self.flowID = flowID
        self.actionID = actionID
        self.path = path
        self.methods = methods
        self.credentialName = credentialName
        self.secretIsGenerated = secretIsGenerated
        self.startedAt = startedAt
        self.expiresAt = expiresAt
        self.bindsLoopbackOnly = bindsLoopbackOnly
        self.state = state
    }

    /// Whether requests are being captured now.
    public var isListening: Bool {
        if case .listening = state {
            return true
        }
        return false
    }
}

/// Why Listen armed nothing, or why a session had to stop (ADR 0046 §3).
public enum WebhookListenProblem: Sendable, Hashable {
    /// The runtime is stopped.
    case notRunning
    /// The trigger's config does not decode (Path missing or invalid, unknown method…).
    case invalidConfig([ConfigIssue])
    /// Another Flow owns `/hooks/<path>`: an enabled Flow's trigger, or another Flow's listening session. When an
    /// enabled Flow takes the path of a running session, the session stops with this ("Stopped: “<Flow>” was turned
    /// on and uses /hooks/<path>.").
    case pathTaken(path: String, flowID: FlowID, flowName: String)
    /// The generated secret could not be created or read.
    case secretStoreFailed(credential: String)
}

/// Why a session ended (ADR 0046 §5).
public enum WebhookListenStop: Sendable, Hashable {
    /// Stop, or the Flow closed (the UI calls stop).
    case byUser
    /// Ten minutes passed without "Listen 10 more minutes".
    case expired
    /// The Flow was deleted.
    case flowDeleted
    /// The runtime stopped (quit, restart).
    case runtimeStopped
    /// An edit or another Flow made listening impossible (§3).
    case problem(WebhookListenProblem)
}

/// What Sereno did with a captured request, and the true reason for a refusal: local only, never on the wire
/// (ADR 0046 §4).
public enum WebhookCaptureVerdict: Sendable, Hashable {
    /// `200 {"captured": true}`: a test route's secret and method matched; nothing ran.
    case captured
    /// The enabled Flow ran: `202`, `200` with its result, or `504` when it outlived the wait. The run id when known.
    case ran(runID: String?)
    /// `500`: the run could not start, or (`wait for flow result`) did not succeed.
    case runFailed(runID: String?)
    /// `401`: no secret was sent.
    case noSecret
    /// `401`: the secret sent does not match the credential.
    case wrongSecret
    /// `405`: the method is not one of `allowed` (only after a correct secret).
    case wrongMethod(allowed: [HTTPMethod])
    /// `400`: `Content-Type: application/json` with a body that is not JSON.
    case invalidJSON
    /// `413`: the declared body is over the server's cap; the body was never read.
    case tooLarge
    /// `431`: the header block is too large or has too many fields.
    case headersTooLarge
    /// `400` or `501`: the request could not be parsed (or uses `Transfer-Encoding`).
    case malformed
    /// `429`: the sender's address is over the per-minute limit.
    case rateLimited
    /// `500`: the secret store could not be read.
    case secretStoreFailed

    /// Whether the request reached the event stage (offers "Use as sample event", ADR 0046 §8).
    public var reachedEvent: Bool {
        switch self {
        case .captured, .ran: true
        default: false
        }
    }
}

/// One request a session captured, masked before it left the listener (ADR 0046 §1, §6).
public struct WebhookCapture: Sendable, Hashable, Identifiable {
    public let id: UUID
    public var receivedAt: Date
    /// The method as sent.
    public var method: String
    /// The request path without the query (`/hooks/deploy`).
    public var path: String
    /// The sender's address as the connection reports it.
    public var remoteAddress: String
    public var isLoopback: Bool
    /// The body's size in bytes; for a `413`, the declared `Content-Length` (the body was never read).
    public var bodySize: Int
    /// The status code Sereno answered with.
    public var status: Int
    public var verdict: WebhookCaptureVerdict
    /// The header fields, lower-case names, repeated fields joined with `", "`, masked.
    public var headers: [String: String]
    /// The query parameters (last value of a repeated key), masked; `secret` is kept, masked, so the UI can say one
    /// was sent.
    public var query: [String: String]
    /// The body as the T3 event would hold it (JSON for `application/json`, else the UTF-8 text, else `""`); a body
    /// declared JSON that does not parse is its text. Masked. `""` when the body was never read.
    public var body: JSONValue
    /// The masked T3 event `{ method, path, headers, query, body, received_at }` when the request reached that stage
    /// (`captured`, `ran`, `runFailed`); `nil` otherwise.
    public var event: JSONValue?

    public init(
        id: UUID,
        receivedAt: Date,
        method: String,
        path: String,
        remoteAddress: String,
        isLoopback: Bool,
        bodySize: Int,
        status: Int,
        verdict: WebhookCaptureVerdict,
        headers: [String: String],
        query: [String: String],
        body: JSONValue,
        event: JSONValue?
    ) {
        self.id = id
        self.receivedAt = receivedAt
        self.method = method
        self.path = path
        self.remoteAddress = remoteAddress
        self.isLoopback = isLoopback
        self.bodySize = bodySize
        self.status = status
        self.verdict = verdict
        self.headers = headers
        self.query = query
        self.body = body
        self.event = event
    }

    /// The run the request started, when it ran one.
    public var runID: String? {
        switch verdict {
        case let .ran(runID), let .runFailed(runID): runID
        default: nil
        }
    }
}

/// Requests, while listening, to paths that no trigger owns: a count and the last one only (ADR 0046 §4, the
/// "Also N requests to /hooks/<other>, which nothing uses" line).
public struct WebhookOtherPaths: Sendable, Hashable {
    public var count: Int
    /// The last such request's path, without the query.
    public var lastPath: String
    public var lastAt: Date

    public init(count: Int, lastPath: String, lastAt: Date) {
        self.count = count
        self.lastPath = lastPath
        self.lastAt = lastAt
    }
}

/// One change of a session, in order, from `AppRuntime.webhookCaptures(session:)`. A new subscriber first gets the
/// session, then the other-paths line when there is one, then the captures held (oldest first).
public enum WebhookCaptureUpdate: Sendable, Hashable {
    /// The session changed: armed, switched between test route and watching, extended, refused or stopped. A
    /// stopped session's stream ends after this.
    case session(WebhookListenSession)
    /// A request to the session's path.
    case capture(WebhookCapture)
    /// A request to a path no trigger owns.
    case otherPaths(WebhookOtherPaths)
}

/// What a session holds now (newest capture first, at most twenty).
public struct WebhookListenSnapshot: Sendable, Hashable {
    public var session: WebhookListenSession
    public var captures: [WebhookCapture]
    public var otherPaths: WebhookOtherPaths?

    public init(session: WebhookListenSession, captures: [WebhookCapture], otherPaths: WebhookOtherPaths?) {
        self.session = session
        self.captures = captures
        self.otherPaths = otherPaths
    }
}
