// ApprovalInbound — what a per-kind inbound handler of the approvals listener receives and returns (ADR 0040 §4, §5).
// The listener owns the socket, the caps, the rate limits and the routing; a handler (Slack, Discord, Teams, each in
// `Approvals/Channels/`) verifies the vendor signature, parses the payload, hands the answer to the coordinator through
// the context and builds the vendor's reply.

import FlowEngine
import FlowStore
import Foundation

/// One request on `POST /approvals/<kind>`, already within the listener's caps.
public struct ApprovalInboundRequest: Sendable, Hashable {
    public var method: String
    /// The path without the query (`/approvals/slack`).
    public var path: String
    /// The raw text after `?`, if any.
    public var query: String?
    /// Header values by lower-cased name; repeated fields joined with `", "`.
    public var headers: [String: String]
    /// The raw body bytes, exactly as received: what every vendor signature covers.
    public var body: Data

    public init(method: String, path: String, query: String? = nil, headers: [String: String], body: Data) {
        self.method = method
        self.path = path
        self.query = query
        self.headers = Dictionary(headers.map { ($0.key.lowercased(), $0.value) }, uniquingKeysWith: { $0 + ", " + $1 })
        self.body = body
    }

    /// The value of the header `name`, case-insensitively.
    public func header(_ name: String) -> String? {
        headers[name.lowercased()]
    }
}

/// A handler's answer. The listener writes `status` and `body` (a JSON content type when there is a body),
/// `Connection: close`, no `Server` or `Date`, then runs ``afterResponse`` — Slack's rule is `200` within 3 s, so a
/// Slack handler acknowledges first and resolves the click there.
public struct ApprovalInboundResponse: Sendable {
    public var status: Int
    public var body: Data
    /// Work done after the response bytes are sent (never before: the vendor's 3 s clock is running).
    public var afterResponse: (@Sendable () async -> Void)?

    public init(status: Int, body: Data = Data(), afterResponse: (@Sendable () async -> Void)? = nil) {
        self.status = status
        self.body = body
        self.afterResponse = afterResponse
    }

    /// A response whose body is `json`, serialized with sorted keys.
    public init(status: Int, json: JSONValue, afterResponse: (@Sendable () async -> Void)? = nil) {
        self.init(status: status, body: HTTPResponseWriter.encode(json), afterResponse: afterResponse)
    }

    /// `401`, empty: a missing, stale or wrong signature (nothing in the body was parsed).
    public static let unauthorized = ApprovalInboundResponse(status: 401)
    /// `400`, empty: a signed body that is not what the vendor sends.
    public static let badRequest = ApprovalInboundResponse(status: 400)
    /// `200`, empty: Slack's acknowledgement.
    public static let ok = ApprovalInboundResponse(status: 200)
}

/// A verified click: the token from the button, the decision, who clicked and which channel's signature it carried.
public struct ApprovalAnswer: Sendable, Hashable {
    public var token: String
    /// `approved` or `denied` (a `timed_out` answer is refused as a closed question).
    public var decision: ApprovalDecision.Outcome
    /// The vendor's user id and display name (`ApprovalDecision.Responder.mac` on this Mac).
    public var responder: ApprovalDecision.Responder
    /// The ``ApprovalChannelRecord/id`` whose secret or key verified the request; a token from another channel's
    /// question is answered as a closed question.
    public var channelID: UUID
    /// True when the handler replaces the message in its own HTTP response (Discord's callback type 7), so the
    /// coordinator does not update it a second time.
    public var updatesMessageInResponse: Bool
    /// What ``ApprovalChannel/replyEphemerally(_:replyRef:)`` needs to reach the clicker (Slack's `response_url`);
    /// `nil` when the reply travels in the response.
    public var replyRef: JSONValue?

    public init(
        token: String,
        decision: ApprovalDecision.Outcome,
        responder: ApprovalDecision.Responder,
        channelID: UUID,
        updatesMessageInResponse: Bool = false,
        replyRef: JSONValue? = nil
    ) {
        self.token = token
        self.decision = decision
        self.responder = responder
        self.channelID = channelID
        self.updatesMessageInResponse = updatesMessageInResponse
        self.replyRef = replyRef
    }
}

/// What the coordinator made of an answer (ADR 0040 §3 "An answer is accepted once").
public enum ApprovalAnswerResult: Sendable, Hashable {
    /// This answer resolved the question; the row as it now stands. The run resumes.
    case accepted(PendingApproval)
    /// The question was already answered, timed out or cancelled, or no question has this token (the same answer,
    /// so a probe cannot tell them apart); the row when there is one. Nothing changed.
    case closed(PendingApproval?)
    /// The clicker is not on the question's responder list; the list, for "Only … can answer this". Counted
    /// (`refused_responders`), never logged with the id; the message stays.
    case refused(allowed: [String])
}

/// What a handler may use while it serves one request.
public struct ApprovalInboundContext: Sendable {
    /// The enabled channels of the handler's kind (at least one, or the listener answered `404`).
    public var channels: [ApprovalChannelRecord]
    /// The Mac's clock now (the signature window's reference).
    public var now: Date
    /// Signing secrets and bot tokens, read by the credential names in a channel's `config`, at use only.
    public var secrets: any SecretStore
    /// D-148's sentences.
    public var wording: ApprovalWording
    /// Resolves a verified click; the coordinator hashes the token, checks the responder list, accepts it once and
    /// resumes the run.
    public var answer: @Sendable (ApprovalAnswer) async -> ApprovalAnswerResult
    /// Sends an only-to-the-clicker reply through the kind's ``ApprovalChannel/replyEphemerally(_:replyRef:)``
    /// (Slack's `response_url`); failures are logged by the coordinator.
    public var reply: @Sendable (ApprovalEphemeralReply, JSONValue) async -> Void

    public init(
        channels: [ApprovalChannelRecord],
        now: Date,
        secrets: any SecretStore,
        wording: ApprovalWording = ApprovalWording(),
        answer: @escaping @Sendable (ApprovalAnswer) async -> ApprovalAnswerResult,
        reply: @escaping @Sendable (ApprovalEphemeralReply, JSONValue) async -> Void = { _, _ in }
    ) {
        self.channels = channels
        self.now = now
        self.secrets = secrets
        self.wording = wording
        self.answer = answer
        self.reply = reply
    }
}

/// The listener's per-kind route (ADR 0040 §5): `POST /approvals/slack`, `/discord`, `/teams`. The listener calls
/// ``handle(_:context:)`` only while an enabled channel of ``kind`` exists (else `404`). A handler checks the vendor
/// signature before it parses anything and answers `401` when it fails; it never logs a header, a body, a token or a
/// user id (the listener logs path, status and milliseconds).
public protocol ApprovalInboundHandler: Sendable {
    /// `slack`, `discord` or `teams`; the route is `/approvals/<kind>`.
    var kind: ApprovalChannelRecord.Kind { get }
    func handle(_ request: ApprovalInboundRequest, context: ApprovalInboundContext) async -> ApprovalInboundResponse
}
