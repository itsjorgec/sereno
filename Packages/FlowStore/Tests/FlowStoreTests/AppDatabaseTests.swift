@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("AppDatabase")
struct AppDatabaseTests {
    @Test("in-memory database is migrated to head")
    func inMemoryIsMigrated() async throws {
        let database = try AppDatabase.inMemory()
        #expect(try await database.schemaVersion() == FlowStore.schemaVersion)
        #expect(FlowStore.schemaVersion == 1)
    }

    @Test("a file database reports journal_mode = wal (PRD §9.4)")
    func fileDatabaseUsesWAL() async throws {
        try await withTemporaryDatabase { database in
            let mode = try await database.read { db in
                try String.fetchOne(db, sql: "PRAGMA journal_mode")
            }
            #expect(mode == "wal")
        }
    }

    @Test("open() creates the parent directory")
    func openCreatesParentDirectory() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("flowstore-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root
            .appendingPathComponent("nested", isDirectory: true)
            .appendingPathComponent(AppDatabase.fileName, isDirectory: false)
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) == false)
        let database = try AppDatabase.open(at: url)
        #expect(try await database.schemaVersion() == FlowStore.schemaVersion)
        #expect(FileManager.default.fileExists(atPath: url.path(percentEncoded: false)))
    }

    @Test("defaultURL() ends with APP_NAME/app.sqlite (PRD §9.4)")
    func defaultURLLocation() throws {
        let url = try AppDatabase.defaultURL()
        #expect(url.lastPathComponent == "app.sqlite")
        #expect(url.deletingLastPathComponent().lastPathComponent == "APP_NAME")
        #expect(url.path(percentEncoded: false).hasSuffix("/APP_NAME/app.sqlite"))
        #expect(url.path(percentEncoded: false).contains("/Application Support/"))
    }

    @Test("foreign keys are enforced and cascade from flows (PRD §9.1)")
    func foreignKeysCascade() async throws {
        let database = try AppDatabase.inMemory()
        let remaining = try await database.write { db -> [String: Int] in
            try Fixtures.insertFlowWithOneAction(db)
            try db.execute(sql: "DELETE FROM flows WHERE id = 'flow-1'")
            var counts: [String: Int] = [:]
            for table in ["actions", "edges", "runs"] {
                counts[table] = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM \(table)") ?? -1
            }
            return counts
        }
        #expect(remaining == ["actions": 0, "edges": 0, "runs": 0])
    }

    @Test("action_executions cascade from runs but survive action deletion (PRD §9.1)")
    func executionsCascadeFromRuns() async throws {
        let database = try AppDatabase.inMemory()
        let counts = try await database.write { db -> (afterActionDelete: Int, afterRunDelete: Int) in
            try Fixtures.insertFlowWithOneAction(db)
            try db.execute(sql: """
            INSERT INTO action_executions (id, run_id, action_id, status, started_at)
            VALUES ('exec-1', 'run-1', 'action-1', 'ok', '2026-09-28T10:00:00.000Z')
            """)
            try db.execute(sql: "DELETE FROM actions WHERE id = 'action-1'")
            let afterActionDelete = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM action_executions") ?? -1
            try db.execute(sql: "DELETE FROM runs WHERE id = 'run-1'")
            let afterRunDelete = try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM action_executions") ?? -1
            return (afterActionDelete, afterRunDelete)
        }
        #expect(counts.afterActionDelete == 1)
        #expect(counts.afterRunDelete == 0)
    }

    @Test("json columns reject invalid JSON (PRD §9.1)")
    func jsonCheckConstraints() async throws {
        let database = try AppDatabase.inMemory()
        await #expect(throws: DatabaseError.self) {
            try await database.write { db in
                try db.execute(sql: "INSERT INTO settings (key, value) VALUES ('bad', 'not json')")
            }
        }
        // The same column accepts NULL, because json_valid(NULL) is NULL and CHECK only fails on false.
        try await database.write { db in
            try db.execute(sql: "INSERT INTO settings (key, value) VALUES ('empty', NULL)")
        }
    }
}
