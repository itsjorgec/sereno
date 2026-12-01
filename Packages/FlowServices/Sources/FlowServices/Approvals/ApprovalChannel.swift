// ApprovalChannel — the one protocol every approval channel kind implements (ADR 0040 §4): post the question, update
// the message once it is decided, timed out or cancelled, and send an only-to-the-clicker reply. `MacApprovalChannel`
// (this Mac's notifications) and `RecordingApprovalChannel` (tests) are here; Slack, Discord and Teams add theirs in
// `Approvals/Channels/` and register them in `ApprovalChannelRegistry`.

import FlowEngine
import FlowStore
import Foundation

/// A question ready to post (ADR 0040 §2 "What the person sees"). The text is already rendered, truncated to 2,000
/// characters and free of credential placeholders. Nothing else may go into a message: never a device id, run id,
/// credential name or table name. The token goes only into the buttons' values.
public struct ApprovalQuestion: Sendable, Hashable {
    /// The `pending_approvals.id`; the Mac channel uses it as the notification's request identifier.
    public var approvalID: UUID
    /// The one-time token for the buttons (Slack `value`, Discord `custom_id`, Teams `data`, Mac `userInfo`).
    public var token: String
    public var title: String?
    public var body: String?
    public var labels: PendingApproval.Labels
    /// The Flow's display name (D-148 "Sereno · <Flow name>").
    public var flowName: String
    /// The channel row the question goes to (its `config` names ids and credential names, never a secret).
    public var channel: ApprovalChannelRecord
    public var requestedAt: Date
    public var expiresAt: Date
    public var onTimeout: ApprovalConfig.OnTimeout
    /// Vendor user ids who may answer (empty on `mac`).
    public var responders: [String]
    /// The Mac channel re-posts pending questions at launch and on wake with a fresh token (D-148 "the time left
    /// when re-posted").
    public var isRepost: Bool
    /// The Flow's home name, set only for the `mac` channel when more than one home exists (ADR 0041 open question
    /// 6); Slack, Discord and Teams never get it.
    public var homeName: String?

    public init(
        approvalID: UUID,
        token: String,
        title: String?,
        body: String?,
        labels: PendingApproval.Labels,
        flowName: String,
        channel: ApprovalChannelRecord,
        requestedAt: Date,
        expiresAt: Date,
        onTimeout: ApprovalConfig.OnTimeout,
        responders: [String],
        isRepost: Bool = false,
        homeName: String? = nil
    ) {
        self.approvalID = approvalID
        self.token = token
        self.title = title
        self.body = body
        self.labels = labels
        self.flowName = flowName
        self.channel = channel
        self.requestedAt = requestedAt
        self.expiresAt = expiresAt
        self.onTimeout = onTimeout
        self.responders = responders
        self.isRepost = isRepost
        self.homeName = homeName
    }

    /// The wait the question was asked with, in seconds.
    public var timeout: TimeInterval {
        expiresAt.timeIntervalSince(requestedAt)
    }
}

/// A posted message, as an update needs it: where it is and what it said.
public struct ApprovalMessage: Sendable, Hashable {
    public var approvalID: UUID
    /// What ``ApprovalChannel/post(_:)`` returned (`nil` when the post never returned one).
    public var messageRef: JSONValue?
    public var title: String?
    public var body: String?
    public var labels: PendingApproval.Labels
    public var flowName: String
    public var channel: ApprovalChannelRecord
    public var requestedAt: Date
    public var expiresAt: Date

    public init(
        approvalID: UUID,
        messageRef: JSONValue?,
        title: String?,
        body: String?,
        labels: PendingApproval.Labels,
        flowName: String,
        channel: ApprovalChannelRecord,
        requestedAt: Date,
        expiresAt: Date
    ) {
        self.approvalID = approvalID
        self.messageRef = messageRef
        self.title = title
        self.body = body
        self.labels = labels
        self.flowName = flowName
        self.channel = channel
        self.requestedAt = requestedAt
        self.expiresAt = expiresAt
    }
}

/// How a question closed, for the message update (D-148 "After the decision the buttons go and the last line
/// becomes …").
public enum ApprovalMessageOutcome: Sendable, Hashable {
    case approved(by: ApprovalDecision.Responder, at: Date)
    case denied(by: ApprovalDecision.Responder, at: Date)
    /// Nobody answered; `onTimeout` names the port the run took.
    case timedOut(onTimeout: ApprovalConfig.OnTimeout)
    /// The run was cancelled, or its Flow disabled or deleted.
    case cancelled(WaitingRunCancellation)
}

/// An only-to-the-clicker reply (Slack `response_url` ephemeral, Discord flag 64): "Already answered …" or
/// "Only … can answer this." The text is built by ``ApprovalWording``.
public struct ApprovalEphemeralReply: Sendable, Hashable {
    public var text: String

    public init(text: String) {
        self.text = text
    }
}

/// Why a channel could not post or update (the step fails `approval_channel_error`, ADR 0040 §3). The message is
/// for the run record: never a token, a secret or a vendor response body.
public struct ApprovalChannelError: Error, Sendable, Hashable, CustomStringConvertible {
    public var message: String

    public init(_ message: String) {
        self.message = message
    }

    public var description: String {
        message
    }
}

/// One approval channel kind (ADR 0040 §4): `mac`, `slack`, `discord`, `teams`. Implementations are `Sendable`
/// values or actors; secrets are read through the `SecretStore` at use, by the credential names in
/// `channel.config`, and kept in memory for the call only.
public protocol ApprovalChannel: Sendable {
    /// The `approval_channels.kind` this implementation serves.
    var kind: ApprovalChannelRecord.Kind { get }
    /// Whether pending questions are posted again (with a fresh token) at launch and on wake, because a missed
    /// message would otherwise silently become a timeout. `true` for `mac` only (ADR 0040 §4(a)).
    var repostsPendingQuestions: Bool { get }
    /// Whether the question `approvalID` is still on screen (the Mac: its notification is still delivered). Asked only
    /// of a channel that re-posts, before each re-post: a question still showing keeps its message and its token, so
    /// a click on it stays valid across a relaunch or a wake. `false` (re-post) unless the channel can tell.
    func isShowing(approvalID: UUID) async -> Bool
    /// Posts the question and returns its `message_ref` (Slack `channel` + `ts`, Discord `channel_id` +
    /// `message_id`, Teams `conversation_id` + `activity_id`, Mac notification request id). Throw
    /// ``ApprovalChannelError`` when the vendor cannot be reached or refuses.
    func post(_ question: ApprovalQuestion) async throws -> JSONValue
    /// Replaces the message once the question closed: the buttons go and the last line states the outcome; the Mac
    /// channel removes its notification. Failures are logged by the coordinator and never change the decision.
    func update(_ message: ApprovalMessage, outcome: ApprovalMessageOutcome) async throws
    /// Sends `reply` to the person who clicked only. `replyRef` is what the channel's inbound handler captured for it
    /// (Slack's `response_url`). Channels whose reply travels in the HTTP response (Discord) do nothing here.
    func replyEphemerally(_ reply: ApprovalEphemeralReply, replyRef: JSONValue) async throws
}

public extension ApprovalChannel {
    var repostsPendingQuestions: Bool {
        false
    }

    func replyEphemerally(_: ApprovalEphemeralReply, replyRef _: JSONValue) async throws {}

    func isShowing(approvalID _: UUID) async -> Bool {
        false
    }
}

/// A channel that records what it was asked to do, for tests (the `NotificationChannel` pattern, ADR 0026 §1). It can
/// be told to fail its next posts.
public actor RecordingApprovalChannel: ApprovalChannel {
    public nonisolated let kind: ApprovalChannelRecord.Kind
    public nonisolated let repostsPendingQuestions: Bool
    public private(set) var posted: [ApprovalQuestion] = []
    public private(set) var updates: [(message: ApprovalMessage, outcome: ApprovalMessageOutcome)] = []
    public private(set) var replies: [(reply: ApprovalEphemeralReply, replyRef: JSONValue)] = []
    private var failure: ApprovalChannelError?
    private var counter = 0
    /// The questions ``isShowing(approvalID:)`` reports on screen; empty (every one dismissed) unless a test sets it.
    private var showing: Set<UUID> = []

    public init(kind: ApprovalChannelRecord.Kind = .mac, repostsPendingQuestions: Bool? = nil) {
        self.kind = kind
        self.repostsPendingQuestions = repostsPendingQuestions ?? (kind == .mac)
    }

    /// Makes every later post throw `error` (`nil` restores success).
    public func failPosts(with error: ApprovalChannelError?) {
        failure = error
    }

    public func post(_ question: ApprovalQuestion) throws -> JSONValue {
        if let failure {
            throw failure
        }
        posted.append(question)
        counter += 1
        return ["recording": .number(Double(counter))]
    }

    public func update(_ message: ApprovalMessage, outcome: ApprovalMessageOutcome) {
        updates.append((message, outcome))
    }

    public func replyEphemerally(_ reply: ApprovalEphemeralReply, replyRef: JSONValue) {
        replies.append((reply, replyRef))
    }

    /// Which questions are still on screen (a delivered notification), for ``isShowing(approvalID:)``.
    public func setShowing(_ approvalIDs: Set<UUID>) {
        showing = approvalIDs
    }

    public func isShowing(approvalID: UUID) -> Bool {
        showing.contains(approvalID)
    }

    /// The token of the most recent post of `approvalID` (re-posts carry a fresh one).
    public func token(of approvalID: UUID) -> String? {
        posted.last { $0.approvalID == approvalID }?.token
    }
}
