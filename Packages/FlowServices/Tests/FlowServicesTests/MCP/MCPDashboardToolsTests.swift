// MCPDashboardToolsTests — `list_dashboards`, `get_dashboard`, `validate_dashboard` and `create_or_update_dashboard`
// (ADR 0044 §1 to §4): the skill's real dashboards, the replace / ownership rule, SQL writes refused by the panel
// guard, redaction, the panel cap and home scoping.

import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Synchronization
import Testing

@Suite("MCP tools: dashboards (ADR 0044)", .timeLimit(.minutes(1)))
struct MCPDashboardToolsTests {
    private func started() async throws -> MCPRuntimeHarness {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        return harness
    }

    /// A skill example (`.claude/skills/sereno-flows/references/examples/<name>`) as JSON.
    static func example(_ name: String) throws -> JSONValue {
        let root = try #require(DocsFixture.repository.examplesRoot)
        let url = root.appendingPathComponent(name)
        return try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url))
    }

    /// A version 2 document with `panels` table panels laid out three to a row.
    static func document(
        slug: String = "energy", name: String = "Energy", scope: String = "home", sql: [String] = ["SELECT 1 AS one"],
        id: String = "00000000-0000-4000-8000-0000000000D1", description: String? = nil
    ) -> JSONValue {
        let panels: [JSONValue] = sql.enumerated().map { index, text in
            [
                "id": .string(String(format: "00000000-0000-4000-8000-%012d", 1000 + index)),
                "title": .string("Panel \(index)"), "x": .number(Double(index % 3 * 4)),
                "y": .number(Double(index / 3 * 2)), "w": 4, "h": 2, "visualization": "table",
                "sql": .string(text), "options": [:],
            ]
        }
        var dashboard: [String: JSONValue] = [
            "id": .string(id), "slug": .string(slug), "name": .string(name), "grid": ["columns": 12],
            "panels": .array(panels),
        ]
        if let description {
            dashboard["description"] = .string(description)
        }
        return [
            "format": "sereno.dashboard", "format_version": 2, "exported_at": "2026-12-06T00:00:00Z",
            "app_version": "0.5.0", "home_scope": .string(scope), "dashboard": .object(dashboard),
        ]
    }

    /// A dashboard saved the way the app saves one (the user's).
    @discardableResult
    static func saveAsUser(
        _ harness: MCPRuntimeHarness, slug: String, id: UUID = UUID(), description: String? = nil
    ) async throws -> Dashboard {
        let dashboard = try Dashboard(
            id: id, slug: #require(Slug(rawValue: slug)), name: "Mine", description: description,
            homeID: HomeID(MCPRuntimeHarness.homeA)
        )
        try await harness.runtime.saveDashboard(dashboard)
        return dashboard
    }

    /// The stored dashboard with `slug`; fails the test when there is none.
    static func stored(_ harness: MCPRuntimeHarness, _ slug: String) async throws -> Dashboard {
        let parsed = try #require(Slug(rawValue: slug))
        let dashboard = try await harness.runtime.loadDashboard(slug: parsed)
        return try #require(dashboard)
    }

    // MARK: Real fixtures and the happy path

    @Test("the skill's two dashboards validate clean, dry run included")
    func realFixturesValidate() async throws {
        let harness = try await started()
        for name in ["humidity.dashboard.json", "automation-health.dashboard.json"] {
            let answer = try await harness.call("validate_dashboard", ["document": Self.example(name)])
            #expect(!answer.isError, "\(name)")
            #expect(answer.structured["ok"] == true, "\(name): \(answer.structured["issues"] ?? .null)")
            #expect(answer.structured["issues"]?.arrayValue?.isEmpty == true, "\(name)")
            #expect(answer.structured["notice"] == .string(DashboardValidator.sqlGuardNotice))
        }
    }

    @Test("create → list → get → replace: fresh id, All homes from the fixture's scope, replaceable, round trip")
    func happyPath() async throws {
        let harness = try await started()
        let fixture = try Self.example("humidity.dashboard.json")
        let created = try await harness.call("create_or_update_dashboard", ["document": fixture])
        #expect(!created.isError, "\(created.text)")
        #expect(created.structured["slug"] == "humidity")
        #expect(created.structured["home"] == .null)
        #expect(created.structured["home_scope"] == "all")
        #expect(created.structured["replaced"] == false)
        #expect(created.structured["panel_count"] == .number(Double(fixture["dashboard"]?["panels"]?.arrayValue?
                .count ?? -1)))

        let stored = try await Self.stored(harness, "humidity")
        #expect(stored.id.uuidString != fixture["dashboard"]?["id"]?.stringValue)

        let listed = try await harness.call("list_dashboards").structured
        let entry = try #require(listed["dashboards"]?.arrayValue?.first { $0["slug"] == "humidity" })
        #expect(entry["replaceable"] == true)
        #expect(entry["home_scope"] == "all")
        #expect(entry["home"] == .null)
        #expect(listed["home"] == ["id": .string(MCPRuntimeHarness.homeA), "name": "Home A"])

        let got = try await harness.call("get_dashboard", ["slug": "humidity"])
        #expect(!got.isError)
        #expect(got.structured["replaceable"] == true)
        var document = try #require(got.structured["document"])
        #expect(document["format"] == "sereno.dashboard")
        #expect(document["home_scope"] == "all")
        #expect(document["dashboard"]?["panels"] == fixture["dashboard"]?["panels"])

        // Edit and send it back over the assistant's own draft.
        guard case var .object(root) = document, case var .object(dashboard) = root["dashboard"] else {
            Issue.record("not an object")
            return
        }
        dashboard["name"] = "Humidity (edited)"
        root["dashboard"] = .object(dashboard)
        document = .object(root)
        let replaced = try await harness.call(
            "create_or_update_dashboard", ["document": document, "replace_slug": "humidity"]
        )
        #expect(!replaced.isError, "\(replaced.text)")
        #expect(replaced.structured["replaced"] == true)
        let again = try await Self.stored(harness, "humidity")
        #expect(again.id == stored.id)
        #expect(again.name == "Humidity (edited)")
        #expect(try await harness.runtime.dashboards().count == 1)
    }

    @Test("a home-scoped document is saved into the resolved home")
    func homeScope() async throws {
        let harness = try await started()
        let saved = try await harness.call("create_or_update_dashboard", [
            "document": Self.document(slug: "beach", scope: "home"), "home": "Beach House",
        ])
        #expect(!saved.isError, "\(saved.text)")
        #expect(saved.structured["home"] == ["id": .string(MCPRuntimeHarness.beachHouse), "name": "Beach House"])
        #expect(saved.structured["home_scope"] == "home")
        // Home A's list does not show Beach House's dashboard; Beach House's does.
        let homeA = try await harness.call("list_dashboards").structured["dashboards"]?.arrayValue ?? []
        #expect(!homeA.contains { $0["slug"] == "beach" })
        let beach = try await harness.call("list_dashboards", ["home": "Beach House"])
            .structured["dashboards"]?.arrayValue ?? []
        #expect(beach.contains { $0["slug"] == "beach" })
        // With home, a dashboard bound to another home is not found.
        let other = try await harness.call("get_dashboard", ["slug": "beach", "home": "Home A"])
        #expect(other.isError)
        #expect(try await !harness.call("get_dashboard", ["slug": "beach"]).isError)
    }

    // MARK: Ownership (ADR 0044 §4)

    @Test("the user's dashboard is never replaced or overwritten, by slug or by id")
    func userDashboardProtected() async throws {
        let harness = try await started()
        let mine = try await Self.saveAsUser(harness, slug: "energy")

        let clash = try await harness.call("create_or_update_dashboard", ["document": Self.document(slug: "energy")])
        #expect(clash.isError)
        #expect(clash.text.contains("delete or rename"))
        let replace = try await harness.call(
            "create_or_update_dashboard", ["document": Self.document(slug: "energy"), "replace_slug": "energy"]
        )
        #expect(replace.isError)
        #expect(replace.text.contains("was not created by an assistant"))
        #expect(try await harness.call("list_dashboards").structured["dashboards"]?[0]?["replaceable"] == false)
        #expect(try await harness.call("get_dashboard", ["slug": "energy"]).structured["replaceable"] == false)

        // A document carrying the user's dashboard id under another slug creates a new dashboard.
        let copied = try await harness.call("create_or_update_dashboard", [
            "document": Self.document(slug: "copy", id: mine.id.uuidString),
        ])
        #expect(!copied.isError, "\(copied.text)")
        let kept = try await Self.stored(harness, "energy")
        #expect(kept.name == "Mine")
        #expect(kept.id == mine.id)
        let copy = try await Self.stored(harness, "copy")
        #expect(copy.id != mine.id)

        let missing = try await harness.call(
            "create_or_update_dashboard", ["document": Self.document(slug: "ghost"), "replace_slug": "ghost"]
        )
        #expect(missing.isError)
        #expect(missing.text.contains("No dashboard"))
    }

    @Test("an assistant's dashboard stops being replaceable once the app saves it")
    func editedInApp() async throws {
        let harness = try await started()
        #expect(try await !harness.call("create_or_update_dashboard", ["document": Self.document()]).isError)
        let again = try await harness.call("create_or_update_dashboard", ["document": Self.document()])
        #expect(again.isError)
        #expect(again.text.contains("pass replace_slug"))

        let slug = try #require(Slug(rawValue: "energy"))
        var stored = try #require(try await harness.runtime.loadDashboard(slug: slug))
        stored.name = "Energy (mine now)"
        await harness.clock.advance(by: 1)
        try await harness.runtime.saveDashboard(stored)

        let refused = try await harness.call(
            "create_or_update_dashboard", ["document": Self.document(), "replace_slug": "energy"]
        )
        #expect(refused.isError)
        #expect(refused.text.contains("changed in the app since"))
        #expect(try await harness.runtime.loadDashboard(slug: slug)?.name == "Energy (mine now)")
        #expect(try await harness.call("get_dashboard", ["slug": "energy"]).structured["replaceable"] == false)
    }

    // MARK: SQL, size, redaction

    @Test("SQL that writes, chains statements, reads an engine table or a missing column is refused; nothing saved")
    func sqlWritesRefused() async throws {
        let harness = try await started()
        let attempts = [
            "DELETE FROM user_humidity",
            "WITH x AS (SELECT 1) INSERT INTO user_humidity (data) SELECT '{}' FROM x",
            "SELECT 1; DROP TABLE dashboards",
            "SELECT * FROM dashboards",
            "SELECT * FROM sqlite_master",
            "SELECT no_such_column FROM builtin_flows",
            "UPDATE flows SET enabled = 1",
        ]
        for sql in attempts {
            let document = Self.document(slug: "bad", sql: [sql])
            let check = try await harness.call("validate_dashboard", ["document": document])
            #expect(!check.isError)
            #expect(check.structured["ok"] == false, "\(sql)")
            let issue = check.structured["issues"]?.arrayValue?.first { $0["severity"] == "error" }
            #expect(issue?["path"] == "dashboard.panels[0]", "\(sql)")
            let save = try await harness.call("create_or_update_dashboard", ["document": document])
            #expect(save.isError, "\(sql)")
            #expect(save.text.hasPrefix("The document has errors; nothing was saved"))
        }
        #expect(try await harness.runtime.dashboards().isEmpty)
    }

    @Test("a malformed document is findings, not isError; over 100 panels is too_many_panels")
    func malformedAndSize() async throws {
        let harness = try await started()
        let bad = try await harness.call("validate_dashboard", ["document": ["format": "sereno.flow"]])
        #expect(!bad.isError)
        #expect(bad.structured["ok"] == false)
        let many = (0 ..< 101).map { _ in "SELECT 1" }
        let big = try await harness.call("validate_dashboard", ["document": Self.document(sql: many)])
        #expect(big.structured["ok"] == false)
        let issues = big.structured["issues"]?.arrayValue ?? []
        #expect(issues.contains { $0["message"]?.stringValue?.hasPrefix("too_many_panels") == true })
        let save = try await harness.call("create_or_update_dashboard", ["document": Self.document(sql: many)])
        #expect(save.isError)
        let fine = try await harness.call(
            "validate_dashboard",
            ["document": Self.document(sql: Array(many.prefix(100)))]
        )
        #expect(fine.structured["ok"] == true, "\(fine.structured["issues"] ?? .null)")
    }

    @Test("get_dashboard redacts like File › Export…; the call record carries no argument")
    func redactionAndLogging() async throws {
        let harness = try await started()
        let secret = "Bearer abcdefABCDEF0123456789abcdefXYZ"
        try await Self.saveAsUser(harness, slug: "leaky", description: "token \(secret)")
        let records = RecordLog()
        let result = await harness.mcp.handle(
            method: "tools/call", params: ["name": "get_dashboard", "arguments": ["slug": "leaky"]],
            onToolCall: { records.append($0) }
        )
        let answer = try ToolAnswer(raw: result.get())
        #expect(!answer.isError)
        #expect(!answer.text.contains("abcdefABCDEF0123456789abcdefXYZ"))
        #expect(answer.structured["document"]?["dashboard"]?["description"]?.stringValue?.hasPrefix("token") == true)
        #expect(answer.structured["document"]?["dashboard"]?["home_id"] == nil)
        let record = try #require(records.all.first)
        #expect(record.tool == "get_dashboard")
        #expect(!"\(record)".contains("leaky"))
    }
}

/// Collects `MCPToolCallRecord`s from `onToolCall`.
final class RecordLog: Sendable {
    private let values = Mutex<[MCPToolCallRecord]>([])

    var all: [MCPToolCallRecord] {
        values.withLock { $0 }
    }

    func append(_ record: MCPToolCallRecord) {
        values.withLock { $0.append(record) }
    }
}
