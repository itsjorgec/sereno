// ApprovalRepository — the pending row of a waiting run (ADR 0040 §3, §8; migration v012).
import FlowEngine
import Foundation
import GRDB

/// Reads and writes `pending_approvals`. Each call is one transaction; values are always bound parameters.
///
/// The store keeps the SHA-256 of the token, never the token: FlowServices hashes what a button carries and
/// looks the row up with ``approval(tokenHash:)`` (the constant-time comparison is FlowServices' job). Every state
/// change is a single `UPDATE … WHERE state = 'pending'`, so of two answers racing through the tunnel exactly
/// one wins (``answer(tokenHash:decision:decidedBy:at:comment:)``). The table is runtime state and appears in no
/// export, backup or diagnostics document; only counts leave it (``counts(since:)``).
public struct ApprovalRepository: Sendable {
    /// The database the rows live in.
    public let database: AppDatabase

    public init(database: AppDatabase) {
        self.database = database
    }
}

/// An approval write the repository refused.
public enum ApprovalRepositoryError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The Flow already holds ``Approvals/maxPendingPerFlow`` pending approvals, or the Mac
    /// ``Approvals/maxPendingPerMac`` (code ``Approvals/Code/tooManyPending``).
    case tooManyPending
    /// `tokenHash` is not ``PendingApproval/tokenHashLength`` bytes.
    case invalidTokenHash
    /// ``ApprovalRepository/answer(tokenHash:decision:decidedBy:at:comment:)`` was given `timed_out`.
    case invalidDecision

    public var description: String {
        switch self {
        case .tooManyPending: "Too many approvals are waiting for an answer."
        case .invalidTokenHash: "An approval token hash must be 32 bytes."
        case .invalidDecision: "An answer is approved or denied; a timeout is recorded by expiring the approval."
        }
    }
}

/// What an attempt to resolve a pending row found (ADR 0040 §3 "An answer is accepted once").
public enum ApprovalResolution: Sendable, Hashable {
    /// This call resolved the row; the row as it now stands.
    case resolved(PendingApproval)
    /// The row was already answered, timed out or cancelled; the row as it stands ("Already answered by …").
    case alreadyResolved(PendingApproval)
    /// The row is still pending but `expires_at` has passed: the answer came too late and the caller expires
    /// it (``ApprovalRepository/expire(id:)``).
    case expired(PendingApproval)
    /// No row has this token hash or id. The caller answers it as it answers ``alreadyResolved(_:)``.
    case unknown
}

/// Counts for `RuntimeStatus.approvals` and the diagnostics `approvals` block (ADR 0040 §8): numbers only.
public struct ApprovalCounts: Sendable, Hashable {
    /// Rows still pending.
    public var pending: Int
    /// Rows answered (approved or denied) at or after the window's start.
    public var answered: Int
    /// Rows timed out at or after the window's start.
    public var timedOut: Int
    /// Refused answers on rows requested at or after the window's start.
    public var refused: Int

    public init(pending: Int, answered: Int, timedOut: Int, refused: Int) {
        self.pending = pending
        self.answered = answered
        self.timedOut = timedOut
        self.refused = refused
    }
}

// MARK: - Writing

public extension ApprovalRepository {
    /// Inserts a new pending row, refusing it when the Flow already holds `maxPerFlow` pending rows or the Mac
    /// `maxPerMac` (ADR 0040 §3 "Bounds"), checked in the same transaction.
    ///
    /// - Throws: ``ApprovalRepositoryError/tooManyPending``, ``ApprovalRepositoryError/invalidTokenHash``.
    func insert(
        _ approval: PendingApproval,
        maxPerFlow: Int = Approvals.maxPendingPerFlow,
        maxPerMac: Int = Approvals.maxPendingPerMac
    ) async throws {
        guard approval.tokenHash.count == PendingApproval.tokenHashLength else {
            throw ApprovalRepositoryError.invalidTokenHash
        }
        try await database.write { db in
            let pending = State.pending.rawValue
            let forFlow = try Int.fetchOne(
                db, sql: "SELECT count(*) FROM pending_approvals WHERE flow_id = ? AND state = ?",
                arguments: [approval.flowID.description, pending]
            ) ?? 0
            let forMac = try Int.fetchOne(
                db, sql: "SELECT count(*) FROM pending_approvals WHERE state = ?", arguments: [pending]
            ) ?? 0
            guard forFlow < maxPerFlow, forMac < maxPerMac else { throw ApprovalRepositoryError.tooManyPending }
            try Self.insert(approval, db: db)
        }
    }

    /// Stores where the channel posted the question (`message_ref`); returns whether the row exists.
    @discardableResult
    func setMessageRef(id: UUID, to messageRef: JSONValue?) async throws -> Bool {
        try await database.write { db in
            try db.execute(
                sql: "UPDATE pending_approvals SET message_ref = ? WHERE id = ?",
                arguments: [messageRef, id.uuidString]
            )
            return db.changesCount > 0
        }
    }

    /// Resolves the pending row whose token hashes to `tokenHash` as `decision`, once: a single
    /// `UPDATE … WHERE state = 'pending' AND expires_at > at`. Only the first of several racing calls returns
    /// ``ApprovalResolution/resolved(_:)``.
    ///
    /// - Throws: ``ApprovalRepositoryError/invalidDecision`` for `timed_out` (use ``expire(id:)``).
    func answer(
        tokenHash: Data,
        decision: ApprovalDecision.Outcome,
        decidedBy: ApprovalDecision.Responder?,
        at now: Date,
        comment: String? = nil
    ) async throws -> ApprovalResolution {
        try await answer(where: ("token_hash = ?", [tokenHash]), decision, decidedBy, now, comment)
    }

    /// ``answer(tokenHash:decision:decidedBy:at:comment:)`` by row id (the Mac notification's path keeps the
    /// token too; this exists for FlowServices code that already holds the row).
    func answer(
        id: UUID,
        decision: ApprovalDecision.Outcome,
        decidedBy: ApprovalDecision.Responder?,
        at now: Date,
        comment: String? = nil
    ) async throws -> ApprovalResolution {
        try await answer(where: ("id = ?", [id.uuidString]), decision, decidedBy, now, comment)
    }

    /// Resolves a pending row `timed_out` with `decided_at = expires_at` (ADR 0040 §3 "Timeouts"), whenever it is
    /// called: a relaunch after the deadline records the same instant an awake app would have. A row whose
    /// deadline has not passed is expired too; the caller decides when.
    func expire(id: UUID) async throws -> ApprovalResolution {
        try await database.write { db in
            try db.execute(
                sql: """
                UPDATE pending_approvals SET state = ?, decision = ?, decided_by = NULL, decided_at = expires_at
                WHERE id = ? AND state = ?
                """,
                arguments: [State.timedOut.rawValue, Outcome.timedOut.rawValue, id.uuidString, State.pending.rawValue]
            )
            return try Self.resolution(won: db.changesCount > 0, where: ("id = ?", [id.uuidString]), db: db)
        }
    }

    /// Expires every pending row whose `expires_at` is at or before `now`, in one transaction, and returns them
    /// as stored, by deadline: what launch, wake and a clock change reconcile (ADR 0040 §3).
    func expireDue(at now: Date) async throws -> [PendingApproval] {
        let stamp = StoreTimestamp.string(from: now)
        return try await database.write { db in
            let ids = try String.fetchAll(
                db, sql: "SELECT id FROM pending_approvals WHERE state = ? AND expires_at <= ? ORDER BY expires_at, id",
                arguments: [State.pending.rawValue, stamp]
            )
            try db.execute(
                sql: """
                UPDATE pending_approvals SET state = ?, decision = ?, decided_by = NULL, decided_at = expires_at
                WHERE state = ? AND expires_at <= ?
                """,
                arguments: [State.timedOut.rawValue, Outcome.timedOut.rawValue, State.pending.rawValue, stamp]
            )
            return try ids.compactMap { try Self.fetchOne(db, where: ("id = ?", [$0])) }
        }
    }

    /// Cancels the pending row `id` (`decided_at = now`, no decision); see ``ApprovalResolution``.
    func cancel(id: UUID, at now: Date) async throws -> ApprovalResolution {
        try await database.write { db in
            try Self.cancel(where: ("id = ?", [id.uuidString]), now: now, db: db)
            return try Self.resolution(won: db.changesCount > 0, where: ("id = ?", [id.uuidString]), db: db)
        }
    }

    /// Cancels every pending row of a run (the runs drawer's Cancel) and returns the rows it cancelled.
    func cancel(runID: RunID, at now: Date) async throws -> [PendingApproval] {
        try await cancelAll(where: ("run_id = ?", [runID.description]), now: now)
    }

    /// Cancels every pending row of a Flow (disabled or deleted, ADR 0040 §3) and returns the rows it cancelled.
    func cancel(flowID: FlowID, at now: Date) async throws -> [PendingApproval] {
        try await cancelAll(where: ("flow_id = ?", [flowID.description]), now: now)
    }

    /// Counts one refused answer (a responder not on the list) on the row with `tokenHash`, whatever its state;
    /// returns whether the row exists. The id of who tried is never stored (ADR 0040 §3).
    @discardableResult
    func recordRefusedResponder(tokenHash: Data) async throws -> Bool {
        try await database.write { db in
            try db.execute(
                sql: "UPDATE pending_approvals SET refused_responders = refused_responders + 1 WHERE token_hash = ?",
                arguments: [tokenHash]
            )
            return db.changesCount > 0
        }
    }
}

// MARK: - Reading

public extension ApprovalRepository {
    /// The row with `id`, or `nil`.
    func approval(id: UUID) async throws -> PendingApproval? {
        try await database.read { db in
            try Self.fetchOne(db, where: ("id = ?", [id.uuidString]))
        }
    }

    /// The row whose token hashes to `tokenHash` (any state), or `nil`.
    func approval(tokenHash: Data) async throws -> PendingApproval? {
        try await database.read { db in
            try Self.fetchOne(db, where: ("token_hash = ?", [tokenHash]))
        }
    }

    /// The rows of a run, oldest request first.
    func approvals(runID: RunID) async throws -> [PendingApproval] {
        try await database.read { db in
            try Self.fetchAll(db, where: ("run_id = ?", [runID.description]))
        }
    }

    /// Pending rows, by deadline (what the coordinator arms timers for at launch); only `flowID`'s when given.
    func pending(flowID: FlowID? = nil) async throws -> [PendingApproval] {
        try await database.read { db in
            if let flowID {
                return try Self.fetchAll(
                    db, where: ("state = ? AND flow_id = ?", [State.pending.rawValue, flowID.description]),
                    order: "expires_at, id"
                )
            }
            return try Self.fetchAll(db, where: ("state = ?", [State.pending.rawValue]), order: "expires_at, id")
        }
    }

    /// Pending rows on this Mac, or only `flowID`'s.
    func pendingCount(flowID: FlowID? = nil) async throws -> Int {
        try await database.read { db in
            if let flowID {
                return try Int.fetchOne(
                    db, sql: "SELECT count(*) FROM pending_approvals WHERE state = ? AND flow_id = ?",
                    arguments: [State.pending.rawValue, flowID.description]
                ) ?? 0
            }
            return try Int.fetchOne(
                db, sql: "SELECT count(*) FROM pending_approvals WHERE state = ?", arguments: [State.pending.rawValue]
            ) ?? 0
        }
    }

    /// Pending rows per Flow; Flows with none are absent.
    func pendingCountsByFlow() async throws -> [FlowID: Int] {
        try await database.read { db in
            let rows = try Row.fetchAll(
                db, sql: "SELECT flow_id, count(*) AS n FROM pending_approvals WHERE state = ? GROUP BY flow_id",
                arguments: [State.pending.rawValue]
            )
            var counts: [FlowID: Int] = [:]
            for row in rows {
                let id = try FlowID(uuid: StoredValue.uuid(row["flow_id"], Self.table, "flow_id"))
                counts[id] = row["n"]
            }
            return counts
        }
    }

    /// The counts block (ADR 0040 §8) for the window starting at `start` (24 hours before now, in the app).
    func counts(since start: Date) async throws -> ApprovalCounts {
        let stamp = StoreTimestamp.string(from: start)
        return try await database.read { db in
            let row = try Row.fetchOne(
                db,
                sql: """
                SELECT
                    coalesce(sum(state = 'pending'), 0) AS pending,
                    coalesce(sum(state = 'answered' AND decided_at >= ?), 0) AS answered,
                    coalesce(sum(state = 'timed_out' AND decided_at >= ?), 0) AS timed_out,
                    coalesce(sum(CASE WHEN requested_at >= ? THEN refused_responders ELSE 0 END), 0) AS refused
                FROM pending_approvals
                """,
                arguments: [stamp, stamp, stamp]
            )
            return ApprovalCounts(
                pending: row?["pending"] ?? 0,
                answered: row?["answered"] ?? 0,
                timedOut: row?["timed_out"] ?? 0,
                refused: row?["refused"] ?? 0
            )
        }
    }
}

// MARK: - Rows

private extension ApprovalRepository {
    typealias State = PendingApproval.State
    typealias Outcome = ApprovalDecision.Outcome
    typealias Condition = (sql: String, arguments: StatementArguments)

    static let table = "pending_approvals"

    func answer(
        where condition: Condition,
        _ decision: Outcome,
        _ decidedBy: ApprovalDecision.Responder?,
        _ now: Date,
        _ comment: String?
    ) async throws -> ApprovalResolution {
        guard decision != .timedOut else { throw ApprovalRepositoryError.invalidDecision }
        let stamp = StoreTimestamp.string(from: now)
        return try await database.write { db in
            try db.execute(
                sql: """
                UPDATE pending_approvals SET state = ?, decision = ?, decided_by = ?, decided_at = ?, comment = ?
                WHERE \(condition.sql) AND state = ? AND expires_at > ?
                """,
                arguments: [State.answered.rawValue, decision.rawValue, decidedBy?.storedJSON, stamp, comment]
                    + condition.arguments + [State.pending.rawValue, stamp]
            )
            return try Self.resolution(won: db.changesCount > 0, where: condition, db: db)
        }
    }

    func cancelAll(where condition: Condition, now: Date) async throws -> [PendingApproval] {
        try await database.write { db in
            let ids = try String.fetchAll(
                db,
                sql: "SELECT id FROM pending_approvals WHERE \(condition.sql) AND state = ? ORDER BY requested_at, id",
                arguments: condition.arguments + [State.pending.rawValue]
            )
            try Self.cancel(where: condition, now: now, db: db)
            return try ids.compactMap { try Self.fetchOne(db, where: ("id = ?", [$0])) }
        }
    }

    static func cancel(where condition: Condition, now: Date, db: Database) throws {
        try db.execute(
            sql: """
            UPDATE pending_approvals SET state = ?, decision = NULL, decided_by = NULL, decided_at = ?
            WHERE \(condition.sql) AND state = ?
            """,
            arguments: [State.cancelled.rawValue, StoreTimestamp.string(from: now)] + condition.arguments
                + [State.pending.rawValue]
        )
    }

    static func resolution(won: Bool, where condition: Condition, db: Database) throws -> ApprovalResolution {
        guard let row = try fetchOne(db, where: condition) else { return .unknown }
        if won {
            return .resolved(row)
        }
        return row.state == .pending ? .expired(row) : .alreadyResolved(row)
    }

    static func insert(_ approval: PendingApproval, db: Database) throws {
        try db.execute(sql: """
        INSERT INTO pending_approvals (
            id, run_id, execution_id, flow_id, flow_version, channel_id, token_hash, requested_at, expires_at,
            on_timeout, responders, rendered_title, rendered_body, labels, message_ref, state, decision, decided_by,
            decided_at, comment, refused_responders
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """, arguments: [
            approval.id.uuidString, approval.runID.description, approval.executionID.description,
            approval.flowID.description, approval.flowVersion, approval.channelID.uuidString, approval.tokenHash,
            StoreTimestamp.string(from: approval.requestedAt), StoreTimestamp.string(from: approval.expiresAt),
            approval.onTimeout.rawValue, JSONValue.array(approval.responders.map(JSONValue.string)),
            approval.renderedTitle, approval.renderedBody, approval.labels.json, approval.messageRef,
            approval.state.rawValue, approval.decision?.rawValue, approval.decidedBy?.storedJSON,
            approval.decidedAt.map(StoreTimestamp.string(from:)), approval.comment, approval.refusedResponders,
        ])
    }

    static func fetchOne(_ db: Database, where condition: Condition) throws -> PendingApproval? {
        try fetchAll(db, where: condition, order: "id").first
    }

    static func fetchAll(
        _ db: Database, where condition: Condition, order: String = "requested_at, id"
    ) throws -> [PendingApproval] {
        try Row.fetchAll(
            db, sql: "SELECT * FROM pending_approvals WHERE \(condition.sql) ORDER BY \(order)",
            arguments: condition.arguments
        ).map(approval(from:))
    }

    static func approval(from row: Row) throws -> PendingApproval {
        let responders: JSONValue? = row["responders"]
        let labels: JSONValue? = row["labels"]
        let decidedBy: JSONValue? = row["decided_by"]
        let decision: String? = row["decision"]
        let decidedAt: String? = row["decided_at"]
        return try PendingApproval(
            id: StoredValue.uuid(row["id"], table, "id"),
            runID: RunID(uuid: StoredValue.uuid(row["run_id"], table, "run_id")),
            executionID: ExecutionID(uuid: StoredValue.uuid(row["execution_id"], table, "execution_id")),
            flowID: FlowID(uuid: StoredValue.uuid(row["flow_id"], table, "flow_id")),
            flowVersion: row["flow_version"],
            channelID: StoredValue.uuid(row["channel_id"], table, "channel_id"),
            tokenHash: row["token_hash"],
            requestedAt: StoredValue.date(row["requested_at"], table, "requested_at"),
            expiresAt: StoredValue.date(row["expires_at"], table, "expires_at"),
            onTimeout: StoredValue.value(ApprovalConfig.OnTimeout.self, row["on_timeout"], table, "on_timeout"),
            responders: responders?.arrayValue?.compactMap(\.stringValue) ?? [],
            renderedTitle: row["rendered_title"],
            renderedBody: row["rendered_body"],
            labels: PendingApproval.Labels(json: labels),
            messageRef: row["message_ref"],
            state: StoredValue.value(State.self, row["state"], table, "state"),
            decision: decision.map { try StoredValue.value(Outcome.self, $0, table, "decision") },
            decidedBy: ApprovalDecision.Responder(storedJSON: decidedBy),
            decidedAt: decidedAt.map { try StoredValue.date($0, table, "decided_at") },
            comment: row["comment"],
            refusedResponders: row["refused_responders"]
        )
    }
}
