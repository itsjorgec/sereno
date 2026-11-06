import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// The last change per capability (D-85, D-90), the global exclusion write, and the query plans behind them.
@Suite("Device log last change")
struct DeviceLogLastChangeTests {
    let database: AppDatabase
    let log: DeviceLogRepository

    init() throws {
        database = try AppDatabase.inMemory()
        log = DeviceLogRepository(database: database)
    }

    static func entry(
        _ device: String, _ capability: String, _ value: JSONValue, at seconds: Double,
        kind: DeviceLogEntry.Kind = .state
    ) -> DeviceLogEntry {
        DeviceLogEntry(deviceID: device, capability: capability, value: value, kind: kind, observedAt: instant(seconds))
    }

    // MARK: - Correctness

    @Test("an empty log and an unknown device have no changes")
    func emptyLog() async throws {
        #expect(try await log.lastChanges(deviceID: "lamp").isEmpty)
        #expect(try await log.lastChanges(deviceIDs: []).isEmpty)
        try await log.append([Self.entry("plug", "on_off", true, at: 1)])
        #expect(try await log.lastChanges(deviceID: "lamp").isEmpty)
    }

    @Test("interleaved devices: each capability gets its own newest state row, per device")
    func interleavedDevices() async throws {
        try await log.append([
            Self.entry("lamp", "on_off", true, at: 1),
            Self.entry("plug", "on_off", true, at: 2),
            Self.entry("lamp", "brightness", 40, at: 3),
            Self.entry("plug", "power", 12.5, at: 4),
            Self.entry("lamp", "on_off", false, at: 5),
            Self.entry("plug", "on_off", false, at: 6),
            Self.entry("lamp", "brightness", 60, at: 7),
            Self.entry("plug", "power", 13, at: 8),
            Self.entry("lamp", "on_off", true, at: 9),
        ])
        #expect(try await log.lastChanges(deviceID: "lamp") == ["on_off": instant(9), "brightness": instant(7)])
        #expect(try await log.lastChanges(deviceID: "plug") == ["on_off": instant(6), "power": instant(8)])
    }

    @Test("reachability, added and removed rows are not changes of a capability")
    func kindMarkersIgnored() async throws {
        try await log.append([
            Self.entry("lamp", "on_off", true, at: 1),
            Self.entry("lamp", "reachable", false, at: 2, kind: .reachability),
            Self.entry("lamp", "device", "Lamp", at: 3, kind: .removed),
            Self.entry("lamp", "device", "Lamp", at: 4, kind: .added),
            Self.entry("door", "reachable", true, at: 5, kind: .reachability),
        ])
        #expect(try await log.lastChanges(deviceID: "lamp") == ["on_off": instant(1)])
        #expect(try await log.lastChanges(deviceID: "door").isEmpty)
    }

    @Test("an event-like capability counts every row: a repeated press with the same value is the newest change")
    func buttonPresses() async throws {
        try await log.append([
            Self.entry("remote", "button", "single_press", at: 1),
            Self.entry("remote", "button", "single_press", at: 2),
            Self.entry("remote", "button", "single_press", at: 3),
        ])
        #expect(try await log.lastChanges(deviceID: "remote") == ["button": instant(3)])
    }

    @Test("rows of an excluded capability are still returned; hiding them is the runtime's decision")
    func excludedStillStored() async throws {
        try await database.setDeviceLogCapability("power", excluded: true)
        try await log.append([Self.entry("plug", "power", 3, at: 1)])
        #expect(try await log.lastChanges(deviceID: "plug") == ["power": instant(1)])
    }

    @Test("the batch form answers every requested device in one read, empty where nothing is logged")
    func batch() async throws {
        try await log.append([
            Self.entry("lamp", "on_off", true, at: 1),
            Self.entry("plug", "on_off", true, at: 2),
            Self.entry("lamp", "on_off", false, at: 3),
        ])
        let changes = try await log.lastChanges(deviceIDs: ["lamp", "plug", "fan", "lamp"])
        #expect(changes == [
            "lamp": ["on_off": instant(3)],
            "plug": ["on_off": instant(2)],
            "fan": [:],
        ])
    }

    @Test("device ids and slugs are bound parameters: quotes and SQL text are only data")
    func boundParameters() async throws {
        let odd = "lamp' OR '1'='1"
        try await log.append([
            Self.entry("lamp", "on_off", true, at: 1),
            Self.entry(odd, "custom(x'); DROP TABLE device_state_log; --)", 1, at: 2),
        ])
        #expect(try await log.lastChanges(deviceID: "lamp' OR '1'='1 --").isEmpty)
        #expect(try await log
            .lastChanges(deviceID: odd) == ["custom(x'); DROP TABLE device_state_log; --)": instant(2)])
        #expect(try await log.stats().rows == 2)
    }

    // MARK: - Latest logged value

    @Test("the latest state is the newest state row's value and time per capability, other kinds ignored")
    func latestStates() async throws {
        try await log.append([
            Self.entry("lamp", "on_off", true, at: 1),
            Self.entry("lamp", "brightness", 40, at: 2),
            Self.entry("lamp", "on_off", false, at: 3),
            Self.entry("lamp", "reachable", false, at: 4, kind: .reachability),
            Self.entry("plug", "on_off", true, at: 5),
            Self.entry("lamp", "device", "Lamp", at: 6, kind: .added),
        ])
        let states = try await log.latestStates(deviceIDs: ["lamp", "plug", "fan", "lamp"])
        #expect(states == [
            "lamp": [
                "on_off": DeviceLogLatestState(value: false, observedAt: instant(3)),
                "brightness": DeviceLogLatestState(value: 40, observedAt: instant(2)),
            ],
            "plug": ["on_off": DeviceLogLatestState(value: true, observedAt: instant(5))],
            "fan": [:],
        ])
        #expect(try await log.latestStates(deviceIDs: []).isEmpty)
    }

    @Test("two state rows at the same instant: the one written last is the latest")
    func latestStatesTieGoesToLastWritten() async throws {
        try await log.append([
            Self.entry("lamp", "on_off", true, at: 1),
            Self.entry("lamp", "on_off", false, at: 1),
        ])
        #expect(try await log.latestStates(deviceIDs: ["lamp"])["lamp"]?["on_off"]?.value == false)
    }

    @Test("logged values round-trip to the same JSONValue: 50 is 50.0, true stays a boolean, 21.3 stays 21.3")
    func latestStatesRoundTrip() async throws {
        try await log.append([
            Self.entry("lamp", "brightness", .number(50.0), at: 1),
            Self.entry("lamp", "on_off", .bool(true), at: 1),
            Self.entry("lamp", "temperature", .number(21.3), at: 1),
            Self.entry("lamp", "color_hsb", ["h": 120, "s": 50.5, "b": 100], at: 1),
            Self.entry("lamp", "contact", "open", at: 1),
        ])
        let lamp = try #require(try await log.latestStates(deviceIDs: ["lamp"])["lamp"])
        #expect(lamp["brightness"]?.value == .number(50))
        #expect(lamp["on_off"]?.value == .bool(true))
        #expect(lamp["on_off"]?.value != .number(1))
        #expect(lamp["temperature"]?.value == .number(21.3))
        #expect(lamp["color_hsb"]?.value == ["b": 100.0, "h": 120.0, "s": 50.5])
        #expect(lamp["contact"]?.value == "open")
    }

    // MARK: - Query plan, large fixture

    /// 200 000 rows over 20 devices and 8 capabilities (one reachability row in ten), inserted in one statement.
    static func insertLargeFixture(_ database: AppDatabase) async throws {
        try await database.write { db in
            try db.execute(sql: """
            WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < 199999)
            INSERT INTO device_state_log (device_id, capability, value, kind, observed_at)
            SELECT 'device-' || (i % 20),
                CASE WHEN i % 10 = 9 THEN 'reachable' ELSE 'cap-' || (i % 8) END,
                'true',
                CASE WHEN i % 10 = 9 THEN 'reachability' ELSE 'state' END,
                strftime('%Y-%m-%dT%H:%M:%fZ', 1790726400 + i, 'unixepoch')
            FROM n
            """)
        }
    }

    static func plan(_ sql: String, _ database: AppDatabase) async throws -> [String] {
        try await database.read { db in
            try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql, arguments: ["device-3"])
                .map { $0["detail"] as String }
        }
    }

    @Test("the last-change query seeks the v008 covering index and never scans or sorts the log")
    func lastChangesPlan() async throws {
        try await Self.insertLargeFixture(database)
        let plan = try await Self.plan(DeviceLogRepository.lastChangesSQL, database)
        let index = "idx_device_state_log_device_kind_capability_observed_at"
        let logSteps = plan.filter { $0.contains("device_state_log") || $0.contains(" l ") || $0.contains(" m ") }
        #expect(logSteps.count == 3, "plan: \(plan)")
        #expect(
            logSteps.allSatisfy { $0.hasPrefix("SEARCH") && $0.contains("COVERING INDEX \(index)") },
            "plan: \(plan)"
        )
        #expect(plan.contains { $0.contains("TEMP B-TREE") } == false, "plan: \(plan)")
        #expect(plan.contains { $0.hasPrefix("SCAN device_state_log") } == false, "plan: \(plan)")
    }

    @Test("on 200 000 rows the answer matches a brute-force GROUP BY for every device")
    func largeFixtureMatchesBruteForce() async throws {
        try await Self.insertLargeFixture(database)
        let ids = (0 ..< 20).map { "device-\($0)" }
        let fast = try await log.lastChanges(deviceIDs: ids)
        let brute = try await database.read { db in
            try Row.fetchAll(db, sql: """
            SELECT device_id, capability, MAX(observed_at) AS at FROM device_state_log
            WHERE kind = 'state' GROUP BY device_id, capability
            """).map { (
                device: $0["device_id"] as String,
                capability: $0["capability"] as String,
                at: $0["at"] as String
            ) }
        }
        var expected: [String: [String: Date]] = Dictionary(uniqueKeysWithValues: ids.map { ($0, [:]) })
        for row in brute {
            expected[row.device, default: [:]][row.capability] = StoreTimestamp.date(from: row.at)
        }
        #expect(fast == expected)
        #expect(fast["device-3"]?.isEmpty == false)
        #expect(fast.values.allSatisfy { $0["reachable"] == nil })
    }

    @Test("the latest-state query seeks the v008 index for every step and never scans or sorts the log")
    func latestStatesPlan() async throws {
        try await Self.insertLargeFixture(database)
        let plan = try await Self.plan(DeviceLogRepository.latestStatesSQL, database)
        let index = "idx_device_state_log_device_kind_capability_observed_at"
        let indexSteps = plan.filter { $0.contains(index) }
        #expect(indexSteps.count == 3, "plan: \(plan)")
        #expect(indexSteps.allSatisfy { $0.hasPrefix("SEARCH") && $0.contains("COVERING INDEX") }, "plan: \(plan)")
        #expect(plan.contains { $0.hasPrefix("SEARCH s USING INTEGER PRIMARY KEY") }, "plan: \(plan)")
        #expect(plan.contains { $0.contains("TEMP B-TREE") } == false, "plan: \(plan)")
        #expect(plan.contains { $0.hasPrefix("SCAN device_state_log") || $0.hasPrefix("SCAN s") } == false)
    }

    @Test("on 200 000 rows the latest states match a brute-force newest row for every device")
    func latestStatesMatchBruteForce() async throws {
        try await Self.insertLargeFixture(database)
        let ids = (0 ..< 20).map { "device-\($0)" }
        let fast = try await log.latestStates(deviceIDs: ids)
        let changes = try await log.lastChanges(deviceIDs: ids)
        #expect(fast.mapValues { $0.mapValues(\.observedAt) } == changes)
        #expect(fast.values.allSatisfy { $0.values.allSatisfy { $0.value == .bool(true) } })
    }

    // The plan of "View history in Data" is pinned in FlowUI (`DeviceHistoryPlanTests`), which builds the SQL the
    // Data grid really runs for the request; a hand-written query here would test a different statement.

    // MARK: - User SQL over the log stays read-only

    @Test("query mode reads the built-in view with bound values and refuses writes to the log")
    func userSQLReadOnly() async throws {
        try await log.append([Self.entry("lamp", "on_off", true, at: 1), Self.entry("lamp", "on_off", false, at: 2)])
        let tables = database.userTables
        let result = try await tables.query(
            sql: """
            SELECT capability, MAX(observed_at) FROM builtin_device_events
            WHERE device_id = ? AND capability = ? AND kind = 'state' GROUP BY capability
            """,
            arguments: [.text("lamp"), .text("on_off")]
        )
        #expect(result.rows.count == 1)
        await #expect(throws: (any Error).self) {
            try await tables.query(sql: "DELETE FROM device_state_log")
        }
        await #expect(throws: (any Error).self) {
            try await tables.query(sql: "WITH x AS (SELECT 1) UPDATE device_state_log SET value = 'null'")
        }
        #expect(try await log.stats().rows == 2)
    }

    // MARK: - Exclusion setting

    @Test("setDeviceLogCapability adds once, keeps the others in order and removes")
    func exclusionWrite() async throws {
        #expect(try await database.deviceLogExcludedCapabilities().isEmpty)
        #expect(try await database.setDeviceLogCapability("power", excluded: true) == ["power"])
        #expect(try await database.setDeviceLogCapability("custom(1A)", excluded: true) == ["power", "custom(1A)"])
        #expect(try await database.setDeviceLogCapability("power", excluded: true) == ["power", "custom(1A)"])
        #expect(try await database.setDeviceLogCapability("custom(1A)", excluded: false) == ["power"])
        #expect(try await database.setDeviceLogCapability("absent", excluded: false) == ["power"])
        #expect(try await database.deviceLogExcludedCapabilities() == ["power"])
    }
}
