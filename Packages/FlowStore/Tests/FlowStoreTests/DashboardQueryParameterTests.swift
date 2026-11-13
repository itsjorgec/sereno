import FlowEngine
@testable import FlowStore
import Foundation
import Testing

/// Named panel parameters (ADR 0031 §3 wave 2, D-119): `:from`, `:to` and `:bucket_seconds` bound by name only
/// when the statement names them, everything else refused, and the bucketing idiom DESIGN §14 documents, run on
/// the real SQLite.
@Suite("Dashboard query parameters")
struct DashboardQueryParameterTests {
    /// 2026-09-30T18:00:00Z.
    private static let t0 = Date(timeIntervalSince1970: 1_790_791_200)

    private static let parameters = PanelQueryParameters(
        from: t0, to: t0.addingTimeInterval(3600), bucketSeconds: 300
    )

    /// `user_humidity` with an `observed_at` text column: rows at +0 s, +250 ms past 4 min, +10 min and +2 h.
    private func makeTables() async throws -> UserTables {
        let tables = try AppDatabase.inMemory().userTables
        try await tables.createTable("humidity", columns: [
            DeclaredColumn(name: "observed_at", type: .text), DeclaredColumn(name: "value", type: .number),
            DeclaredColumn(name: "room", type: .text),
        ])
        for (offset, value) in [(0.0, 40.0), (245.25, 42.0), (600.0, 50.0), (7200.0, 60.0)] {
            let stamp = StoreTimestamp.string(from: Self.t0.addingTimeInterval(offset))
            try await tables.insert(
                ["observed_at": .string(stamp), "value": .number(value), "room": "Bath"], into: "humidity"
            )
        }
        return tables
    }

    @Test("a statement with :from and :to gets both, bound as StoreTimestamp text")
    func both() async throws {
        let tables = try await makeTables()
        let result = try await tables.query(
            sql: "SELECT count(*), :from, :to FROM user_humidity WHERE observed_at BETWEEN :from AND :to",
            parameters: Self.parameters, deadline: .seconds(2)
        )
        #expect(result.rows == [[3, "2026-09-30T18:00:00.000Z", "2026-09-30T19:00:00.000Z"]])
        #expect(result.parameterNames == [":from", ":to"])
        #expect(result.usesTimeRange)
    }

    @Test("a statement with only :from uses the time range; :bucket_seconds alone does not")
    func one() async throws {
        let tables = try await makeTables()
        let from = try await tables.query(
            sql: "SELECT count(*) FROM user_humidity WHERE observed_at >= :from",
            parameters: Self.parameters, deadline: nil
        )
        #expect(from.rows == [[4]])
        #expect(from.parameterNames == [":from"])
        #expect(from.usesTimeRange)
        let bucket = try await tables.query(sql: "SELECT :bucket_seconds", parameters: Self.parameters, deadline: nil)
        #expect(bucket.rows == [[300]])
        #expect(bucket.columns.first?.type == .number)
        #expect(!bucket.usesTimeRange)
    }

    @Test("a statement with no parameter runs and reports none")
    func none() async throws {
        let tables = try await makeTables()
        let result = try await tables.query(
            sql: "SELECT count(*) FROM user_humidity", parameters: Self.parameters, deadline: nil
        )
        #expect(result.rows == [[4]])
        #expect(result.parameterNames.isEmpty)
        #expect(!result.usesTimeRange)
    }

    @Test("an unknown name, another prefix, a numbered or a positional parameter fails the panel", arguments: [
        ("SELECT :since", ":since"), ("SELECT @from", "@from"), ("SELECT $to", "$to"), ("SELECT ?", "?"),
        ("SELECT ?1", "?1"), ("SELECT :from, :x", ":x"),
    ])
    func unknown(sql: String, name: String) async throws {
        let tables = try await makeTables()
        do {
            _ = try await tables.query(sql: sql, parameters: Self.parameters, deadline: nil)
            Issue.record("expected an unknown-parameter error for \(sql)")
        } catch let error as QueryError {
            #expect(error.kind == .unknownParameter(name))
            #expect(error.message.hasPrefix("Unknown parameter \(name);"))
        }
    }

    @Test("values are bound: a hostile range string stays a value")
    func bound() async throws {
        let tables = try await makeTables()
        let result = try await tables.query(
            sql: "SELECT typeof(:from), typeof(:bucket_seconds)", parameters: Self.parameters, deadline: nil
        )
        #expect(result.rows == [["text", "integer"]])
    }

    @Test("the Data tab path is unchanged: a named parameter without panel values is a count mismatch")
    func dataTabUnchanged() async throws {
        let tables = try await makeTables()
        await #expect(throws: QueryError(
            kind: .sqlite, message: "The query takes a different number of values than it was given."
        )) {
            try await tables.query(sql: "SELECT :from")
        }
        let positional = try await tables.query(sql: "SELECT ?", arguments: [.integer(7)])
        #expect(positional.rows == [[7]])
        #expect(positional.parameterNames.isEmpty)
    }

    @Test("SQLite parses StoreTimestamp text: strftime('%s') and unixepoch agree, buckets group by :bucket_seconds")
    func bucketIdiom() async throws {
        let tables = try await makeTables()
        let epoch = try await tables.query(
            sql: "SELECT strftime('%s', '2026-09-30T18:04:05.250Z'), unixepoch('2026-09-30T18:04:05.250Z')"
        )
        #expect(epoch.rows == [["1790791445", 1_790_791_445]])
        let grouped = try await tables.query(sql: """
        SELECT strftime('%Y-%m-%dT%H:%M:%SZ', (unixepoch(observed_at) / :bucket_seconds) * :bucket_seconds,
          'unixepoch') AS bucket, round(avg(value), 1) AS humidity
        FROM user_humidity WHERE observed_at BETWEEN :from AND :to
        GROUP BY (strftime('%s', observed_at) / :bucket_seconds) ORDER BY bucket
        """, parameters: Self.parameters, deadline: nil)
        #expect(grouped.rows == [["2026-09-30T18:00:00Z", 41], ["2026-09-30T18:10:00Z", 50]])
        #expect(grouped.parameterNames == [":from", ":to", ":bucket_seconds"])
    }

    @Test("the humidity sample panels run with the named parameters and follow the range (D-119)")
    func humiditySamples() async throws {
        let tables = try await makeTables()
        let user = Dashboard.humidityPanels(source: .userTable)
        let average = try await tables.query(sql: user[0].sql, parameters: Self.parameters, deadline: nil)
        #expect(average.rows == [[44]])
        #expect(average.usesTimeRange)
        let byRoom = try await tables.query(sql: user[1].sql, parameters: Self.parameters, deadline: nil)
        #expect(byRoom.rows == [["Bath", 44]])
        let overTime = try await tables.query(sql: user[2].sql, parameters: Self.parameters, deadline: nil)
        #expect(overTime.rows == [["2026-09-30T18:00:00Z", "Bath", 41], ["2026-09-30T18:10:00Z", "Bath", 50]])
        #expect(overTime.columns.first?.type == .datetime)
        #expect(overTime.parameterNames == [":from", ":to", ":bucket_seconds"])
        for panel in Dashboard.humidityPanels(source: .deviceLog) {
            let result = try await tables.query(sql: panel.sql, parameters: Self.parameters, deadline: nil)
            #expect(result.usesTimeRange)
        }
    }
}
