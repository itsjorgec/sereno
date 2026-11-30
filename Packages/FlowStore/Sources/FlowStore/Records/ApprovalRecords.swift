// ApprovalChannelRecord, PendingApproval — the rows of `approval_channels` and `pending_approvals`
// (ADR 0040 §3, §4; migration v012).
import FlowEngine
import Foundation

/// One approval channel (ADR 0040 §4): where an Approval's question is posted and from where its answer comes.
///
/// `config` is a JSON object of channel ids, user ids, a public key and **credential names**; never a secret
/// (ADR 0019). Which keys a kind reads is FlowServices' business; the store keeps the object as given.
public struct ApprovalChannelRecord: Sendable, Hashable {
    /// The channel kinds (ADR 0040 §4). `teams` is designed but built later; the store accepts it already.
    public enum Kind: String, CaseIterable, Sendable, Hashable, Codable {
        case mac
        case slack
        case discord
        case teams
    }

    /// The fixed id of the built-in `mac` channel, seeded by v012 on every Mac.
    /// `5E2E0A00-0000-4000-8000-000000000001`.
    public static let macChannelID = UUID(uuid: (
        0x5E, 0x2E, 0x0A, 0x00, 0x00, 0x00, 0x40, 0x00, 0x80, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01
    ))
    /// The built-in channel's slug, the Approval action's default `channel` (``ApprovalConfig/macChannel``).
    public static let macChannelSlug = ApprovalConfig.macChannel
    /// The built-in channel's name as seeded.
    public static let macChannelName = "This Mac"
    /// The longest slug the store accepts.
    public static let maxSlugLength = 64

    public var id: UUID
    /// Lower-case letters, digits, `_` and `-`, starting with a letter or digit (``isValidSlug(_:)``); unique.
    public var slug: String
    public var kind: Kind
    public var name: String
    public var enabled: Bool
    /// A JSON object; credential names only, never a secret.
    public var config: JSONValue
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        slug: String,
        kind: Kind,
        name: String,
        enabled: Bool = true,
        config: JSONValue = .object([:]),
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.slug = slug
        self.kind = kind
        self.name = name
        self.enabled = enabled
        self.config = config
        self.createdAt = StoreTimestamp.normalized(createdAt)
        self.updatedAt = StoreTimestamp.normalized(updatedAt)
    }

    /// Whether this is the built-in `mac` channel.
    public var isBuiltIn: Bool {
        id == Self.macChannelID
    }

    /// `^[a-z0-9][a-z0-9_-]*$`, at most ``maxSlugLength`` characters (ADR 0040 §2's example is `slack-home`).
    public static func isValidSlug(_ slug: String) -> Bool {
        guard let first = slug.unicodeScalars.first, slug.unicodeScalars.count <= maxSlugLength else { return false }
        let lower = Unicode.Scalar("a") ... Unicode.Scalar("z")
        let digit = Unicode.Scalar("0") ... Unicode.Scalar("9")
        guard lower.contains(first) || digit.contains(first) else { return false }
        return slug.unicodeScalars.allSatisfy { lower.contains($0) || digit.contains($0) || $0 == "_" || $0 == "-" }
    }
}

/// One `pending_approvals` row (ADR 0040 §3 "The pending row"): the question a `waiting` run asked.
///
/// Runtime state: it is in no export, backup or diagnostics document. It holds the SHA-256 of the one-time
/// token (``tokenHash``, 32 bytes), never the token, and never a secret.
public struct PendingApproval: Sendable, Hashable {
    /// `pending | answered | timed_out | cancelled`.
    public enum State: String, CaseIterable, Sendable, Hashable {
        case pending
        case answered
        case timedOut = "timed_out"
        case cancelled
    }

    /// The rendered button titles.
    public struct Labels: Sendable, Hashable {
        public var approve: String
        public var deny: String

        public init(approve: String, deny: String) {
            self.approve = approve
            self.deny = deny
        }

        var json: JSONValue {
            ["approve": .string(approve), "deny": .string(deny)]
        }

        init(json: JSONValue?) {
            approve = json?["approve"]?.stringValue ?? "Approve"
            deny = json?["deny"]?.stringValue ?? "Deny"
        }
    }

    /// The byte length of ``tokenHash`` (SHA-256).
    public static let tokenHashLength = 32

    public var id: UUID
    public var runID: RunID
    public var executionID: ExecutionID
    public var flowID: FlowID
    public var flowVersion: Int
    /// The ``ApprovalChannelRecord/id`` the question went to.
    public var channelID: UUID
    /// SHA-256 of the one-time token: exactly ``tokenHashLength`` bytes.
    public var tokenHash: Data
    public var requestedAt: Date
    public var expiresAt: Date
    public var onTimeout: ApprovalConfig.OnTimeout
    /// Vendor user ids who may answer (the config's, else the channel's); empty on `mac`.
    public var responders: [String]
    public var renderedTitle: String?
    public var renderedBody: String?
    public var labels: Labels
    /// Where the vendor message is (Slack `channel` + `ts`, Discord `channel_id` + `message_id`, …); `nil`
    /// until the channel has posted.
    public var messageRef: JSONValue?
    public var state: State
    /// `nil` while pending and on a cancelled row.
    public var decision: ApprovalDecision.Outcome?
    /// `nil` while pending, on a timeout and on a cancelled row.
    public var decidedBy: ApprovalDecision.Responder?
    /// When it was answered, cancelled, or (on a timeout) `expiresAt`.
    public var decidedAt: Date?
    /// Always `nil` in v1 (ADR 0040 §2).
    public var comment: String?
    /// How many answers from someone not on ``responders`` were refused (ADR 0040 §3).
    public var refusedResponders: Int

    public init(
        id: UUID = UUID(),
        runID: RunID,
        executionID: ExecutionID,
        flowID: FlowID,
        flowVersion: Int,
        channelID: UUID,
        tokenHash: Data,
        requestedAt: Date,
        expiresAt: Date,
        onTimeout: ApprovalConfig.OnTimeout = .denied,
        responders: [String] = [],
        renderedTitle: String? = nil,
        renderedBody: String? = nil,
        labels: Labels = Labels(approve: "Approve", deny: "Deny"),
        messageRef: JSONValue? = nil,
        state: State = .pending,
        decision: ApprovalDecision.Outcome? = nil,
        decidedBy: ApprovalDecision.Responder? = nil,
        decidedAt: Date? = nil,
        comment: String? = nil,
        refusedResponders: Int = 0
    ) {
        self.id = id
        self.runID = runID
        self.executionID = executionID
        self.flowID = flowID
        self.flowVersion = flowVersion
        self.channelID = channelID
        self.tokenHash = tokenHash
        self.requestedAt = StoreTimestamp.normalized(requestedAt)
        self.expiresAt = StoreTimestamp.normalized(expiresAt)
        self.onTimeout = onTimeout
        self.responders = responders
        self.renderedTitle = renderedTitle
        self.renderedBody = renderedBody
        self.labels = labels
        self.messageRef = messageRef
        self.state = state
        self.decision = decision
        self.decidedBy = decidedBy
        self.decidedAt = decidedAt.map(StoreTimestamp.normalized)
        self.comment = comment
        self.refusedResponders = refusedResponders
    }

    /// The engine's handle for this row.
    public var handle: ApprovalHandle {
        ApprovalHandle(approvalID: id, expiresAt: expiresAt)
    }
}

extension ApprovalDecision.Responder {
    /// `{ "channel", "id", "name" }`, the `decided_by` column and event field (ADR 0040 §2).
    var storedJSON: JSONValue {
        [
            "channel": .string(channel),
            "id": id.map(JSONValue.string) ?? .null,
            "name": name.map(JSONValue.string) ?? .null,
        ]
    }

    init?(storedJSON json: JSONValue?) {
        guard let json, let channel = json["channel"]?.stringValue else { return nil }
        self.init(channel: channel, id: json["id"]?.stringValue, name: json["name"]?.stringValue)
    }
}
