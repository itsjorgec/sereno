// Approval — the engine's side of a paused run: the handle, the decision event, the bounds and the codes
// (ADR 0040 §2, §3).

import Foundation

/// What an Approval executor returns in ``ExecutionResult/suspended(_:)`` once its question is posted and its
/// `pending_approvals` row written (ADR 0040 §3). The runner records the execution `waiting`; the handle names
/// the pending row so FlowServices can find it again.
public struct ApprovalHandle: Sendable, Hashable, Codable {
    /// The `pending_approvals.id` of the question.
    public var approvalID: UUID
    /// When nobody answering counts as `on_timeout` (`pending_approvals.expires_at`).
    public var expiresAt: Date

    public init(approvalID: UUID, expiresAt: Date) {
        self.approvalID = approvalID
        self.expiresAt = expiresAt
    }
}

/// How a question was answered, and the event an Approval emits on either port (ADR 0040 §2 "Emits").
public struct ApprovalDecision: Sendable, Hashable {
    /// The `decision` field.
    public enum Outcome: String, CaseIterable, Sendable, Hashable, Codable {
        case approved
        case denied
        /// Nobody answered before `expires_at`; `on_timeout` picks the port.
        case timedOut = "timed_out"
    }

    /// Who answered: a channel-level identity, never a secret (ADR 0040 §2 `decided_by`).
    public struct Responder: Sendable, Hashable {
        /// The channel kind (`mac`, `slack`, `discord`, `teams`).
        public var channel: String
        /// The vendor's user id; `nil` on `mac` (macOS does not say who clicked).
        public var id: String?
        /// The vendor's display name.
        public var name: String?

        public init(channel: String, id: String?, name: String?) {
            self.channel = channel
            self.id = id
            self.name = name
        }

        /// A click on this Mac's notification.
        public static let mac = Responder(channel: "mac", id: nil, name: "This Mac")
    }

    public var outcome: Outcome
    /// `nil` on a timeout.
    public var decidedBy: Responder?
    public var decidedAt: Date
    /// Measured from the message being posted.
    public var waitedMilliseconds: Double
    /// Always `nil` in v1: buttons carry no free text (ADR 0040 §2).
    public var comment: String?
    /// The approval channel's slug the question went to.
    public var channel: String

    public init(
        outcome: Outcome,
        decidedBy: Responder?,
        decidedAt: Date,
        waitedMilliseconds: Double,
        comment: String? = nil,
        channel: String
    ) {
        self.outcome = outcome
        self.decidedBy = outcome == .timedOut ? nil : decidedBy
        self.decidedAt = decidedAt
        self.waitedMilliseconds = max(0, waitedMilliseconds.rounded())
        self.comment = comment
        self.channel = channel
    }

    /// The emitted event: `{ decision, decided_by, decided_at, waited_ms, comment, channel }`.
    public var event: JSONValue {
        let responder: JSONValue = decidedBy.map { responder in
            [
                "channel": .string(responder.channel),
                "id": responder.id.map(JSONValue.string) ?? .null,
                "name": responder.name.map(JSONValue.string) ?? .null,
            ]
        } ?? .null
        return [
            "decision": .string(outcome.rawValue),
            "decided_by": responder,
            "decided_at": .string(RunTime.iso(decidedAt)),
            "waited_ms": .number(waitedMilliseconds),
            "comment": comment.map(JSONValue.string) ?? .null,
            "channel": .string(channel),
        ]
    }

    /// The port the run leaves the Approval on: `approved`, `denied`, or `on_timeout`'s port on a timeout.
    public func port(onTimeout: ApprovalConfig.OnTimeout) -> Port {
        switch outcome {
        case .approved: .approved
        case .denied: .denied
        case .timedOut: onTimeout.port
        }
    }
}

/// The bounds and codes of approvals (ADR 0040 §2, §3). FlowServices enforces the bounds when it writes a
/// pending row; the engine owns the numbers so every package reads the same ones.
public enum Approvals {
    /// Pending approvals one Flow may hold; one more fails the step with ``Code/tooManyPending``.
    public static let maxPendingPerFlow = 32
    /// Pending approvals this Mac may hold across every Flow.
    public static let maxPendingPerMac = 256

    /// Stable snake_case codes of the approval path (ADR 0040 §2, §3).
    public enum Code {
        /// A new approval beyond ``maxPendingPerFlow`` or ``maxPendingPerMac``.
        public static let tooManyPending = "too_many_pending"
        /// `channel` names a slug no approval channel on this Mac has.
        public static let channelUnknown = "approval_channel_unknown"
        /// The channel could not be reached to post the question.
        public static let channelError = "approval_channel_error"
        /// A credential placeholder in the rendered question (Notify's rule, ADR 0026 §4).
        public static let credentialMisuse = "credential_misuse"
        /// Edit-time warning: a Flow called with Send to Flow `wait` contains an Approval.
        public static let inWaitedFlow = "approval_in_waited_flow"
    }
}

/// Why a `waiting` run is cancelled (ADR 0040 §3 "Resume"); the raw value is the run's error code.
public enum WaitingRunCancellation: String, CaseIterable, Sendable, Hashable {
    /// The user cancelled it (runs drawer).
    case cancelled
    /// Its Flow was disabled.
    case flowDisabled = "flow_disabled"
    /// Its Flow was deleted.
    case flowDeleted = "flow_deleted"

    var message: String {
        switch self {
        case .cancelled: "The run was cancelled while it waited for an approval."
        case .flowDisabled: "The Flow was disabled while the run waited for an approval."
        case .flowDeleted: "The Flow was deleted while the run waited for an approval."
        }
    }
}
