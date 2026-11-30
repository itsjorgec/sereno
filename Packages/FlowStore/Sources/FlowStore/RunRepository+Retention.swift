// RunRepository retention — pruning run history by age and by size (PRD §9.1; ADR 0023 §6).
import FlowEngine
import Foundation
import GRDB

/// What one retention pass deleted (PRD §9.1).
public struct PruneResult: Sendable, Hashable {
    /// Runs deleted, by age and by size together.
    public var runsDeleted: Int
    /// Executions deleted with them (by cascade).
    public var executionsDeleted: Int
    /// Payload bytes left afterwards, as measured by ``RunRepository/payloadBytes()``.
    public var remainingPayloadBytes: Int

    public init(runsDeleted: Int, executionsDeleted: Int, remainingPayloadBytes: Int) {
        self.runsDeleted = runsDeleted
        self.executionsDeleted = executionsDeleted
        self.remainingPayloadBytes = remainingPayloadBytes
    }
}

public extension RunRepository {
    /// Applies retention (PRD §9.1: default 30 days and 500 MB): deletes every run that started before
    /// `cutoff`, then deletes the oldest remaining runs until the stored payloads fit in `maxBytes`.
    ///
    /// - Size is the byte length of `input` + `output` + `error` over all executions — the payload text
    ///   that dominates the table. It is a proxy for, not a measure of, the file's size: SQLite reuses freed
    ///   pages but does not shrink the file without a `VACUUM`.
    /// - Runs still `running` are never deleted, so a long Delay cannot lose its run row mid-flight; nor are
    ///   `waiting` runs, which a later answer resumes (ADR 0040 §3), with their pending approval rows.
    /// - Deleting a run deletes its executions by cascade; everything happens in one transaction.
    @discardableResult
    func prune(olderThan cutoff: Date, maxBytes: Int) async throws -> PruneResult {
        let stamp = StoreTimestamp.string(from: cutoff)
        return try await database.write { db in
            let executionsBefore = try ActionExecutionRecord.fetchCount(db)
            try db.execute(
                sql: "DELETE FROM runs WHERE started_at < ? AND status NOT IN (?, ?)",
                arguments: [stamp, RunStatus.running.rawValue, RunStatus.waiting.rawValue]
            )
            var runsDeleted = db.changesCount
            var remaining = try Self.payloadBytes(db)
            if remaining > maxBytes {
                let doomed = try Self.oldestRuns(freeing: remaining - maxBytes, db: db)
                for chunk in stride(from: 0, to: doomed.ids.count, by: 500) {
                    let ids = doomed.ids[chunk ..< min(chunk + 500, doomed.ids.count)]
                    runsDeleted += try RunRecord.deleteAll(db, keys: Array(ids))
                }
                remaining -= doomed.bytes
            }
            let executionsDeleted = try executionsBefore - ActionExecutionRecord.fetchCount(db)
            return PruneResult(
                runsDeleted: runsDeleted,
                executionsDeleted: executionsDeleted,
                remainingPayloadBytes: remaining
            )
        }
    }

    /// ``prune(olderThan:maxBytes:)`` with the limits from settings (``SettingsKey/retentionDays``,
    /// ``SettingsKey/retentionMaxBytes``), measured back from `now`.
    @discardableResult
    func applyRetention(now: Date = Date()) async throws -> PruneResult {
        let days = try await database.retentionDays()
        let maxBytes = try await database.retentionMaxBytes()
        return try await prune(olderThan: now.addingTimeInterval(-Double(days) * 86400), maxBytes: maxBytes)
    }

    /// Bytes of stored payload text over all executions (the size measure of ``prune(olderThan:maxBytes:)``).
    func payloadBytes() async throws -> Int {
        try await database.read { db in
            try Self.payloadBytes(db)
        }
    }
}

extension RunRepository {
    /// The payload bytes of one `action_executions` row, columns qualified so the expression also works in
    /// a join with `runs` (which has its own `error`). `length()` of a `BLOB` cast counts bytes; of `TEXT` it
    /// would count characters.
    static let executionBytesSQL = ["input", "output", "error"]
        .map { "COALESCE(length(CAST(action_executions.\($0) AS BLOB)), 0)" }
        .joined(separator: " + ")

    static func payloadBytes(_ db: Database) throws -> Int {
        try Int.fetchOne(db, sql: "SELECT COALESCE(SUM(\(executionBytesSQL)), 0) FROM action_executions") ?? 0
    }

    /// The oldest runs neither running nor waiting whose payloads add up to at least `bytesToFree`, oldest first.
    static func oldestRuns(freeing bytesToFree: Int, db: Database) throws -> (ids: [String], bytes: Int) {
        let cursor = try Row.fetchCursor(
            db,
            sql: """
            SELECT runs.id AS id, COALESCE(SUM(\(executionBytesSQL)), 0) AS bytes
            FROM runs LEFT JOIN action_executions ON action_executions.run_id = runs.id
            WHERE runs.status NOT IN (?, ?)
            GROUP BY runs.id
            ORDER BY runs.started_at, runs.id
            """,
            arguments: [RunStatus.running.rawValue, RunStatus.waiting.rawValue]
        )
        var ids: [String] = []
        var freed = 0
        while freed < bytesToFree, let row = try cursor.next() {
            ids.append(row["id"])
            freed += row["bytes"] as Int
        }
        return (ids, freed)
    }
}
