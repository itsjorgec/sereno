import FlowEngine
@_spi(Testing) @testable import FlowStore
import Foundation
import Testing

@Suite("UserTables query plan (tests only)")
struct UserTablesQueryPlanTests {
    private func makeDatabase() async throws -> AppDatabase {
        let database = try AppDatabase.inMemory()
        try await database.userTables.createTable("lamps", columns: [
            DeclaredColumn(name: "room", type: .text),
            DeclaredColumn(name: "level", type: .number),
        ])
        try await database.userTables.insert(["room": "attic", "level": 3], into: "lamps")
        return database
    }

    private func refusal(
        _ sql: String, in database: AppDatabase, sourceLocation: SourceLocation = #_sourceLocation
    ) async -> QueryError? {
        do {
            _ = try await database.userTables.queryPlan(sql: sql)
            Issue.record("Expected a refusal for: \(sql)", sourceLocation: sourceLocation)
            return nil
        } catch {
            return error as? QueryError
        }
    }

    private func rowCount(_ database: AppDatabase) async throws -> Int {
        try await database.userTables.query(sql: "SELECT * FROM user_lamps").rows.count
    }

    @Test("an allowlisted SELECT with a bound argument returns plan lines")
    func acceptsSelect() async throws {
        let database = try await makeDatabase()
        let plan = try await database.userTables.queryPlan(
            sql: "SELECT * FROM user_lamps WHERE room = ?", arguments: [.text("attic")]
        )
        #expect(!plan.isEmpty)
        #expect(plan.contains { $0.contains("user_lamps") })
    }

    @Test("a WITH ... SELECT is planned")
    func acceptsWith() async throws {
        let database = try await makeDatabase()
        let plan = try await database.userTables.queryPlan(
            sql: "WITH l AS (SELECT * FROM user_lamps) SELECT * FROM l WHERE level > ?", arguments: [.number(1)]
        )
        #expect(!plan.isEmpty)
    }

    @Test("writes and DDL are refused and change nothing", arguments: [
        "INSERT INTO user_lamps (room) VALUES ('x')",
        "UPDATE user_lamps SET room = 'x'",
        "DELETE FROM user_lamps",
        "DROP TABLE user_lamps",
        "WITH l AS (SELECT 1) DELETE FROM user_lamps",
    ])
    func refusesWrites(sql: String) async throws {
        let database = try await makeDatabase()
        let error = try #require(await refusal(sql, in: database))
        #expect(error.kind == .notReadOnly)
        #expect(try await rowCount(database) == 1)
    }

    @Test("a table outside the allowlist is refused")
    func refusesForbiddenTable() async throws {
        let database = try await makeDatabase()
        let error = try #require(await refusal("SELECT * FROM sqlite_master", in: database))
        guard case .forbiddenTable = error.kind else {
            Issue.record("Expected forbiddenTable, got \(error.kind)")
            return
        }
        let flows = try #require(await refusal("SELECT * FROM flows", in: database))
        guard case .forbiddenTable = flows.kind else {
            Issue.record("Expected forbiddenTable for an engine table, got \(flows.kind)")
            return
        }
    }

    @Test("two statements are refused as in query mode, and the second one never runs")
    func refusesTwoStatements() async throws {
        let database = try await makeDatabase()
        let sql = "SELECT 1; DELETE FROM user_lamps"
        let planned = try #require(await refusal(sql, in: database))
        #expect(planned.kind == .multipleStatements)
        #expect(try await rowCount(database) == 1)
        let queried = await #expect(throws: QueryError.self) { try await database.userTables.query(sql: sql) }
        #expect(queried?.kind == planned.kind)
        #expect(try await rowCount(database) == 1)
    }

    @Test("empty text is refused")
    func refusesEmpty() async throws {
        let database = try await makeDatabase()
        let error = try #require(await refusal("  -- nothing", in: database))
        #expect(error.kind == .notReadOnly)
    }
}
