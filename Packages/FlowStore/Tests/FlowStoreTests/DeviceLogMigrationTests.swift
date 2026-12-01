import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// Migration v005 (ADR 0030): applies on top of v004, keeps rows, and the view joins the cache.
@Suite("Device log migration v005")
struct DeviceLogMigrationTests {
    @Test("a database migrated up to v004 still matches the frozen schema-v4.sql dump")
    func v4MatchesFrozenFixture() throws {
        let queue = try SchemaFixtureTests.database(upTo: "v004_user_table_metadata")
        let dump = try queue.read { db in try SchemaMigrator.canonicalSchemaDump(db) }
        #expect(try dump == SchemaFixtureTests.fixture("schema-v4"))
    }

    @Test("v004 → v005 keeps log and cache rows, defaults kind to state and previous to NULL")
    func upgradeFromV4() async throws {
        let queue = try SchemaFixtureTests.database(upTo: "v004_user_table_metadata")
        try await queue.write { db in
            try db.execute(sql: """
            INSERT INTO devices_cache (id, backend, name, room, type, capabilities, last_seen, reachable)
            VALUES ('lamp', 'homekit', 'Desk lamp', 'Office', 'light', '["power"]', '2026-10-01T08:00:00.000Z', 1)
            """)
            try db.execute(sql: """
            INSERT INTO device_state_log (device_id, capability, value, observed_at)
            VALUES ('lamp', 'power', 'true', '2026-10-01T08:00:00.000Z')
            """)
        }
        try SchemaMigrator.migrator.migrate(queue, upTo: "v005_device_log")
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 5)
        let dump = try await database.read { db in try SchemaMigrator.canonicalSchemaDump(db) }
        #expect(try dump == SchemaFixtureTests.fixture("schema-v5"))

        let repository = DeviceLogRepository(database: database)
        let entries = try await repository.entries()
        #expect(entries.count == 1)
        #expect(entries.first?.kind == .state)
        #expect(entries.first?.previous == nil)
        #expect(entries.first?.value == .bool(true))
        let devices = try await repository.devices()
        #expect(devices.map(\.name) == ["Desk lamp"])
        #expect(devices.first?.removedAt == nil)
        #expect(devices.first?.capabilities == ["power"])
    }

    @Test("kind and previous are checked by SQLite")
    func constraints() async throws {
        let database = try AppDatabase.inMemory()
        await #expect(throws: DatabaseError.self, "kind outside the four values") {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO device_state_log (device_id, capability, value, kind, observed_at)
                VALUES ('d', 'c', '1', 'bogus', '2026-10-01T08:00:00.000Z')
                """)
            }
        }
        await #expect(throws: DatabaseError.self, "previous must be JSON") {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO device_state_log (device_id, capability, value, previous, observed_at)
                VALUES ('d', 'c', '1', '{not json', '2026-10-01T08:00:00.000Z')
                """)
            }
        }
    }

    @Test("builtin_device_events names cached devices and leaves unknown ones NULL")
    func viewJoinsCache() async throws {
        let database = try AppDatabase.inMemory()
        let repository = DeviceLogRepository(database: database)
        try await repository.upsertDevices([
            DeviceCacheRow(id: "lamp", backend: "homekit", name: "Desk lamp", room: "Office", type: "light"),
        ])
        try await repository.append([
            DeviceLogEntry(deviceID: "lamp", capability: "power", value: true, previous: false, observedAt: instant(1)),
            DeviceLogEntry(deviceID: "ghost", capability: "temperature", value: 21.5, observedAt: instant(2)),
        ])
        let (columns, rows) = try await database.read { db -> ([String], [[String: String]]) in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM builtin_device_events ORDER BY observed_at")
            let columns = rows.first.map { Array($0.columnNames) } ?? []
            let values = rows.map { row in
                Dictionary(uniqueKeysWithValues: columns.compactMap { name in
                    (row[name] as DatabaseValue).isNull ? nil : (name, String(describing: row[name] as DatabaseValue))
                })
            }
            return (columns, values)
        }
        #expect(rows.count == 2)
        #expect(columns == [
            "id", "observed_at", "device_id", "device_name", "room", "capability", "value", "previous", "kind",
            "home_id", "home",
        ])
        #expect(rows[0]["device_name"] == "\"Desk lamp\"")
        #expect(rows[0]["room"] == "\"Office\"")
        #expect(rows[0]["previous"] == "\"false\"")
        #expect(rows[0]["kind"] == "\"state\"")
        #expect(rows[1]["device_name"] == nil)
        #expect(rows[1]["room"] == nil)
        #expect(rows[1]["previous"] == nil)
    }

    @Test("newest-first across all devices uses the observed_at index without a sort step")
    func globalOrderUsesIndex() async throws {
        let database = try AppDatabase.inMemory()
        let plan = try await database.read { db in
            try Row.fetchAll(db, sql: """
            EXPLAIN QUERY PLAN SELECT * FROM device_state_log ORDER BY observed_at DESC, id DESC LIMIT 500
            """).map { $0["detail"] as String }
        }
        #expect(plan.contains { $0.contains("idx_device_state_log_observed_at") }, "plan: \(plan)")
        #expect(plan.contains { $0.contains("TEMP B-TREE") } == false, "plan: \(plan)")
    }
}
