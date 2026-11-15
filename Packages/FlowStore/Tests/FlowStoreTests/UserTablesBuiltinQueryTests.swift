import FlowEngine
@testable import FlowStore
import Foundation
import Testing

@Suite("UserTables query: built-in views and bound arguments")
struct UserTablesBuiltinQueryTests {
    private func makeReadings() async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("readings", columns: [DeclaredColumn(name: "room", type: .text)])
        for room in ["attic", "garage", "attic"] {
            try await database.userTables.insert(["room": .string(room)], into: "readings")
        }
        return database
    }

    @Test("query admits builtin_device_events and the tables behind it, nothing else (D-57)")
    func queryAdmitsBuiltinViews() async throws {
        let database = try await makeReadings()
        let log = DeviceLogRepository(database: database)
        try await log.upsertDevices([
            DeviceCacheRow(
                id: "lamp", backend: "sim", name: "Lamp", room: "Den", type: "light", capabilities: [],
                lastSeen: nil, reachable: true, removedAt: nil
            ),
        ])
        try await log.append([DeviceLogEntry(
            deviceID: "lamp", capability: "on", value: true, previous: false, kind: .state,
            observedAt: Date(timeIntervalSince1970: 1_800_000_000)
        )])
        let tables = database.userTables
        #expect(UserTables.builtinViews == ["builtin_device_events", "builtin_flow_runs", "builtin_flows"])
        let result = try await tables.query(sql: "SELECT device_name, room, capability FROM builtin_device_events")
        #expect(result.rows == [["Lamp", "Den", "on"]])
        _ = try await tables.query(sql: "SELECT COUNT(*) FROM device_state_log")
        _ = try await tables.query(sql: "SELECT COUNT(*) FROM devices_cache")
        for table in ["runs", "flows", "credentials", "settings"] {
            do {
                _ = try await tables.query(sql: "SELECT e.id FROM builtin_device_events e JOIN \(table) ON 1")
                Issue.record("expected \(table) to be refused")
            } catch let error as QueryError {
                #expect(error.kind == .forbiddenTable(table))
                #expect(error.message.hasPrefix("Queries can read only user tables (user_*) and the built-in views"))
            }
        }
    }

    @Test("query binds arguments to placeholders and rejects a wrong count")
    func queryBindsArguments() async throws {
        let tables = try await makeReadings().userTables
        let hostile = "attic' OR 1=1 --"
        let none = try await tables.query(
            sql: "SELECT COUNT(*) FROM user_readings WHERE json_extract(data, '$.room') = ?",
            arguments: [.text(hostile)]
        )
        #expect(none.rows == [[0]])
        let some = try await tables.query(
            sql: "SELECT COUNT(*) FROM user_readings WHERE json_extract(data, '$.room') = ? AND id >= ?",
            arguments: [.text("attic"), .number(1)]
        )
        #expect((some.rows.first?.first?.intValue ?? 0) > 0)
        do {
            _ = try await tables.query(sql: "SELECT ? , ?", arguments: [.number(1)])
            Issue.record("expected a count error")
        } catch let error as QueryError {
            #expect(error.kind == .sqlite)
        }
    }
}
