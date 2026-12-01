// HomeScopedSampleTests — the sample dashboards' SQL honours `:home` (ADR 0041 §7): a one-home dashboard counts only
// that home's runs, silent Flows and humidity samples; an All-homes dashboard (`:home` NULL) counts every home.

import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Sample dashboards filter by :home")
struct HomeScopedSampleTests {
    static let homeA = HomeID("home-a")
    static let beach = HomeID("beach")

    /// Two homes, one schedule Flow each that never ran (so both are silent), one failed run in Home A and one
    /// succeeded run in Beach House, and one humidity sensor per home.
    static func makeDatabase(now: Date) async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await HomeRepository(database: database).upsert([
            HomeUpsert(id: homeA, name: "Home A", isPrimary: true),
            HomeUpsert(id: beach, name: "Beach House"),
        ])
        let stamp = StoreTimestamp.string(from: now.addingTimeInterval(-3600))
        try await database.write { db in
            for (flow, home) in [("a", homeA.rawValue), ("b", beach.rawValue), ("c", homeA.rawValue)] {
                try db.execute(sql: """
                INSERT INTO flows (id, slug, name, enabled, created_at, updated_at, home_id)
                VALUES (?, ?, ?, 1, ?, ?, ?)
                """, arguments: ["f-\(flow)", "flow_\(flow)", "Flow \(flow)", stamp, stamp, home])
                try db.execute(
                    sql: "INSERT INTO actions (id, flow_id, slug, type, name) VALUES (?, ?, 'start', ?, 'Start')",
                    arguments: ["t-\(flow)", "f-\(flow)", flow == "c" ? "webhook" : "schedule"]
                )
            }
            for (run, flow, status) in [("r-1", "c", "failed"), ("r-2", "b", "succeeded")] {
                try db.execute(sql: """
                INSERT INTO runs (id, flow_id, flow_version, trigger_action_id, status, started_at, finished_at)
                VALUES (?, ?, 1, ?, ?, ?, ?)
                """, arguments: [run, "f-\(flow)", "t-\(flow)", status, stamp, stamp])
            }
            for (device, home, value) in [("d-a", homeA.rawValue, 40), ("d-b", beach.rawValue, 60)] {
                try db.execute(sql: """
                INSERT INTO devices_cache (id, backend, name, room, type, home_id)
                VALUES (?, 'simulated', 'Humidity Sensor', 'Living Room', 'sensor', ?)
                """, arguments: [device, home])
                try db.execute(sql: """
                INSERT INTO device_state_log (device_id, capability, value, observed_at)
                VALUES (?, 'humidity', ?, ?)
                """, arguments: [device, "\(value)", stamp])
            }
        }
        return database
    }

    static func value(
        of title: String, in panels: [Panel], home: HomeID?, now: Date, database: AppDatabase
    ) async throws -> [[JSONValue]] {
        let panel = try #require(panels.first { $0.title == title })
        let parameters = PanelQueryParameters(
            from: now.addingTimeInterval(-86400), to: now, bucketSeconds: 3600, home: home
        )
        return try await database.userTables.query(sql: panel.sql, parameters: parameters, deadline: .seconds(2)).rows
    }

    @Test("Automation health: failure rate and silent Flows per home, every home when :home is NULL")
    func automationHealth() async throws {
        let now = Date()
        let database = try await Self.makeDatabase(now: now)
        let panels = Dashboard.automationHealthPanels()
        func rows(_ title: String, _ home: HomeID?) async throws -> [[JSONValue]] {
            try await Self.value(of: title, in: panels, home: home, now: now, database: database)
        }
        #expect(try await rows("Failure rate", Self.homeA) == [[100.0]])
        #expect(try await rows("Failure rate", Self.beach) == [[0.0]])
        #expect(try await rows("Failure rate", nil) == [[50.0]])
        #expect(try await rows("Last failures", Self.beach).isEmpty)
        #expect(try await rows("Last failures", Self.homeA).count == 1)
        #expect(try await rows("Flows silent for a day", Self.homeA).map { $0[0] } == ["Flow a"])
        #expect(try await rows("Flows silent for a day", Self.beach).isEmpty)
        #expect(try await rows("Flows silent for a day", nil).map { $0[0] } == ["Flow a"])
    }

    @Test("Humidity over the device log averages only the dashboard's home; the user-table source is unchanged")
    func humidity() async throws {
        let now = Date()
        let database = try await Self.makeDatabase(now: now)
        let panels = Dashboard.humidityPanels(source: .deviceLog)
        let average = "Average humidity"
        func rows(_ home: HomeID?) async throws -> [[JSONValue]] {
            try await Self.value(of: average, in: panels, home: home, now: now, database: database)
        }
        #expect(try await rows(Self.homeA) == [[40.0]])
        #expect(try await rows(Self.beach) == [[60.0]])
        #expect(try await rows(nil) == [[50.0]])
        #expect(!Dashboard.humidityPanels(source: .userTable).contains { $0.sql.contains(":home") })
    }
}
