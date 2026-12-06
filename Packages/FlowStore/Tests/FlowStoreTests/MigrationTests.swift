import FlowEngine
@testable import FlowStore
import GRDB
import Testing

@Suite("Migrations v001 through v015")
struct MigrationTests {
    /// Every PRD §9.1 table with its columns, in declaration order; v002 appends to three of them and v003 to
    /// `credentials`; v005 to `devices_cache` and `device_state_log`. v006 adds `dashboards` (ADR 0031 §1);
    /// v007 appends `capability_names` to `devices_cache` (D-71). v013 rebuilds `flows` with `home_id` last, appends
    /// `home_id` to `devices_cache` and `dashboards`, and adds `homes` (ADR 0041); v014 adds `command_approvals`
    /// (ADR 0042); v015 appends `mcp_saved_at` to `dashboards` (ADR 0044).
    static let expectedTables: [(name: String, columns: [String])] = [
        ("flows", [
            "id", "slug", "name", "description", "enabled", "version", "created_at", "updated_at", "tags",
            "return_action", "home_id",
        ]),
        ("actions", [
            "id", "flow_id", "slug", "type", "name", "config", "position_x", "position_y", "notes", "enabled",
        ]),
        ("edges", ["id", "flow_id", "from_action_id", "from_port", "to_action_id"]),
        ("flow_versions", ["id", "flow_id", "version", "snapshot", "saved_at"]),
        ("runs", [
            "id", "flow_id", "flow_version", "trigger_action_id", "status", "started_at", "finished_at", "error",
            "parent_run_id", "depth",
        ]),
        ("action_executions", [
            "id", "run_id", "action_id", "status", "input", "output", "error", "started_at", "finished_at",
            "attempt", "parent_execution_id", "port", "action_slug", "action_type",
        ]),
        ("devices_cache", [
            "id", "backend", "name", "room", "type", "capabilities", "last_seen", "reachable", "removed_at",
            "capability_names", "home_id",
        ]),
        ("device_state_log", ["id", "device_id", "capability", "value", "observed_at", "previous", "kind"]),
        ("credentials", ["name", "keychain_ref", "kind", "created_at", "last_used_at", "note"]),
        ("settings", ["key", "value"]),
        ("dashboards", [
            "id",
            "slug",
            "name",
            "description",
            "definition",
            "created_at",
            "updated_at",
            "home_id",
            "mcp_saved_at",
        ]),
        ("capability_aliases", [
            "characteristic", "name", "unit", "kind", "number_min", "number_max", "number_step", "list_values",
            "treat_as", "writable", "hidden", "created_at", "updated_at",
        ]),
        ("approval_channels", ["id", "slug", "kind", "name", "enabled", "config", "created_at", "updated_at"]),
        ("pending_approvals", [
            "id", "run_id", "execution_id", "flow_id", "flow_version", "channel_id", "token_hash", "requested_at",
            "expires_at", "on_timeout", "responders", "rendered_title", "rendered_body", "labels", "message_ref",
            "state", "decision", "decided_by", "decided_at", "comment", "refused_responders",
        ]),
        ("homes", ["id", "name", "is_primary", "removed_at", "updated_at", "latitude", "longitude"]),
        ("command_approvals", ["slug", "sha256", "approved_at", "content", "mac"]),
    ]

    @Test("creates all sixteen engine tables with the PRD §9.1 columns in order", arguments: expectedTables)
    func tableColumns(table: (name: String, columns: [String])) async throws {
        let database = try AppDatabase.inMemory()
        let columns = try await database.read { db -> [String] in
            let rows = try Row.fetchAll(db, sql: "PRAGMA table_info(\(table.name))")
            return rows.compactMap { $0["name"] as String? }
        }
        #expect(columns == table.columns)
    }

    @Test("v010 → v011 adds an empty capability_aliases and keeps every row written before it (ADR 0037 §5)")
    func upgradeFromV10() async throws {
        let queue = try SchemaFixtureTests.database(upTo: "v010_flow_runs_views")
        #expect(try await queue.read(SchemaMigrator.appliedVersion) == 10)
        try await queue.write { db in
            try Fixtures.insertFlowWithOneAction(db)
            try db.execute(sql: """
            INSERT INTO dashboards (id, slug, name, definition, created_at, updated_at)
            VALUES ('d1', 'home', 'Home', '{}', '2026-09-28T10:00:00.000Z', '2026-09-28T10:00:00.000Z')
            """)
        }
        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        #expect(try await database.schemaVersion() == 15)
        #expect(try await CapabilityAliasRepository(database: database).list().isEmpty)
        #expect(try await DashboardRepository(database: database).list().map(\.slug) == ["home"])
        let flows = try await database.read { db in try String.fetchAll(db, sql: "SELECT slug FROM flows") }
        #expect(flows == ["morning"])
    }

    @Test("creates exactly the sixteen engine tables and the two user-table metadata tables, no more")
    func tableSet() async throws {
        let database = try AppDatabase.inMemory()
        let names = try await database.read { db in
            try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master
            WHERE type = 'table' AND name NOT LIKE 'sqlite_%' AND name <> 'grdb_migrations'
            ORDER BY name
            """)
        }
        #expect(names == (Self.expectedTables.map(\.name) + ["meta_user_tables", "meta_user_table_columns"]).sorted())
    }

    @Test("meta_user_tables gains retention_days in v006 (ADR 0032 §3)")
    func userTableMetadataColumns() async throws {
        let database = try AppDatabase.inMemory()
        let columns = try await database.read { db in
            try Row.fetchAll(db, sql: "PRAGMA table_info(meta_user_tables)").map { $0["name"] as String }
        }
        #expect(columns == ["table", "created_at", "retention_days"])
    }

    @Test("creates the indexes the run and device queries depend on")
    func indexes() async throws {
        let database = try AppDatabase.inMemory()
        let names = try await database.read { db in
            try String.fetchAll(db, sql: """
            SELECT name FROM sqlite_master WHERE type = 'index' AND sql IS NOT NULL ORDER BY name
            """)
        }
        #expect(names == [
            "idx_action_executions_run_id_started_at",
            "idx_device_state_log_device_id_observed_at",
            "idx_device_state_log_device_kind_capability_observed_at",
            "idx_device_state_log_observed_at",
            "idx_edges_flow_id",
            "idx_edges_from_action_id",
            "idx_edges_to_action_id",
            "idx_flows_home_slug",
            "idx_pending_approvals_flow_id_state",
            "idx_pending_approvals_requested_at",
            "idx_pending_approvals_run_id",
            "idx_pending_approvals_state_expires_at",
            "idx_runs_flow_id_started_at",
            "idx_runs_started_at",
            "idx_runs_status_started_at",
        ])
    }

    @Test("unique constraints from PRD §9.1 are enforced")
    func uniqueConstraints() async throws {
        let database = try AppDatabase.inMemory()
        try await database.write { db in
            try Fixtures.insertFlowWithOneAction(db)
        }
        await #expect(throws: DatabaseError.self, "flows.slug is UNIQUE") {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO flows (id, slug, name, created_at, updated_at)
                VALUES ('flow-2', 'morning', 'Duplicate', '2026-09-28T10:00:00.000Z', '2026-09-28T10:00:00.000Z')
                """)
            }
        }
        await #expect(throws: DatabaseError.self, "UNIQUE(flow_id, slug) on actions") {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO actions (id, flow_id, slug, type, name)
                VALUES ('action-2', 'flow-1', 'trigger', 'schedule', 'Clash')
                """)
            }
        }
    }

    @Test("UNIQUE(flow_id, version) is enforced on flow_versions")
    func flowVersionUniqueness() async throws {
        let database = try AppDatabase.inMemory()
        try await database.write { db in
            try Fixtures.insertFlowWithOneAction(db)
            try db.execute(sql: """
            INSERT INTO flow_versions (flow_id, version, snapshot, saved_at)
            VALUES ('flow-1', 1, '{}', '2026-09-28T10:00:00.000Z')
            """)
        }
        await #expect(throws: DatabaseError.self) {
            try await database.write { db in
                try db.execute(sql: """
                INSERT INTO flow_versions (flow_id, version, snapshot, saved_at)
                VALUES ('flow-1', 1, '{}', '2026-09-28T10:01:00.000Z')
                """)
            }
        }
    }

    @Test("migration identifiers parse into version numbers")
    func identifierParsing() {
        #expect(SchemaMigrator.version(ofIdentifier: "v001_engine_tables") == 1)
        #expect(SchemaMigrator.version(ofIdentifier: "v042_something") == 42)
        #expect(SchemaMigrator.version(ofIdentifier: "engine_tables") == nil)
        #expect(SchemaMigrator.version(ofIdentifier: "v_engine") == nil)
    }

    @Test("the migrator never erases a user's database on schema change (PRD §9.2)")
    func neverErases() {
        #expect(SchemaMigrator.migrator.eraseDatabaseOnSchemaChange == false)
        #expect(SchemaMigrator.migrator.migrations == [
            "v001_engine_tables",
            "v002_run_tree",
            "v003_credential_metadata",
            "v004_user_table_metadata",
            "v005_device_log",
            "v006_dashboards",
            "v007_capability_names",
            "v008_device_log_last_change",
            "v009_capability_aliases",
            "v010_flow_runs_views",
            "v011_custom_capability_aliases",
            "v012_approvals",
            "v013_homes",
            "v014_command_approvals",
            "v015_dashboard_assistant_saves",
        ])
    }
}

/// v009_capability_aliases (ADR 0034 §7) over an invented v008 database: every reference to a characteristic that
/// moved becomes its standard slug where the device type allows it; everything else stays.
@Suite("Migration v009 capability aliases (ADR 0034 §7)")
struct LegacyCapabilityMigrationTests {
    static func custom(_ short: String) -> String {
        "custom(000000\(short)-0000-1000-8000-0026BB765291)"
    }

    static let speed = custom("29") // Rotation Speed → fan_speed, on every type
    static let hold = custom("6F") // Hold Position: still custom
    static let active = custom("B0") // Active → on_off on heater_cooler, air_purifier, valve only
    static let fan = "homekit:FAN:SVC"
    static let heater = "homekit:HC:SVC"
    static let lamp = "homekit:LAMP:SVC"
    static let targetPosition = custom("7C") // Target Position → position on coverings only
    static let currentPosition = custom("6D") // Current Position → percent_open on coverings only
    static let cover = "homekit:COVER:SVC" // cached window_covering
    static let valve1 = "homekit:VALVE1:SVC" // cached valve
    static let valve2 = "homekit:VALVE2:SVC" // cached valve
    static let mystery = "homekit:UNK:SVC" // cached unknown
    static let tv = "homekit:TV:SVC" // a TV with Active, cached unknown

    struct Step {
        let slug: String
        let type: String
        let config: JSONValue
    }

    static func config(_ device: JSONValue, _ capability: String, mode: String? = nil) -> JSONValue {
        var config: [String: JSONValue] = ["capability": .string(capability)]
        config["mode"] = mode.map(JSONValue.string)
        config[device.arrayValue != nil ? "device_ids" : "device_id"] = device
        return .object(config)
    }

    /// The v008 database's Device Event / Device Action steps (and one Transform).
    static let v8Actions: [Step] = [
        Step(slug: "speed_changed", type: "device_event", config: config(.string(fan), speed)),
        Step(slug: "set_speed", type: "device_action", config: config(.string(fan), speed)),
        Step(slug: "hold", type: "device_event", config: config(.string(fan), hold)),
        Step(slug: "heater_power", type: "device_event", config: config(.string(heater), active)),
        Step(
            slug: "lamp_and_heater",
            type: "device_action",
            config: config([.string(lamp), .string(heater)], active, mode: "get")
        ),
        Step(slug: "any_speed", type: "device_event", config: config("any", speed)),
        Step(slug: "any_active", type: "device_event", config: config("any", active)),
        Step(slug: "not_a_device_step", type: "transform", config: ["capability": .string(speed)]),
        Step(slug: "cover_position", type: "device_action", config: config(.string(cover), targetPosition)),
        Step(
            slug: "valves_power",
            type: "device_action",
            config: config([.string(valve1), .string(valve2)], active)
        ),
        Step(
            slug: "valve_and_unknown",
            type: "device_action",
            config: config([.string(valve1), .string(mystery)], active)
        ),
        Step(slug: "tv_power", type: "device_event", config: config(.string(tv), active)),
    ]

    /// The invented Flows, log rows and exclusions a v008 build could have written.
    static func v8Database() throws -> DatabaseQueue {
        let queue = try SchemaFixtureTests.database(upTo: "v008_device_log_last_change")
        try queue.write { db in
            let cached = [
                (fan, "fan"), (heater, "unknown"), (lamp, "light"), (cover, "window_covering"), (valve1, "valve"),
                (valve2, "valve"), (mystery, "unknown"), (tv, "unknown"),
            ]
            for (id, type) in cached {
                try db.execute(
                    sql: "INSERT INTO devices_cache (id, backend, name, type) VALUES (?, 'homekit', 'Invented', ?)",
                    arguments: [id, type]
                )
            }
            try db.execute(sql: """
            INSERT INTO flows (id, slug, name, created_at, updated_at)
            VALUES ('flow-1', 'fans', 'Fans', '2026-11-01T08:00:00.000Z', '2026-11-01T08:00:00.000Z')
            """)
            for step in v8Actions {
                try db.execute(
                    sql: "INSERT INTO actions (id, flow_id, slug, type, name, config) VALUES (?, 'flow-1', ?, ?, ?, ?)",
                    arguments: [step.slug, step.slug, step.type, step.slug, step.config]
                )
            }
            let snapshot: JSONValue = [
                "slug": "fans", "name": "Fans",
                "actions": [
                    ["slug": "speed_changed", "type": "device_event", "config": config(.string(fan), speed)],
                    ["slug": "not_a_device_step", "type": "transform", "config": ["capability": .string(speed)]],
                ],
            ]
            try db.execute(
                sql: """
                INSERT INTO flow_versions (flow_id, version, snapshot, saved_at)
                VALUES ('flow-1', 1, ?, '2026-11-01T08:00:00.000Z')
                """,
                arguments: [snapshot]
            )
            let log: [(String, String)] = [
                (fan, speed), (fan, speed), (fan, hold), (heater, active), ("homekit:GONE:SVC", speed), (
                    lamp,
                    "on_off"
                ),
                (cover, targetPosition), (cover, currentPosition), (valve1, active), (valve2, active), (tv, active),
            ]
            for (index, (device, capability)) in log.enumerated() {
                try db.execute(
                    sql: """
                    INSERT INTO device_state_log (device_id, capability, value, observed_at) VALUES (?, ?, '1', ?)
                    """,
                    arguments: [device, capability, "2026-11-01T08:00:\(String(format: "%02d", index)).000Z"]
                )
            }
            try Setting(
                key: SettingsKey.deviceLogExcludedCapabilities,
                value: [.string(speed), .string(hold), "fan_speed", .string(active)]
            ).insert(db)
        }
        return queue
    }

    static func capabilities(_ queue: DatabaseQueue) throws -> [String: String] {
        try queue.read { db in
            try Dictionary(uniqueKeysWithValues: Row.fetchAll(db, sql: "SELECT slug, config FROM actions").map { row in
                let config = row["config"] as JSONValue
                return (row["slug"] as String, config["capability"]?.stringValue ?? "")
            })
        }
    }

    static func log(_ queue: DatabaseQueue) throws -> [String] {
        try queue.read { db in
            try String.fetchAll(db, sql: "SELECT device_id || ' ' || capability FROM device_state_log ORDER BY id")
        }
    }

    static func snapshotCapabilities(_ queue: DatabaseQueue) throws -> [String] {
        try queue.read { db in
            let snapshot = try JSONValue.fetchOne(db, sql: "SELECT snapshot FROM flow_versions")
            return snapshot?["actions"]?.arrayValue?.compactMap { $0["config"]?["capability"]?.stringValue } ?? []
        }
    }

    static func exclusions(_ queue: DatabaseQueue) throws -> [String] {
        try queue.read { db in
            try Setting.fetchOne(db, key: SettingsKey.deviceLogExcludedCapabilities)?.value.arrayValue?
                .compactMap(\.stringValue) ?? []
        }
    }

    @Test("a fan's custom(Rotation Speed) becomes fan_speed everywhere; unrelated and undecidable customs stay")
    func migratesV8() throws {
        let queue = try Self.v8Database()
        try SchemaMigrator.migrator.migrate(queue)
        #expect(try queue.read(SchemaMigrator.appliedVersion) == 15)
        #expect(try Self.capabilities(queue) == [
            "speed_changed": "fan_speed",
            "set_speed": "fan_speed",
            "hold": Self.hold,
            "heater_power": Self.active, // the heater is cached as unknown
            "lamp_and_heater": Self.active,
            "any_speed": "fan_speed",
            "any_active": Self.active,
            "not_a_device_step": Self.speed,
            // Type-restricted aliases on allowed cached types (review finding 3): rewritten.
            "cover_position": "position",
            "valves_power": "on_off",
            // A list with one device of another (or unknown) type, and a single unknown device: left alone.
            "valve_and_unknown": Self.active,
            "tv_power": Self.active,
        ])
        #expect(try Self.snapshotCapabilities(queue) == ["fan_speed", Self.speed])
        #expect(try Self.log(queue) == [
            "\(Self.fan) fan_speed", "\(Self.fan) fan_speed", "\(Self.fan) \(Self.hold)",
            "\(Self.heater) \(Self.active)", "homekit:GONE:SVC fan_speed", "\(Self.lamp) on_off",
            "\(Self.cover) position", "\(Self.cover) percent_open", "\(Self.valve1) on_off", "\(Self.valve2) on_off",
            "\(Self.tv) \(Self.active)",
        ])
        #expect(try Self.exclusions(queue) == ["fan_speed", Self.hold, Self.active])
    }

    @Test("the per-device re-run resolves a device whose cached type changed from unknown, and only it")
    func rerunOnTypeChange() throws {
        let queue = try Self.v8Database()
        try SchemaMigrator.migrator.migrate(queue)
        let result = try queue.write { db in
            try LegacyCapabilityRewrite.apply(db: db, deviceID: Self.heater, type: "heater_cooler")
        }
        #expect(result.actions == 1)
        #expect(result.logRows == 1)
        #expect(result.snapshots == 0)
        #expect(result.exclusions == 0)
        let capabilities = try Self.capabilities(queue)
        #expect(capabilities["heater_power"] == "on_off")
        #expect(capabilities["lamp_and_heater"] == Self.active, "the lamp is not a heater-cooler")
        #expect(capabilities["any_active"] == Self.active)
        #expect(try Self.log(queue)[3] == "\(Self.heater) on_off")
        #expect(try Self.exclusions(queue).contains(Self.active))
    }

    @Test("the per-device re-run through AppDatabase leaves another device alone")
    func rerunThroughDatabase() async throws {
        let queue = try Self.v8Database()
        try SchemaMigrator.migrator.migrate(queue)
        let database = AppDatabase(writer: queue)
        let other = try await database.rewriteLegacyCapabilities(deviceID: Self.lamp, type: "light")
        #expect(other.total == 0)
        let heater = try await database.rewriteLegacyCapabilities(deviceID: Self.heater, type: "heater_cooler")
        #expect(heater.total == 2)
    }

    @Test("a config or snapshot that is valid JSON but not a JSONValue is skipped and counted, not fatal")
    func undecodableRowsAreSkipped() throws {
        let queue = try Self.v8Database()
        // json_valid accepts this; JSONValue's decoder refuses nesting past maxDecodingDepth.
        let depth = JSONValue.maxDecodingDepth + 2
        let deep = String(repeating: "[", count: depth) + "\"\(Self.speed)\"" + String(repeating: "]", count: depth)
        let odd = "{\"capability\": \"\(Self.speed)\", \"device_id\": \"\(Self.fan)\", \"x\": \(deep)}"
        let valid = try queue.read { db in try Bool.fetchOne(db, sql: "SELECT json_valid(?)", arguments: [odd]) }
        #expect(valid == true)
        try queue.write { db in
            try db.execute(
                sql: """
                INSERT INTO actions (id, flow_id, slug, type, name, config)
                VALUES ('odd', 'flow-1', 'odd', 'device_event', 'odd', ?)
                """,
                arguments: [odd]
            )
            try db.execute(
                sql: """
                INSERT INTO flow_versions (flow_id, version, snapshot, saved_at)
                VALUES ('flow-1', 2, ?, '2026-11-01T09:00:00.000Z')
                """,
                arguments: ["{\"actions\": [{\"type\": \"device_event\", \"config\": \(odd)}]}"]
            )
        }
        try SchemaMigrator.migrator.migrate(queue)
        // The pass went on past the odd rows: the fan's step was still rewritten, the odd row left as written.
        let (speed, stored) = try queue.read { db in
            try (
                String.fetchOne(
                    db,
                    sql: "SELECT json_extract(config, '$.capability') FROM actions WHERE id = 'speed_changed'"
                ),
                String.fetchOne(db, sql: "SELECT config FROM actions WHERE id = 'odd'")
            )
        }
        #expect(speed == "fan_speed")
        #expect(stored == odd)
        let again = try queue.write { db in try LegacyCapabilityRewrite.apply(db: db) }
        #expect(again.skipped == 2)
        #expect(again.total == 0)
    }

    @Test("running the rewrite again is a no-op")
    func idempotent() throws {
        let queue = try Self.v8Database()
        try SchemaMigrator.migrator.migrate(queue)
        let before = try (
            Self.capabilities(queue),
            Self.log(queue),
            Self.snapshotCapabilities(queue),
            Self.exclusions(queue)
        )
        let again = try queue.write { db in try LegacyCapabilityRewrite.apply(db: db) }
        #expect(again.total == 0)
        let after = try (
            Self.capabilities(queue),
            Self.log(queue),
            Self.snapshotCapabilities(queue),
            Self.exclusions(queue)
        )
        #expect(before.0 == after.0)
        #expect(before.1 == after.1)
        #expect(before.2 == after.2)
        #expect(before.3 == after.3)
    }

    @Test("resolve: types must all allow a restricted alias; \"any\" never does; unknown UUIDs stay")
    func resolve() {
        #expect(LegacyCapabilityRewrite.resolve(Self.speed, types: []) == "fan_speed")
        #expect(LegacyCapabilityRewrite.resolve(Self.speed.lowercased(), types: [nil]) == "fan_speed")
        #expect(LegacyCapabilityRewrite.resolve(Self.active, types: ["valve", "air_purifier"]) == "on_off")
        #expect(LegacyCapabilityRewrite.resolve(Self.active, types: ["valve", "light"]) == nil)
        #expect(LegacyCapabilityRewrite.resolve(Self.active, types: ["valve", nil]) == nil)
        #expect(LegacyCapabilityRewrite.resolve(Self.active, types: []) == nil)
        #expect(LegacyCapabilityRewrite.resolve(Self.hold, types: ["window_covering"]) == nil)
        #expect(LegacyCapabilityRewrite.resolve("fan_speed", types: ["fan"]) == nil)
    }
}
