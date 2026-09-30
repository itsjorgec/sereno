@testable import FlowStore
import Foundation
import GRDB

/// Opens a real file database in a throwaway directory, runs `body`, then deletes the directory.
///
/// A file database is the only way to observe WAL: an in-memory database is always `memory` journal mode.
func withTemporaryDatabase(_ body: (AppDatabase) async throws -> Void) async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("flowstore-tests-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: root) }
    let database = try AppDatabase.open(at: root.appendingPathComponent(AppDatabase.fileName, isDirectory: false))
    try await body(database)
}

/// Minimal engine rows used by the foreign-key tests.
enum Fixtures {
    /// One flow with one action, one edge and one run, all pointing at each other.
    static func insertFlowWithOneAction(_ db: Database) throws {
        try db.execute(sql: """
        INSERT INTO flows (id, slug, name, created_at, updated_at)
        VALUES ('flow-1', 'morning', 'Morning', '2026-09-28T10:00:00.000Z', '2026-09-28T10:00:00.000Z')
        """)
        try db.execute(sql: """
        INSERT INTO actions (id, flow_id, slug, type, name)
        VALUES ('action-1', 'flow-1', 'trigger', 'schedule', 'Every morning')
        """)
        try db.execute(sql: """
        INSERT INTO edges (flow_id, from_action_id, from_port, to_action_id)
        VALUES ('flow-1', 'action-1', 'out', 'action-1')
        """)
        try db.execute(sql: """
        INSERT INTO runs (id, flow_id, flow_version, trigger_action_id, status, started_at)
        VALUES ('run-1', 'flow-1', 1, 'action-1', 'ok', '2026-09-28T10:00:00.000Z')
        """)
    }
}

/// Fixed instants for record tests: `2026-09-30T00:00:00Z` plus `seconds`, already at the store's millisecond
/// precision, so a round trip through a column returns the identical `Date` (``StoreTimestamp``).
func instant(_ seconds: Double = 0) -> Date {
    StoreTimestamp.normalized(Date(timeIntervalSince1970: 1_790_726_400 + seconds))
}
