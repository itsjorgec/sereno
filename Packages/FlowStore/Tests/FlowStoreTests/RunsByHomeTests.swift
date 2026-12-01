// RunsByHomeTests — the run listings filter by home in the query (ADR 0041 §2, D-158; QA round 3): the runs drawer's
// `RunRepository.runs(home:)` keeps a home's Flows and the unassigned ones, the MCP `list_runs` read
// (`RunViewsRepository.runs(home:)`) keeps the home's Flows only, and paging never skips a run another home's
// newer runs pushed past a page.

import FlowEngine
@testable import FlowStore
import Foundation
import GRDB
import Testing

@Suite("Runs listed per home")
struct RunsByHomeTests {
    static let homeA = HomeID("home-a")
    static let beach = HomeID("beach")
    static let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    /// A stable UUID text per invented name (the repositories read ids as UUIDs).
    static func id(_ name: String) -> String {
        let digits = name.unicodeScalars.map { String(format: "%02x", $0.value) }.joined()
        let padded = String(repeating: "0", count: max(0, 12 - digits.count)) + digits
        return "00000000-0000-4000-8000-" + padded.suffix(12)
    }

    /// Flow `a` in Home A, `b` in Beach House, `u` unassigned; Home A's two runs are older than Beach House's ten,
    /// and one Beach House run shares Home A's newest instant.
    static func makeDatabase() async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await HomeRepository(database: database).upsert([
            HomeUpsert(id: homeA, name: "Home A", isPrimary: true),
            HomeUpsert(id: beach, name: "Beach House"),
        ])
        let stamp = StoreTimestamp.string(from: t0)
        try await database.write { db in
            for (flow, home) in [("a", homeA.rawValue), ("b", beach.rawValue), ("u", nil)] {
                try db.execute(sql: """
                INSERT INTO flows (id, slug, name, created_at, updated_at, home_id) VALUES (?, 'tick', ?, ?, ?, ?)
                """, arguments: [Self.id("f-\(flow)"), "Tick \(flow)", stamp, stamp, home])
                try db.execute(
                    sql: "INSERT INTO actions (id, flow_id, slug, type, name) VALUES (?, ?, 'start', 'schedule', 'S')",
                    arguments: [Self.id("t-\(flow)"), Self.id("f-\(flow)")]
                )
            }
            // Run name → seconds after t0; the Flow is the name's first letter.
            var runs: [String: Double] = ["a-1": 0, "a-2": 10, "b-0": 10, "u-1": 5]
            for index in 1 ... 10 {
                runs["b-\(index)"] = 10 + Double(index)
            }
            for (id, offset) in runs {
                let flow = String(id.prefix(1))
                let started = StoreTimestamp.string(from: t0.addingTimeInterval(offset))
                try db.execute(sql: """
                INSERT INTO runs (id, flow_id, flow_version, trigger_action_id, status, started_at, finished_at)
                VALUES (?, ?, 1, ?, 'succeeded', ?, ?)
                """, arguments: [Self.id(id), Self.id("f-\(flow)"), Self.id("t-\(flow)"), started, started])
            }
        }
        return database
    }

    @Test("the drawer's listing: the home's Flows and the unassigned ones, paged with the cursor")
    func drawer() async throws {
        let database = try await Self.makeDatabase()
        let repository = RunRepository(database: database)
        let first = try await repository.runs(home: Self.homeA, limit: 2)
        #expect(first.map(\.flowID.description).count == 2)
        let page = try await repository.runs(cursor: first.last.map(RunCursor.init(run:)), home: Self.homeA, limit: 2)
        let all = try await repository.runs(home: Self.homeA, limit: 50)
        #expect(all.count == 3, "Home A's two runs and the unassigned Flow's one")
        #expect((first + page).map(\.id) == all.map(\.id))
        #expect(try await repository.runs(home: Self.beach, limit: 50).count == 12)
        #expect(try await repository.runs(limit: 50).count == 14)
    }

    @Test("the view's listing: only the home's Flows; the same slug in another home stays out")
    func view() async throws {
        let database = try await Self.makeDatabase()
        let views = RunViewsRepository(database: database)
        let mine = try await views.runs(flowSlug: "tick", home: Self.homeA, limit: 5)
        #expect(mine.map(\.id) == [Self.id("a-2"), Self.id("a-1")])
        #expect(try await views.runs(flowSlug: "tick", home: Self.beach, limit: 50).count == 11)
        #expect(try await views.runs(flowSlug: "tick", limit: 50).count == 14)
    }
}
