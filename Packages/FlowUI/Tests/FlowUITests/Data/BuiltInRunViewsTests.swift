// BuiltInRunViewsTests — the run views in the Data tab's Built-in group (D-57 note 2026-11-15): "Flow runs"
// (`builtin_flow_runs`) and "Flows" (`builtin_flows`): titles, the overview rows from one count query each, the
// grid's typed columns (datetime, number, boolean), filters, search and sort over the view, value lists, the
// read-only switch, export and the autocomplete schema.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Built-in run views (D-57 note 2026-11-15)")
@MainActor
struct BuiltInRunViewsTests {
    private static let anchor = Date(timeIntervalSince1970: 1_800_000_000)

    /// Two Flows ("Morning", enabled, a schedule; "Doorbell", disabled, a webhook) and six runs of Morning over the
    /// last 6 hours of `anchor`, the second one failed at `lights` after a retry, plus one running Doorbell run.
    static func seedRuns(_ database: AppDatabase) async throws {
        let flows = FlowRepository(database: database)
        let morning = try await flows.save(Flow(slug: "morning", name: "Morning", actions: [
            Action(slug: "every_morning", type: .schedule, name: "Every morning", config: [:]),
            Action(slug: "lights", type: .deviceAction, name: "Lights", config: [:]),
        ], edges: [Edge(from: "every_morning", to: "lights")]), at: anchor.addingTimeInterval(-86400))
        let doorbell = try await flows.save(Flow(slug: "doorbell", name: "Doorbell", enabled: false, actions: [
            Action(slug: "ring", type: .webhook, name: "Ring", config: [:]),
        ]), at: anchor.addingTimeInterval(-86400))
        let runs = RunRepository(database: database)
        let trigger = try #require(morning.actions.first)
        let lights = try #require(morning.actions.last)
        for index in 0 ..< 6 {
            let started = anchor.addingTimeInterval(-Double(6 - index) * 3600)
            let fails = index == 1
            var run = Run(
                flowID: morning.id,
                flowVersion: morning.version,
                triggerActionID: trigger.id,
                startedAt: started
            )
            try await runs.recordRunStarted(run)
            for attempt in 1 ... (fails ? 2 : 1) {
                try await runs.recordExecutionFinished(ActionExecution(
                    runID: run.id, actionID: lights.id, actionSlug: lights.slug, actionType: lights.type,
                    status: fails && attempt == 2 ? .failed : .succeeded, input: ["secret": "never shown"],
                    error: fails && attempt == 2 ? RunError(code: "timeout", message: "Too slow.", action: "lights") :
                        nil,
                    startedAt: started, finishedAt: started.addingTimeInterval(0.5), attempt: attempt
                ))
            }
            run.status = fails ? .failed : .succeeded
            run.finishedAt = started.addingTimeInterval(Double(index + 1) / 2)
            run.error = fails ? RunError(code: "timeout", message: "Too slow.", action: "lights") : nil
            try await runs.recordRunFinished(run)
        }
        try await runs.recordRunStarted(Run(
            flowID: doorbell.id, flowVersion: 1, triggerActionID: doorbell.actions.first?.id,
            startedAt: anchor.addingTimeInterval(-60)
        ))
    }

    private func makeModel() async throws -> DataModel {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        try await DataPreview.seedDeviceLog(database, now: Self.anchor)
        try await Self.seedRuns(database)
        let defaults = try #require(UserDefaults(suiteName: "builtin-runs-\(UUID().uuidString)"))
        let model = DataModel(
            runtime: nil, tables: database.userTables, deviceLog: DeviceLogRepository(database: database),
            defaults: defaults, now: { Self.anchor }
        )
        await model.start()
        return model
    }

    private func clearFilters(_ model: DataModel) async {
        for filter in model.grid.filters {
            await model.removeFilter(filter.id)
        }
    }

    private func column(_ model: DataModel, _ name: String) throws -> Int {
        try #require(model.page?.columns.firstIndex { $0.name == name })
    }

    @Test("both views are built-ins with product titles, in the store's allowlist")
    func titles() {
        #expect(BuiltInTable.all == ["builtin_device_events", "builtin_flow_runs", "builtin_flows"])
        #expect(BuiltInTable.title(of: BuiltInTable.flowRuns) == "Flow runs")
        #expect(BuiltInTable.title(of: BuiltInTable.flows) == "Flows")
        #expect(BuiltInTable.isBuiltIn("builtin_flow_runs") && BuiltInTable.isBuiltIn("builtin_flows"))
        #expect(BuiltInTable.emptyText(of: BuiltInTable.flowRuns) == "No runs recorded yet.")
        #expect(BuiltInTable.emptyText(of: BuiltInTable.deviceEvents) == "No device events recorded yet.")
    }

    @Test("the overview rows: one count query per view, oldest and newest, no size")
    func overviewRows() async throws {
        let model = try await makeModel()
        let summaries = try #require(await model.loadRunViewSummaries())
        #expect(summaries.map(\.name) == ["builtin_flow_runs", "builtin_flows"])
        #expect(summaries.map(\.info.rowCount) == [7, 2])
        #expect(summaries.allSatisfy { $0.info.sizeBytes == nil })
        #expect(summaries[0].createdAt == Self.anchor.addingTimeInterval(-6 * 3600))
        #expect(summaries[0].lastWriteAt == Self.anchor.addingTimeInterval(-60))
        let combined = DataModel.builtInSummaries(deviceLog: model.deviceLogStats, runViews: summaries)
        #expect(combined.map(\.name) == BuiltInTable.all)
    }

    @Test("Flow runs opens newest first with typed columns; ids are hidden; nothing from the steps' payloads")
    func flowRunsGrid() async throws {
        let model = try await makeModel()
        await model.open(BuiltInTable.flowRuns)
        #expect(model.isBuiltIn)
        #expect(model.errorMessage == nil)
        let page = try #require(model.page)
        #expect(page.columns.map(\.name) == BuiltInTable.flowRunColumns.map(\.name))
        #expect(page.columns.first { $0.name == "started_at" }?.type == .datetime)
        #expect(page.columns.first { $0.name == "duration_ms" }?.type == .number)
        #expect(page.columns.first { $0.name == "flow_enabled" }?.type == .boolean)
        #expect(model.grid.hidden.isSuperset(of: ["id", "flow_id"]))
        #expect(page.totalCount == 7)
        #expect(Set(page.rows.map(\.id)).count == 7, "text ids still give each row its own identity")
        let started = try column(model, "started_at")
        let times = page.rows.compactMap { $0.values[started].stringValue }
        #expect(times == times.sorted(by: >))
        let status = try column(model, "status")
        #expect(page.rows.first?.values[status] == "running")
        let enabled = try column(model, "flow_enabled")
        #expect(page.rows.first?.values[enabled] == false)
        #expect(page.rows.last?.values[enabled] == true)
        let text = page.rows.flatMap(\.values).map(\.description).joined()
        #expect(!text.contains("never shown"))
    }

    @Test("filters, search, sort and value lists work over Flow runs")
    func flowRunsFilters() async throws {
        let model = try await makeModel()
        await model.open(BuiltInTable.flowRuns)
        await model.applyFilter(RowFilter(column: "status", op: .equals, value: "failed"))
        #expect(model.page?.matchingCount == 1)
        let failedStep = try column(model, "failed_step")
        let retries = try column(model, "retries")
        #expect(model.page?.rows.first?.values[failedStep] == "lights")
        #expect(model.page?.rows.first?.values[retries] == 1)
        await clearFilters(model)
        await model.applyFilter(RowFilter(column: "duration_ms", op: .ge, value: "2000"))
        #expect(model.page?.matchingCount == 3)
        await clearFilters(model)
        await model.applyFilter(RowFilter(column: "flow_enabled", op: .isFalse, value: ""))
        #expect(model.page?.matchingCount == 1)
        await clearFilters(model)
        await model.setSearch("doorbell")
        #expect(model.page?.matchingCount == 1)
        await model.setSearch("")
        await model.toggleSort("duration_ms", additive: false)
        let duration = try column(model, "duration_ms")
        let values = model.page?.rows.compactMap { $0.values[duration].doubleValue } ?? []
        #expect(values == values.sorted())
        #expect(model.errorMessage == nil)

        let statement = try BuiltInTable.distinctSQL(
            view: BuiltInTable.flowRuns, columns: BuiltInTable.flowRunColumns, column: "status",
            request: DistinctValuesRequest(query: RowQuery(), now: Self.anchor)
        )
        let tables = try #require(model.tables)
        let list = try await tables.query(sql: statement.sql, arguments: statement.arguments)
        #expect(Set(list.rows.compactMap { $0.first?.stringValue }) == ["failed", "running", "succeeded"])
    }

    @Test("Flows opens by name: enabled, trigger type, last run and the 24-hour counts")
    func flowsGrid() async throws {
        let model = try await makeModel()
        await model.open(BuiltInTable.flows)
        #expect(model.errorMessage == nil, "\(model.errorMessage ?? "")")
        let page = try #require(model.page)
        #expect(page.columns.map(\.name) == BuiltInTable.flowColumns.map(\.name))
        let name = try column(model, "name")
        #expect(page.rows.map { $0.values[name] } == ["Doorbell", "Morning"])
        let trigger = try column(model, "trigger_type")
        #expect(page.rows.map { $0.values[trigger] } == ["webhook", "schedule"])
        let enabled = try column(model, "enabled")
        #expect(page.rows.map { $0.values[enabled] } == [false, true])
        let status = try column(model, "last_run_status")
        #expect(page.rows.map { $0.values[status] } == ["running", "succeeded"])
        #expect(page.columns.first { $0.name == "last_run_at" }?.type == .datetime)
        #expect(page.columns.first { $0.name == "runs_24h" }?.type == .number)
    }

    @Test("writes stay refused and export covers the visible columns")
    func readOnlyAndExport() async throws {
        let model = try await makeModel()
        await model.open(BuiltInTable.flowRuns)
        #expect(model.isBuiltIn)
        let (data, filename) = try await model.export(table: BuiltInTable.flowRuns, format: .csv, filtered: false)
        let csv = try #require(String(bytes: data, encoding: .utf8))
        let header = try #require(csv.split(separator: "\n").first)
        #expect(header.hasPrefix("started_at,flow_name,status,duration_ms"))
        #expect(!header.contains("flow_id") && !header.split(separator: ",").contains("id"))
        #expect(csv.split(separator: "\n").count == 8)
        #expect(filename.contains("Flow runs") || filename.contains("flow"))
    }

    @Test("query mode and the autocomplete know both views and their columns")
    func autocomplete() async throws {
        let model = try await makeModel()
        await model.open(BuiltInTable.flows)
        model.setQueryMode(true)
        #expect(model.queryText == "SELECT * FROM builtin_flows LIMIT 100")
        await model.runQuery()
        #expect(model.queryError == nil)
        #expect(model.queryResult?.rows.count == 2)
        let schema = model.autocomplete.schema
        let runs = try #require(schema.first { $0.name == "builtin_flow_runs" })
        #expect(runs.physicalName == "builtin_flow_runs")
        #expect(runs.columns.map(\.name) == BuiltInTable.viewColumns(of: BuiltInTable.flowRuns).map(\.name))
        #expect(runs.columns.contains { $0.name == "duration_ms" && $0.type == .number })
        let flows = try #require(schema.first { $0.name == "builtin_flows" })
        #expect(flows.columns.contains { $0.name == "failures_24h" })
        let context = SQLAutocomplete.context(text: "SELECT * FROM builtin_f", caret: 23, schema: schema)
        let labels = SQLAutocomplete.completions(for: context, schema: schema).map(\.label)
        #expect(labels.contains("builtin_flow_runs") && labels.contains("builtin_flows"))
        let text = "SELECT fail FROM builtin_flow_runs"
        let columnContext = SQLAutocomplete.context(text: text, caret: 11, schema: schema)
        #expect(SQLAutocomplete.completions(for: columnContext, schema: schema).map(\.label).contains("failed_step"))
    }

    @Test("query mode refuses the tables behind the views")
    func queryModeRefusesRuns() async throws {
        let model = try await makeModel()
        model.setQueryMode(true)
        model.queryText = "SELECT input FROM action_executions"
        await model.runQuery()
        #expect(model.queryError?.kind == .forbiddenTable("action_executions"))
    }
}
