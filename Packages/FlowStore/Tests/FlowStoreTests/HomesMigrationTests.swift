// HomesMigrationTests — v013_homes over a v012 database holding Flows, runs, approvals, dashboards and the device
// log (ADR 0041 §1, §3, §7; PRD §9.2 fixture-database test). Invented homes, devices and Flows only.

import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Migration v013: homes")
struct HomesMigrationTests {
    static let stamp = "2026-11-20T08:00:00.000Z"

    static let lamp = "0000F10A-0000-4000-8000-000000000001"
    static let door = "0000F10A-0000-4000-8000-000000000002"
    static let dusk = "0000A10A-0000-4000-8000-000000000001"
    static let lampOn = "0000A10A-0000-4000-8000-000000000002"
    static let opened = "0000A10A-0000-4000-8000-000000000003"
    static let notify = "0000A10A-0000-4000-8000-000000000004"

    /// A v012 database with two Flows (actions, edges, versions), a finished run and a waiting one with its
    /// pending approval, a dashboard, two cached devices with log rows and a setting.
    static func v12Database() throws -> DatabaseQueue {
        let queue = try SchemaFixtureTests.database(upTo: "v012_approvals")
        let (lamp, door, at) = (Self.lamp, Self.door, Self.stamp)
        try queue.write { db in
            try db.execute(sql: """
            INSERT INTO flows (id, slug, name, description, enabled, version, created_at, updated_at, tags,
                return_action) VALUES
            ('\(lamp)', 'evening_lamp', 'Evening lamp', 'On at dusk', 1, 4, ?, ?, '["evening"]', NULL),
            ('\(door)', 'front_door', 'Front door', NULL, 0, 2, ?, ?, '[]', 'notify')
            """, arguments: [at, at, at, at])
            try db.execute(sql: """
            INSERT INTO actions (id, flow_id, slug, type, name, config) VALUES
            ('\(dusk)', '\(lamp)', 'dusk', 'schedule', 'Dusk', '{"mode":"sunset"}'),
            ('\(lampOn)', '\(lamp)', 'lamp_on', 'device_action', 'Lamp on',
             '{"device_id":"homekit:LAMP:1","capability":"on_off","value":true}'),
            ('\(opened)', '\(door)', 'opened', 'device_event', 'Opened', '{"device_id":"homekit:DOOR:1"}'),
            ('\(notify)', '\(door)', 'notify', 'notify', 'Notify', '{}')
            """)
            try db.execute(sql: """
            INSERT INTO edges (flow_id, from_action_id, from_port, to_action_id) VALUES
            ('\(lamp)', '\(dusk)', 'default', '\(lampOn)'), ('\(door)', '\(opened)', 'default', '\(notify)')
            """)
            try db.execute(sql: """
            INSERT INTO flow_versions (flow_id, version, snapshot, saved_at)
            VALUES ('\(lamp)', 4, '{"slug":"evening_lamp","name":"Evening lamp"}', ?)
            """, arguments: [at])
            try db.execute(sql: """
            INSERT INTO runs (id, flow_id, flow_version, trigger_action_id, status, started_at, finished_at) VALUES
            ('r-1', '\(lamp)', 4, '\(dusk)', 'succeeded', ?, ?), ('r-2', '\(door)', 2, '\(opened)', 'waiting', ?, NULL)
            """, arguments: [at, at, at])
            try db.execute(sql: """
            INSERT INTO action_executions (id, run_id, action_id, action_slug, status, started_at) VALUES
            ('e-1', 'r-1', '\(dusk)', 'dusk', 'succeeded', ?), ('e-2', 'r-2', '\(opened)', 'opened', 'waiting', ?)
            """, arguments: [at, at])
            try db.execute(sql: """
            INSERT INTO pending_approvals (id, run_id, execution_id, flow_id, flow_version, channel_id, token_hash,
                requested_at, expires_at, on_timeout, labels)
            VALUES ('p-1', 'r-2', 'e-2', '\(door)', 2, 'mac', zeroblob(32), ?, ?, 'denied', '{}')
            """, arguments: [at, "2026-11-20T09:00:00.000Z"])
            try db.execute(sql: """
            INSERT INTO dashboards (id, slug, name, definition, created_at, updated_at)
            VALUES ('d-1', 'climate', 'Climate', '{"panels":[]}', ?, ?)
            """, arguments: [at, at])
            try db.execute(sql: """
            INSERT INTO devices_cache (id, backend, name, room, type) VALUES
            ('homekit:LAMP:1', 'homekit', 'Living Room Lamp', 'Living Room', 'light'),
            ('homekit:DOOR:1', 'homekit', 'Front Door', 'Hall', 'contact_sensor')
            """)
            try db.execute(sql: """
            INSERT INTO device_state_log (device_id, capability, value, observed_at) VALUES
            ('homekit:LAMP:1', 'on_off', 'true', ?), ('homekit:DOOR:1', 'contact', '"open"', ?)
            """, arguments: [at, at])
            try db.execute(sql: "INSERT INTO settings (key, value) VALUES ('location.latitude', '41.9')")
        }
        return queue
    }

    @Test("v012 → v013 keeps every row, leaves Flows unassigned and dashboards All homes, and matches the head schema")
    func upgradeFromV12() async throws {
        let queue = try Self.v12Database()
        #expect(try await queue.read(SchemaMigrator.appliedVersion) == 12)

        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 14)
        let dump = try await queue.read { db in try SchemaMigrator.canonicalSchemaDump(db) }
        #expect(try dump == SchemaFixtureTests.fixture("schema-v14"))

        let counts = try await database.read { db in
            try [
                "flows", "actions", "edges", "flow_versions", "runs", "action_executions", "pending_approvals",
                "dashboards", "devices_cache", "device_state_log", "settings", "homes",
            ].map { try Int.fetchOne(db, sql: "SELECT count(*) FROM \($0)") ?? -1 }
        }
        #expect(counts == [2, 4, 2, 1, 2, 2, 1, 1, 2, 2, 1, 0], "nothing cascaded away with the old flows table")
        let violations = try await database.read { db in
            try Int.fetchOne(db, sql: "SELECT count(*) FROM pragma_foreign_key_check")
        }
        #expect(violations == 0)

        let flows = FlowRepository(database: database)
        let lampID = try FlowID(uuid: #require(UUID(uuidString: Self.lamp)))
        let lamp = try #require(try await flows.flow(id: lampID))
        #expect(lamp.homeID == nil)
        #expect(lamp.tags == ["evening"])
        #expect(lamp.version == 4)
        #expect(lamp.actions.map(\.slug) == ["dusk", "lamp_on"])
        #expect(try await flows.flow(slug: "front_door", in: nil)?.returnAction == "notify")
        #expect(try await RunRepository(database: database).waitingRunCount() == 1)
        #expect(try await DashboardRepository(database: database).load(slug: "climate")?.homeID == nil)
        #expect(try await database.location() == nil, "a latitude alone is no location (unchanged)")

        let events = try await database.userTables.query(
            sql: "SELECT device_name, home_id, home FROM builtin_device_events ORDER BY device_name"
        )
        #expect(events.rows == [["Front Door", .null, .null], ["Living Room Lamp", .null, .null]])
        let runs = try await database.userTables.query(sql: "SELECT flow_slug, home FROM builtin_flow_runs ORDER BY id")
        #expect(runs.rows == [["evening_lamp", .null], ["front_door", .null]])
    }

    /// `Fixtures/databases/pre-homes-v012.sql`: the database the FlowServices end-to-end upgrade test opens
    /// (`HomesUpgradeTests`), written by a runtime with no homes and dumped at v012.
    static func preHomesFixtureSQL() throws -> String {
        var url = URL(filePath: #filePath)
        for _ in 0 ..< 5 {
            url.deleteLastPathComponent()
        }
        let file = url.appending(path: "Fixtures/databases/pre-homes-v012.sql")
        return try String(contentsOf: file, encoding: .utf8)
    }

    @Test("the pre-homes fixture database is a true v012 database, and v013 applies over it")
    func preHomesFixtureIsV12() async throws {
        let queue = try DatabaseQueue(configuration: AppDatabase.makeConfiguration(isFileDatabase: false))
        let sql = try Self.preHomesFixtureSQL()
        try await queue.writeWithoutTransaction { db in try db.execute(sql: sql) }
        #expect(try await queue.read(SchemaMigrator.appliedVersion) == 12)
        let fixtureDump = try await queue.read { db in try SchemaMigrator.canonicalSchemaDump(db) }
        let migrated = try await SchemaFixtureTests.database(upTo: "v012_approvals").read { db in
            try SchemaMigrator.canonicalSchemaDump(db)
        }
        #expect(fixtureDump == migrated, "the fixture's schema is exactly v012's")

        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 14)
        let flows = try await FlowRepository(database: database).allFlows()
        #expect(flows.map(\.slug.rawValue).sorted() == [
            "anywhere", "assistant_draft", "deck_light", "evening_lamp", "notify_all", "porch",
        ])
        #expect(flows.allSatisfy { $0.homeID == nil })
        #expect(try await RunRepository(database: database).waitingRunCount() == 1)
    }

    @Test("slugs are unique per home: two unassigned Flows cannot share one, two homes can")
    func slugUniquePerHome() async throws {
        let database = try AppDatabase.inMemory()
        try await HomeRepository(database: database).upsert([
            HomeUpsert(id: HomeID("home-a"), name: "Home A", isPrimary: true),
            HomeUpsert(id: HomeID("beach"), name: "Beach House"),
        ])
        func insert(_ id: String, _ home: String?) async throws {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO flows (id, slug, name, created_at, updated_at, home_id)
                VALUES (?, 'notify_all', 'Notify all', ?, ?, ?)
                """, arguments: [id, Self.stamp, Self.stamp, home])
            }
        }
        try await insert("f-1", nil)
        await #expect(throws: DatabaseError.self) { try await insert("f-2", nil) }
        try await insert("f-3", "home-a")
        try await insert("f-4", "beach")
        await #expect(throws: DatabaseError.self) { try await insert("f-5", "beach") }
        await #expect(throws: DatabaseError.self, "home_id references homes") { try await insert("f-6", "nowhere") }
    }
}
