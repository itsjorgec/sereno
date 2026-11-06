// UserTables+Retention — per-table retention for the Store action's tables (ADR 0032 §3, D-68; migration v006).
import Foundation
import GRDB

/// A retention value the store refused.
public enum UserTableRetentionError: Error, Equatable, Sendable, CustomStringConvertible {
    /// Retention is a whole number of days, at least 1; `nil` means keep forever.
    case invalidDays(Int)

    public var description: String {
        switch self {
        case let .invalidDays(days): "Retention must be at least 1 day (got \(days))."
        }
    }
}

public extension UserTables {
    /// Sets how many days `table` keeps its rows; `nil` keeps them forever (the default, D-68).
    ///
    /// - Throws: ``UserTableRetentionError/invalidDays(_:)`` for a value below 1;
    ///   ``UserTableError/tableNotFound(_:)`` when there is no such table.
    func setRetentionDays(table: String, days: Int?) async throws {
        if let days, days < 1 {
            throw UserTableRetentionError.invalidDays(days)
        }
        try await database.writeUserTables { db in
            let physical = try UserTables.physicalName(of: table)
            guard try db.tableExists(physical.rawValue) else { throw UserTableError.tableNotFound(table) }
            // A table created outside `createTable` may lack its meta row; create it rather than lose the value.
            try db.execute(sql: """
            INSERT INTO meta_user_tables ("table", created_at, retention_days) VALUES (?, ?, ?)
            ON CONFLICT ("table") DO UPDATE SET retention_days = excluded.retention_days
            """, arguments: [table, StoreTimestamp.string(from: Date()), days])
        }
    }

    /// The retention of `table` in days, or `nil` when it keeps rows forever (or has no metadata row).
    func retentionDays(table: String) async throws -> Int? {
        try await database.read { db in
            try Int.fetchOne(
                db, sql: "SELECT retention_days FROM meta_user_tables WHERE \"table\" = ?", arguments: [table]
            )
        }
    }

    /// Every table that has a retention, user-facing name → days; for the Data tab overview column (D-68).
    ///
    /// A separate accessor rather than a field on ``UserTableInfo``/``UserTableSummary``, which are built in
    /// files outside this change.
    func retentionDaysByTable() async throws -> [String: Int] {
        try await database.read { db in try UserTables.retentionDaysByTable(db: db) }
    }

    /// Deletes, per table with a retention, the rows whose `created_at` is before `now - days`; one write
    /// transaction per table, so a long pass never holds the writer for all of them (ADR 0032 §3).
    ///
    /// - Returns: user-facing table name → rows deleted, for every table with a retention (0 included).
    ///   Tables with `NULL` retention are skipped and absent from the result.
    @discardableResult
    func applyRetention(now: Date = Date()) async throws -> [String: Int] {
        let policies = try await database.read { db in try UserTables.retentionDaysByTable(db: db) }
        var deleted: [String: Int] = [:]
        for (table, days) in policies.sorted(by: { $0.key < $1.key }) {
            let cutoff = StoreTimestamp.string(from: now.addingTimeInterval(-Double(days) * 86400))
            let count = try await database.writeUserTables { db -> Int? in
                guard let physical = try? UserTables.physicalName(of: table),
                      try db.tableExists(physical.rawValue) else { return nil }
                try db.execute(sql: "DELETE FROM \(physical.quoted) WHERE created_at < ?", arguments: [cutoff])
                return db.changesCount
            }
            if let count {
                deleted[table] = count
            }
        }
        return deleted
    }
}

extension UserTables {
    static func retentionDaysByTable(db: Database) throws -> [String: Int] {
        let rows = try Row.fetchAll(db, sql: """
        SELECT "table", retention_days FROM meta_user_tables WHERE retention_days IS NOT NULL
        """)
        return Dictionary(
            rows.map { ($0["table"] as String, $0["retention_days"] as Int) },
            uniquingKeysWith: { first, _ in first }
        )
    }
}
