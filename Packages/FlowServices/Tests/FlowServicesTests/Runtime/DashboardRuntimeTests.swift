// DashboardRuntimeTests — the dashboards seam of AppRuntime (ADR 0031 §1, §3, §6) and user-table retention in
// pruneAll() (ADR 0032 §3), over the real repositories on the runtime's in-memory database.

import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("AppRuntime dashboards")
struct DashboardRuntimeTests {
    private static let panelFrame = GridFrame(x: 0, y: 0, width: 6, height: 4)

    private func started() async throws -> RuntimeHarness {
        let harness = try RuntimeHarness()
        try await harness.start()
        return harness
    }

    private func panel(_ sql: String) -> Panel {
        Panel(title: "Panel", frame: Self.panelFrame, visualization: .table, sql: sql)
    }

    @Test("ensureHomeDashboard creates Home once and returns the same dashboard afterwards")
    func ensureHomeIdempotent() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        #expect(try await runtime.dashboards().isEmpty)

        let first = try await runtime.ensureHomeDashboard()
        #expect(first.slug == Dashboard.homeSlug)
        #expect(first.name == Dashboard.homeName)
        #expect(first.panels.isEmpty)
        let second = try await runtime.ensureHomeDashboard()
        #expect(second == first)
        let list = try await runtime.dashboards()
        #expect(list.map(\.slug) == [Dashboard.homeSlug])
        #expect(list.first?.panelCount == 0)
        await runtime.stop()
    }

    @Test("concurrent first calls to ensureHomeDashboard end with one row")
    func ensureHomeConcurrent() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        async let first = runtime.ensureHomeDashboard()
        async let second = runtime.ensureHomeDashboard()
        let (one, two) = try await (first, second)
        #expect(one.id == two.id)
        #expect(try await runtime.dashboards().count == 1)
        await runtime.stop()
    }

    @Test("save and load round-trip through the repository; the stored definition is sorted, slashes unescaped")
    func saveLoadRoundTrip() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        let slug = try #require(Slug(rawValue: "climate"))
        var dashboard = Dashboard(slug: slug, name: "Climate", description: "Humidity / temperature")
        dashboard.panels = Dashboard.humidityPanels()
        dashboard.timeRange = ["from": "now-7d"]
        try await runtime.saveDashboard(dashboard)

        let loaded = try await runtime.loadDashboard(slug: slug)
        #expect(loaded == dashboard)
        let summary = try #require(try await runtime.dashboards().first)
        #expect(summary.slug == slug)
        #expect(summary.name == "Climate")
        #expect(summary.description == "Humidity / temperature")
        #expect(summary.panelCount == dashboard.panels.count)
        #expect(summary.updatedAt == RuntimeHarness.t0)

        let database = try #require(await runtime.userTables?.database)
        let record = try #require(try await DashboardRepository(database: database).load(slug: "climate"))
        #expect(record.id == dashboard.id.uuidString)
        #expect(record.definition.hasPrefix(#"{"grid":"#))
        #expect(record.definition.contains("now-7d"))
        #expect(!record.definition.contains(#"\/"#))

        dashboard.name = "Climate (renamed)"
        dashboard.panels.removeLast()
        await harness.clock.advance(by: 60)
        try await runtime.saveDashboard(dashboard)
        #expect(try await runtime.loadDashboard(slug: slug) == dashboard)
        #expect(try await runtime.dashboards().first?.updatedAt == RuntimeHarness.t0.addingTimeInterval(60))

        #expect(try await runtime.deleteDashboard(slug: slug))
        #expect(try await runtime.loadDashboard(slug: slug) == nil)
        #expect(try await !runtime.deleteDashboard(slug: slug))
        await runtime.stop()
    }

    @Test("a definition that does not decode throws a typed error naming the slug; the list still shows the row")
    func corruptDefinition() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        let database = try #require(await runtime.userTables?.database)
        try await DashboardRepository(database: database).save(DashboardRecord(
            id: UUID().uuidString, slug: "broken", name: "Broken", definition: #"{"panels": 5}"#
        ))
        let slug = try #require(Slug(rawValue: "broken"))
        do {
            _ = try await runtime.loadDashboard(slug: slug)
            Issue.record("expected a corrupt-definition error")
        } catch let DashboardRuntimeError.corruptDefinition(name, detail) {
            #expect(name == "broken")
            #expect(detail.contains("panels"))
        }
        #expect(try await runtime.dashboards().map(\.panelCount) == [0])

        try await DashboardRepository(database: database).save(DashboardRecord(
            id: "not-a-uuid", slug: "badid", name: "Bad id", definition: "{}"
        ))
        await #expect(throws: DashboardRuntimeError.corruptDefinition(slug: "badid", detail: "its id is not a UUID.")) {
            try await runtime.loadDashboard(slug: #require(Slug(rawValue: "badid")))
        }
        await runtime.stop()
    }

    @Test("every dashboard call refuses while stopped")
    func notRunning() async throws {
        let runtime = try RuntimeHarness().runtime
        await #expect(throws: AppRuntimeError.notRunning) { try await runtime.dashboards() }
        await #expect(throws: AppRuntimeError.notRunning) { try await runtime.ensureHomeDashboard() }
        await #expect(throws: AppRuntimeError.notRunning) { try await runtime.saveDashboard(.makeHome()) }
        await #expect(throws: AppRuntimeError.notRunning) { try await runtime.deleteDashboard(slug: "home") }
        await #expect(throws: AppRuntimeError.notRunning) { try await runtime.runPanelQuery(panel("SELECT 1")) }
    }

    @Test("runPanelQuery returns rows and tablesRead for a user table")
    func panelQueryRows() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        let tables = try #require(await runtime.userTables)
        try await tables.createTable("humidity", columns: [DeclaredColumn(name: "room", type: .text)])
        try await tables.insert(["room": "Bath", "value": 61], into: "humidity")
        let result = try await runtime.runPanelQuery(panel("SELECT room FROM user_humidity"))
        #expect(result.rows == [["Bath"]])
        #expect(result.tablesRead == ["user_humidity"])
        await runtime.stop()
    }

    @Test("runPanelQuery refuses writes and the dashboards table")
    func panelQueryRefuses() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.ensureHomeDashboard()
        do {
            _ = try await runtime.runPanelQuery(panel("UPDATE dashboards SET name = 'x'"))
            Issue.record("expected UPDATE to be refused")
        } catch let error as QueryError {
            #expect(error.kind == .notReadOnly)
        }
        do {
            _ = try await runtime.runPanelQuery(panel("SELECT definition FROM dashboards"))
            Issue.record("expected the dashboards table to be refused")
        } catch let error as QueryError {
            #expect(error.kind == .forbiddenTable("dashboards"))
        }
        #expect(try await runtime.loadDashboard(slug: Dashboard.homeSlug)?.name == Dashboard.homeName)
        await runtime.stop()
    }

    @Test("runPanelQuery times out a slow recursive CTE under a short deadline")
    func panelQueryDeadline() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        let slow = panel("""
        WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 1000000000)
        SELECT COUNT(*) FROM n
        """)
        do {
            _ = try await runtime.runPanelQuery(slow, deadline: .milliseconds(50))
            Issue.record("expected the deadline to interrupt the query")
        } catch let error as QueryError {
            #expect(error.kind == .timedOut(.milliseconds(50)))
        }
        #expect(try await runtime.runPanelQuery(panel("SELECT 1")).rows == [[1]])
        #expect(Dashboard.panelDeadline == .seconds(2))
        await runtime.stop()
    }

    @Test("pruneAll deletes user-table rows past their retention and reports them per table")
    func pruneAllUserTables() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        let tables = try #require(await runtime.userTables)
        try await tables.createTable("humidity", columns: [])
        try await tables.createTable("forever", columns: [])
        for value in 1 ... 3 {
            try await tables.insert(["value": .number(Double(value))], into: "humidity")
            try await tables.insert(["value": .number(Double(value))], into: "forever")
        }
        try await tables.setRetentionDays(table: "humidity", days: 1)

        #expect(try await runtime.pruneAll().userTables == ["humidity": 0], "rows written just now are kept")
        // Rows are stamped with the wall clock; move the runtime clock two days past it.
        await harness.clock.advance(to: Date().addingTimeInterval(2 * 86400))
        let result = try await runtime.pruneAll()
        #expect(result.userTables == ["humidity": 3])
        #expect(result.userTableRowsDeleted == 3)
        #expect(try await tables.query(sql: "SELECT COUNT(*) FROM user_humidity").rows == [[0]])
        #expect(try await tables.query(sql: "SELECT COUNT(*) FROM user_forever").rows == [[3]])
        await runtime.stop()
    }

    @Test("the launch retention pass prunes user-table rows past their retention")
    func launchRetentionUserTables() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sereno-usertables-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "sereno.sqlite")
        do {
            let tables = try AppDatabase.open(at: url).userTables
            try await tables.createTable("humidity", columns: [])
            try await tables.createTable("forever", columns: [])
            try await tables.insert(["value": 61], into: "humidity")
            try await tables.insert(["value": 61], into: "forever")
            try await tables.setRetentionDays(table: "humidity", days: 1)
        }
        // Rows are stamped with the wall clock; the runtime starts two days past it.
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(databaseURL: url, webhook: WebhookServerConfiguration(port: 0)),
            backends: [],
            clock: ManualClock(now: Date().addingTimeInterval(2 * 86400)),
            notificationChannels: [],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
        await runtime.start()
        let tables = try #require(await runtime.userTables)
        #expect(try await tables.query(sql: "SELECT COUNT(*) FROM user_humidity").rows == [[0]])
        #expect(try await tables.query(sql: "SELECT COUNT(*) FROM user_forever").rows == [[1]])
        await runtime.stop()
    }

    @Test("RetentionResult keeps its two-argument init with no user tables")
    func retentionResultDefault() {
        let result = RetentionResult(
            runs: PruneResult(runsDeleted: 0, executionsDeleted: 0, remainingPayloadBytes: 0),
            deviceLog: DeviceLogPruneResult(rowsDeleted: 0, remainingBytes: 0)
        )
        #expect(result.userTables.isEmpty)
        #expect(result.userTableRowsDeleted == 0)
    }

    @Test(
        "dashboardRefreshSignals passes a device-log flush through, subscribed before start",
        .timeLimit(.minutes(1))
    )
    func refreshSignalsPassFlush() async throws {
        let harness = try RuntimeHarness()
        var signals = harness.runtime.dashboardRefreshSignals().makeAsyncIterator()
        try await harness.start()
        let deviceLog = try #require(await harness.runtime.deviceLog)
        try await deviceLog.append([
            DeviceLogEntry(deviceID: "d", capability: "c", value: 1, observedAt: RuntimeHarness.t0),
        ])
        await harness.clock.advance(by: 31 * 86400)
        let pruned = try await harness.runtime.pruneAll().deviceLog.rowsDeleted
        #expect(pruned >= 1)
        var seen: DeviceLogFlush?
        while seen?.rows != pruned, let signal = await signals.next() {
            guard case let .deviceLog(flush) = signal else {
                Issue.record("only device-log signals are emitted in wave 1")
                return
            }
            seen = flush
        }
        #expect(seen?.rows == pruned)
        await harness.runtime.stop()
    }
}
