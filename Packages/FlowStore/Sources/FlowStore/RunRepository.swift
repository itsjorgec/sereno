// RunRepository — run history over SQLite: the runner's RunStore and the runs drawer's queries
// (PRD §9.1, §11.8; ADR 0023 §4, §6; DESIGN §9).
import FlowEngine
import Foundation
import GRDB

/// The SQLite ``RunStore`` the runner records into, plus the queries the runs drawer needs (PRD §9.1,
/// §11.8; ADR 0023 §6) and the store-side jobs ADR 0023 assigns it: launch recovery
/// (``markInterruptedRuns(at:)``) and retention (``prune(olderThan:maxBytes:)``).
///
/// Every `RunStore` call is one short write transaction; the runner awaits each before it proceeds.
/// A run's `flow_id` must name a saved Flow (`runs.flow_id` is a foreign key), which is always true for a
/// triggered run; "Test this action" records nothing (D-24) and uses `InMemoryRunStore`.
public struct RunRepository: RunStore, Sendable {
    /// The database the history lives in.
    public let database: AppDatabase

    /// The byte cap applied to stored payloads (PRD §9.1: 256 KB). Injectable for tests.
    public let payloadLimit: Int

    public init(database: AppDatabase, payloadLimit: Int = PayloadTruncation.limitBytes) {
        self.database = database
        self.payloadLimit = payloadLimit
    }
}

// MARK: - RunStore

public extension RunRepository {
    func recordRunStarted(_ run: Run) async throws {
        try await database.write { db in
            try RunRecord(run).save(db)
        }
    }

    func recordRunFinished(_ run: Run) async throws {
        try await database.write { db in
            try RunRecord(run).save(db)
        }
    }

    func recordExecutionStarted(_ execution: ActionExecution) async throws {
        try await record(execution)
    }

    func recordExecutionFinished(_ execution: ActionExecution) async throws {
        try await record(execution)
    }

    /// Inserts or replaces the execution row, stamping the action's type.
    ///
    /// ``ActionExecution`` carries no ``ActionType``, so it is read from `actions` by id; if the action has
    /// since been deleted the type already on the row (from the start record) is kept.
    private func record(_ execution: ActionExecution) async throws {
        let limit = payloadLimit
        try await database.write { db in
            let current = try String.fetchOne(
                db,
                sql: "SELECT type FROM actions WHERE id = ?",
                arguments: [execution.actionID.description]
            )
            let previous = try String.fetchOne(
                db,
                sql: "SELECT action_type FROM action_executions WHERE id = ?",
                arguments: [execution.id.description]
            )
            let type = (current ?? previous).flatMap(ActionType.init(rawValue:))
            try ActionExecutionRecord(execution, actionType: type, payloadLimit: limit).save(db)
        }
    }
}

// MARK: - Runs drawer queries (PRD §11.8, DESIGN §9)

public extension RunRepository {
    /// Runs, newest first, filtered as the runs drawer's filters are set (PRD §11.8: status, date, action type).
    ///
    /// - Parameters:
    ///   - flowID: only this Flow's runs; `nil` for every Flow.
    ///   - status: only runs in this state.
    ///   - actionType: only runs in which an action of this type executed.
    ///   - before: only runs started strictly before this instant — the date filter, and the paging cursor
    ///     (pass the last row's `startedAt` to fetch the next page).
    ///   - limit: the page size.
    func runs(
        flowID: FlowID? = nil,
        status: RunStatus? = nil,
        actionType: ActionType? = nil,
        before: Date? = nil,
        limit: Int = 50
    ) async throws -> [Run] {
        try await database.read { db in
            var request = RunRecord.all()
            if let flowID {
                request = request.filter(Column("flow_id") == flowID.description)
            }
            if let status {
                request = request.filter(Column("status") == status.rawValue)
            }
            if let actionType {
                request = request.filter(
                    sql: "EXISTS (SELECT 1 FROM action_executions e WHERE e.run_id = runs.id AND e.action_type = ?)",
                    arguments: [actionType.rawValue]
                )
            }
            if let before {
                request = request.filter(Column("started_at") < StoreTimestamp.string(from: before))
            }
            return try request.order(Column("started_at").desc).limit(max(0, limit)).fetchAll(db)
                .map { try $0.toRun() }
        }
    }

    /// The run with `id`, or `nil`.
    func run(id: RunID) async throws -> Run? {
        try await database.read { db in
            try RunRecord.fetchOne(db, key: id.description)?.toRun()
        }
    }

    /// A run's executions in start order (retries after their earlier attempts) — the tree's nodes; each
    /// one's `parentExecutionID` and `port` give its edges (ADR 0023 §6, DESIGN §9).
    func executions(of runID: RunID) async throws -> [ActionExecution] {
        try await database.read { db in
            try ActionExecutionRecord
                .filter(Column("run_id") == runID.description)
                .order(sql: "started_at, attempt, rowid")
                .fetchAll(db)
                .map { try $0.toExecution() }
        }
    }

    /// The distinct action types that executed in a run, in ``ActionType/allCases`` order — the run row's
    /// type chips and the source of the "action type" filter's values (PRD §11.8).
    func actionTypes(executedIn runID: RunID) async throws -> [ActionType] {
        let raw = try await database.read { db in
            try String.fetchSet(
                db,
                sql: "SELECT DISTINCT action_type FROM action_executions WHERE run_id = ? AND action_type IS NOT NULL",
                arguments: [runID.description]
            )
        }
        return ActionType.allCases.filter { raw.contains($0.rawValue) }
    }
}

// MARK: - Launch recovery (ADR 0023 §4, PRD §7.2 A5)

public extension RunRepository {
    /// The error recorded on a run that was still `running` when the app last quit (ADR 0023 §4).
    static let appRestartError = RunError(
        code: ActionError.RunnerCode.appRestart,
        message: "Sereno quit while this run was in progress."
    )

    /// Ends every run left `running` by a previous launch: the run becomes `aborted` with error
    /// `app_restart` and `finished_at = now`; every `running` execution becomes `cancelled` with
    /// `finished_at = now` (ADR 0023 §4, PRD §7.2 A5). Call once at launch, before any trigger is armed.
    ///
    /// - Returns: the number of runs marked.
    @discardableResult
    func markInterruptedRuns(at now: Date) async throws -> Int {
        let stamp = StoreTimestamp.string(from: now)
        let error = Self.appRestartError.storedJSON
        return try await database.write { db in
            try db.execute(
                sql: "UPDATE action_executions SET status = ?, finished_at = ? WHERE status = ?",
                arguments: [ExecutionStatus.cancelled.rawValue, stamp, ExecutionStatus.running.rawValue]
            )
            try db.execute(
                sql: "UPDATE runs SET status = ?, finished_at = ?, error = ? WHERE status = ?",
                arguments: [RunStatus.aborted.rawValue, stamp, error, RunStatus.running.rawValue]
            )
            return db.changesCount
        }
    }
}
