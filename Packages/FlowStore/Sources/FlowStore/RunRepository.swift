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
        try await uncancellableWrite { db in
            try RunRecord(run).save(db)
        }
    }

    func recordRunFinished(_ run: Run) async throws {
        try await uncancellableWrite { db in
            try RunRecord(run).save(db)
        }
    }

    /// Upserts the run row as `waiting` (ADR 0040 §3). Its executions and pending row are written separately.
    func recordRunWaiting(_ run: Run) async throws {
        try await uncancellableWrite { db in
            try RunRecord(run).save(db)
        }
    }

    /// Upserts the run row as `running` again; `started_at` is the run's own, unchanged (ADR 0040 §3).
    func recordRunResumed(_ run: Run) async throws {
        try await uncancellableWrite { db in
            try RunRecord(run).save(db)
        }
    }

    /// The run and its executions in start order, read in one transaction (ADR 0040 §3 "Resume").
    func loadRunTree(_ id: RunID) async throws -> RunTree? {
        try await database.read { db in
            guard let run = try RunRecord.fetchOne(db, key: id.description)?.toRun() else { return nil }
            return try RunTree(run: run, executions: Self.executions(of: id, db: db))
        }
    }

    func recordExecutionStarted(_ execution: ActionExecution) async throws {
        try await record(execution)
    }

    func recordExecutionFinished(_ execution: ActionExecution) async throws {
        try await record(execution)
    }

    /// Inserts or replaces the execution row; payloads over ``payloadLimit`` are truncated (PRD §9.1).
    private func record(_ execution: ActionExecution) async throws {
        let limit = payloadLimit
        try await uncancellableWrite { db in
            try ActionExecutionRecord(execution, payloadLimit: limit).save(db)
        }
    }

    /// A write that survives the caller's cancellation. The runner records a cancelled run's final
    /// `aborted` row from the cancelled task itself, and GRDB refuses to write from a cancelled task; an
    /// unstructured task does not inherit cancellation, so the history row always lands (ADR 0023 §6).
    private func uncancellableWrite<T: Sendable>(_ body: @escaping @Sendable (Database) throws -> T) async throws -> T {
        let database = database
        return try await Task { try await database.write(body) }.value
    }
}

/// A position in the runs drawer's ordering (`started_at DESC, id DESC`): the key of the last row of a page.
public struct RunCursor: Sendable, Hashable {
    /// The run's start instant.
    public let startedAt: Date
    /// The run's id, which breaks ties between runs that started in the same millisecond.
    public let id: RunID

    public init(startedAt: Date, id: RunID) {
        self.startedAt = startedAt
        self.id = id
    }

    /// The cursor that resumes after `run`.
    public init(run: Run) {
        self.init(startedAt: run.startedAt, id: run.id)
    }
}

// MARK: - Runs drawer queries (PRD §11.8, DESIGN §9)

public extension RunRepository {
    /// Runs, newest first, filtered as the runs drawer's filters are set (PRD §11.8: status, date, action type).
    ///
    /// Equivalent to ``runs(flowID:statuses:actionType:after:before:cursor:limit:)`` with one status and no
    /// cursor. `before` is strict, so it pages only when no two runs share a millisecond; use a ``RunCursor``
    /// to page without that caveat.
    func runs(
        flowID: FlowID? = nil,
        status: RunStatus? = nil,
        actionType: ActionType? = nil,
        before: Date? = nil,
        limit: Int = 50
    ) async throws -> [Run] {
        try await runs(
            flowID: flowID, statuses: status.map { [$0] }, actionType: actionType, before: before, limit: limit
        )
    }

    /// Runs, newest first (`started_at DESC, id DESC`), filtered as the runs drawer's filters are set.
    ///
    /// - Parameters:
    ///   - flowID: only this Flow's runs; `nil` for every Flow.
    ///   - statuses: only runs in one of these states; `nil` or empty for every state.
    ///   - actionType: only runs in which an action of this type executed.
    ///   - after: only runs started at or after this instant — the date filter's lower bound.
    ///   - before: only runs started strictly before this instant.
    ///   - cursor: only runs strictly after this row in the ordering: `started_at` earlier, or equal with a
    ///     smaller `id`. Pass ``RunCursor/init(run:)`` of the last row to fetch the next page without skipping
    ///     or repeating runs that share a millisecond.
    ///   - home: only runs of this home's Flows and of Flows not assigned to a home yet, as the window lists them
    ///     under the selected home (ADR 0041 §2, D-158); `nil` for every home.
    ///   - limit: the page size.
    func runs(
        flowID: FlowID? = nil,
        statuses: Set<RunStatus>? = nil,
        actionType: ActionType? = nil,
        after: Date? = nil,
        before: Date? = nil,
        cursor: RunCursor? = nil,
        home: HomeID? = nil,
        limit: Int = 50
    ) async throws -> [Run] {
        try await database.read { db in
            var request = RunRecord.all()
            if let flowID {
                request = request.filter(Column("flow_id") == flowID.description)
            }
            if let home {
                request = request.filter(
                    sql: "flow_id IN (SELECT id FROM flows WHERE home_id = ? OR home_id IS NULL)",
                    arguments: [home.rawValue]
                )
            }
            if let statuses, statuses.isEmpty == false {
                request = request.filter(statuses.map(\.rawValue).contains(Column("status")))
            }
            if let actionType {
                request = request.filter(
                    sql: "EXISTS (SELECT 1 FROM action_executions e WHERE e.run_id = runs.id AND e.action_type = ?)",
                    arguments: [actionType.rawValue]
                )
            }
            if let after {
                request = request.filter(Column("started_at") >= StoreTimestamp.string(from: after))
            }
            if let before {
                request = request.filter(Column("started_at") < StoreTimestamp.string(from: before))
            }
            if let cursor {
                let started = StoreTimestamp.string(from: cursor.startedAt)
                request = request.filter(
                    sql: "(started_at < ?) OR (started_at = ? AND id < ?)",
                    arguments: [started, started, cursor.id.description]
                )
            }
            return try request.order(Column("started_at").desc, Column("id").desc).limit(max(0, limit))
                .fetchAll(db).map { try $0.toRun() }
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
            try Self.executions(of: runID, db: db)
        }
    }

    /// Runs paused at an Approval (ADR 0040 §3), oldest first; only `flowID`'s when given.
    func waitingRuns(flowID: FlowID? = nil) async throws -> [Run] {
        try await database.read { db in
            var request = RunRecord.filter(Column("status") == RunStatus.waiting.rawValue)
            if let flowID {
                request = request.filter(Column("flow_id") == flowID.description)
            }
            return try request.order(Column("started_at"), Column("id")).fetchAll(db).map { try $0.toRun() }
        }
    }

    /// How many runs are `waiting` (`RuntimeStatus.waitingRuns`, ADR 0040 §3); only `flowID`'s when given.
    func waitingRunCount(flowID: FlowID? = nil) async throws -> Int {
        try await database.read { db in
            var request = RunRecord.filter(Column("status") == RunStatus.waiting.rawValue)
            if let flowID {
                request = request.filter(Column("flow_id") == flowID.description)
            }
            return try request.fetchCount(db)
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

extension RunRepository {
    /// A run's executions in start order (retries after their earlier attempts), inside a caller's transaction.
    static func executions(of runID: RunID, db: Database) throws -> [ActionExecution] {
        try ActionExecutionRecord
            .filter(Column("run_id") == runID.description)
            .order(sql: "started_at, attempt, rowid")
            .fetchAll(db)
            .map { try $0.toExecution() }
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
    /// A `waiting` run, its `waiting` execution and the rest of its tree are left alone: waiting is what a run
    /// paused at an Approval survives a relaunch in (ADR 0040 §3).
    ///
    /// - Returns: the number of runs marked.
    @discardableResult
    func markInterruptedRuns(at now: Date) async throws -> Int {
        let stamp = StoreTimestamp.string(from: now)
        let error = Self.appRestartError.storedJSON
        return try await database.write { db in
            try db.execute(
                sql: """
                UPDATE action_executions SET status = ?, finished_at = ?
                WHERE status = ? AND run_id NOT IN (SELECT id FROM runs WHERE status = ?)
                """,
                arguments: [
                    ExecutionStatus.cancelled.rawValue, stamp, ExecutionStatus.running.rawValue,
                    RunStatus.waiting.rawValue,
                ]
            )
            try db.execute(
                sql: "UPDATE runs SET status = ?, finished_at = ?, error = ? WHERE status = ?",
                arguments: [RunStatus.aborted.rawValue, stamp, error, RunStatus.running.rawValue]
            )
            return db.changesCount
        }
    }
}
