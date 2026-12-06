import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

/// How long a header menu's value list takes on a big table (D-106): ~40,000 rows shaped like the Device events
/// log (90 devices, 25 capabilities, 30 days), in a temporary file database, through the same SQL the app runs
/// (`RowListSQL.distinctSQL` over the built-in view, `UserTables.distinctValues` over a user table).
///
/// `VALUE_LIST_PROBE_PRINT=1 swift test --filter ValueListTiming` prints every measurement. The test asserts only a
/// generous bound (the machine may be busy): the numbers are for the report.
@Suite("Value list timing (D-106)", .serialized)
struct ValueListTimingTests {
    private static let rows = 40000
    private static let devices = 90
    private static let capabilities = 25
    private static let now = StoreTimestamp.date(from: "2026-11-06T18:00:00.000Z") ?? Date()

    /// Fills `device_state_log` / `devices_cache` and a user table `events` with the same invented rows.
    private static func fill(_ database: AppDatabase) async throws {
        try await database.write { db in
            for device in 0 ..< devices {
                try db.execute(
                    sql: """
                    INSERT INTO devices_cache (id, backend, name, room, type) VALUES (?, 'simulated', ?, ?, 'light')
                    """,
                    arguments: ["dev-\(device)", "Device \(device)", device % 9 == 0 ? nil : "Room \(device % 12)"]
                )
            }
            var generator = SplitMix(seed: 7)
            let span = 30.0 * 86400
            for index in 0 ..< rows {
                let device = Int(generator.next() % UInt64(devices))
                let capability = Int(generator.next() % UInt64(capabilities))
                let value = capability < 5 ? (generator.next() % 2 == 0 ? "true" : "false")
                    : String(Double(generator.next() % 2000) / 10)
                let at = now.addingTimeInterval(-span * Double(rows - index) / Double(rows))
                try db.execute(
                    sql: """
                    INSERT INTO device_state_log (device_id, capability, value, observed_at, previous, kind)
                    VALUES (?, ?, ?, ?, NULL, 'state')
                    """,
                    arguments: ["dev-\(device)", "capability\(capability)", value, StoreTimestamp.string(from: at)]
                )
            }
        }
        let tables = UserTables(database: database)
        try await tables.createTable("events", columns: [
            DeclaredColumn(name: "device", type: .text), DeclaredColumn(name: "capability", type: .text),
            DeclaredColumn(name: "reading", type: .number), DeclaredColumn(name: "seen_at", type: .datetime),
            DeclaredColumn(name: "token", type: .text),
        ])
        var generator = SplitMix(seed: 11)
        var batch: [JSONValue] = []
        for index in 0 ..< rows {
            let at = now.addingTimeInterval(-30 * 86400 * Double(rows - index) / Double(rows))
            batch.append([
                "device": .string("Device \(generator.next() % UInt64(devices))"),
                "capability": .string("capability\(generator.next() % UInt64(capabilities))"),
                "reading": .number(Double(generator.next() % 2000) / 10),
                "seen_at": .string(StoreTimestamp.string(from: at)),
                "token": .string("t-\(index)"),
            ])
        }
        _ = try await tables.insert(rows: batch, into: "events")
    }

    private struct Probe {
        let label: String
        let run: @Sendable (UserTables) async throws -> Int
    }

    private static func viewProbe(
        _ label: String, _ expression: String, _ type: ColumnType, search: String = ""
    ) -> Probe {
        Probe(label: "Device events · \(label)") { tables in
            let fragment = RowListSQL.distinctSQL(
                expression: expression, type: type, source: ("FROM builtin_device_events", []), valueSearch: search,
                limit: RowListSQL.listLimit
            )
            return try await tables.query(sql: fragment.sql, arguments: fragment.arguments, limit: 1000).rows.count
        }
    }

    private static func tableProbe(_ label: String, _ column: String, search: String = "") -> Probe {
        Probe(label: "user table · \(label)") { tables in
            try await tables.distinctValues(in: "events", column: column, valueSearch: search, now: now).values.count
        }
    }

    private static let probes: [Probe] = [
        viewProbe("capability (25 values)", "capability", .text),
        viewProbe("device (90 values)", "COALESCE(device_name, device_id)", .text),
        viewProbe("value (high cardinality)", "value", .text),
        viewProbe("observed_at (30 days)", "observed_at", .datetime),
        viewProbe("id (40,000 numbers)", "id", .number),
        tableProbe("capability (25 values)", "capability"),
        tableProbe("token (40,000 values)", "token"),
        tableProbe("seen_at (30 days)", "seen_at"),
        tableProbe("reading (2,000 numbers)", "reading"),
        // "Search values" (folded with `sereno_lower`, a Swift call per distinct key).
        viewProbe("value, search \"1\"", "value", .text, search: "1"),
        viewProbe("observed_at, search \"nov\"", "observed_at", .datetime, search: "nov"),
        tableProbe("token, search \"T-1\"", "token", search: "T-1"),
        tableProbe("capability, search \"É\"", "capability", search: "É"),
    ]

    @Test("every list on 40,000 rows answers within 5 s, cold and warm (a generous bound for a loaded machine)")
    func timings() async throws {
        let prints = ProcessInfo.processInfo.environment["VALUE_LIST_PROBE_PRINT"] != nil
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("value-list-probe-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent(AppDatabase.fileName, isDirectory: false)
        try await Self.fill(AppDatabase.open(at: url))
        var lines: [String] = []
        for probe in Self.probes {
            // Cold: a fresh pool on the file, so SQLite's page cache is empty (the OS file cache is not).
            let fresh = try UserTables(database: AppDatabase.open(at: url))
            let clock = ContinuousClock()
            var count = 0
            let cold = try await clock.measure { count = try await probe.run(fresh) }
            var warm: [Duration] = []
            for _ in 0 ..< 5 {
                try await warm.append(clock.measure { _ = try await probe.run(fresh) })
            }
            let best = warm.min() ?? .zero
            lines.append("\(probe.label): \(count) values, cold \(Self.ms(cold)) ms, warm \(Self.ms(best)) ms")
            #expect(
                cold < PerfBudget.scaled(.seconds(5)) && best < PerfBudget.scaled(.seconds(5)),
                "\(probe.label) took \(cold) / \(best)"
            )
        }
        if prints {
            print(lines.joined(separator: "\n"))
        }
    }

    private static func ms(_ duration: Duration) -> String {
        let (seconds, attos) = duration.components
        return String(format: "%.1f", Double(seconds) * 1000 + Double(attos) / 1e15)
    }
}

/// A small deterministic generator, so the invented rows are the same on every run.
private struct SplitMix {
    var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
