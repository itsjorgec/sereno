// BuiltInTableTests — the Data tab's read-only "Built-in" group (D-57): the single `isBuiltIn` switch, the overview
// row from stats, the grid's column mapping, the SQL it builds, hidden/refused writes, export and autocomplete.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Built-in device events (D-57)")
@MainActor
struct BuiltInTableTests {
    private static let anchor = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeModel(seedLog: Bool = true) async throws -> (DataModel, AppDatabase) {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        if seedLog {
            try await DataPreview.seedDeviceLog(database, now: Self.anchor)
        }
        let defaults = try #require(UserDefaults(suiteName: "builtin-\(UUID().uuidString)"))
        let model = DataModel(
            runtime: nil, tables: database.userTables, deviceLog: DeviceLogRepository(database: database),
            defaults: defaults, now: { Self.anchor }
        )
        await model.start()
        return (model, database)
    }

    @Test("the overview row comes from the stats: rows, size, oldest and newest")
    func overviewRowFromStubbedStats() async throws {
        let (model, _) = try await makeModel(seedLog: false)
        #expect(model.builtInSummaries.isEmpty || model.deviceLogStats?.rows == 0)
        let oldest = Date(timeIntervalSince1970: 1_700_000_000)
        let newest = Date(timeIntervalSince1970: 1_700_086_400)
        model.deviceLogStats = DeviceLogStats(rows: 1204, bytes: 2_100_000, oldest: oldest, newest: newest)
        let row = try #require(model.builtInSummaries.first)
        #expect(model.builtInSummaries.count { $0.name == BuiltInTable.deviceEvents } == 1)
        #expect(row.name == "builtin_device_events")
        #expect(model.title(of: row.name) == "Device events")
        #expect(row.info.rowCount == 1204)
        #expect(row.info.sizeBytes == 2_100_000)
        #expect(row.createdAt == oldest && row.lastWriteAt == newest)
        #expect(model.visibleBuiltInSummaries.count { $0.name == BuiltInTable.deviceEvents } == 1)
        model.overviewSearch = "device"
        #expect(model.visibleBuiltInSummaries.map(\.name) == [BuiltInTable.deviceEvents])
        model.overviewSearch = "readings"
        #expect(model.visibleBuiltInSummaries.isEmpty)
    }

    @Test("the overview is one list: Device events sorts between user tables, in both directions (D-75)")
    func combinedSortInterleaves() async throws {
        let (model, _) = try await makeModel()
        let summaries = ["alpha", "readings", "zulu"].map {
            UserTableSummary(
                info: UserTableInfo(name: $0, rowCount: 1, declaredColumns: [], sizeBytes: 1),
                createdAt: nil, lastWriteAt: nil
            )
        }
        func names(_ ascending: Bool) -> [String] {
            DataOverviewListing.rows(
                builtIn: model.visibleBuiltInSummaries.filter { $0.name == BuiltInTable.deviceEvents },
                user: summaries,
                sort: RowSort(column: OverviewColumn.name.rawValue, ascending: ascending),
                writers: [:], retention: [:]
            ).map(\.summary.name)
        }
        #expect(names(true) == ["alpha", BuiltInTable.deviceEvents, "readings", "zulu"])
        #expect(names(false) == ["zulu", "readings", BuiltInTable.deviceEvents, "alpha"])
    }

    @Test("isBuiltIn is the one switch: true only while a built-in is open")
    func singleSwitch() async throws {
        let (model, _) = try await makeModel()
        #expect(!model.isBuiltIn)
        await model.open("readings")
        #expect(!model.isBuiltIn)
        await model.open(BuiltInTable.deviceEvents)
        #expect(model.isBuiltIn)
        #expect(model.openSummary?.name == "builtin_device_events")
        await model.open(nil)
        #expect(!model.isBuiltIn)
    }

    @Test("the grid shows observed at, device, room, capability, value, previous, kind; id is hidden")
    func columnMapping() async throws {
        let (model, _) = try await makeModel()
        await model.open(BuiltInTable.deviceEvents)
        #expect(model.content.columns.map(\.name) == [
            "observed_at", "device", "room", "capability", "value", "previous", "kind",
        ])
        #expect(model.page?.totalCount == 40)
        #expect(model.page?.rows.count == 25)
        let first = try #require(model.page?.rows.first)
        let device = try #require(model.page?.columns.firstIndex { $0.name == "device" })
        #expect(first.values[device] == .string("Living room lamp"))
        let ids = model.page?.rows.map(\.id) ?? []
        #expect(ids.allSatisfy { $0 > 0 })
        #expect(model.content.columns.first?.type == .datetime)
    }

    @Test("a device missing from the cache falls back to its id")
    func deviceFallsBackToID() async throws {
        let (model, _) = try await makeModel()
        await model.open(BuiltInTable.deviceEvents)
        await model.applyFilter(RowFilter(column: "device", op: .startsWith, value: "0F3A9C52"))
        #expect(model.page?.matchingCount == 3)
        let device = try #require(model.page?.columns.firstIndex { $0.name == "device" })
        #expect(model.page?.rows.first?.values[device] == .string("0F3A9C52-7E1B-4D88-A0C4-2B6E91D5F7A3"))
    }

    @Test("filters, search and sort work over the view")
    func filtersSearchSort() async throws {
        let (model, _) = try await makeModel()
        await model.open(BuiltInTable.deviceEvents)
        await model.applyFilter(RowFilter(column: "capability", op: .equals, value: "on"))
        #expect(model.page?.matchingCount == 20)
        await model.applyFilter(RowFilter(column: "observed_at", op: .last24Hours))
        #expect(model.page?.matchingCount == 20, "the whole seed spans 20 hours")
        let cutoff = StoreTimestamp.string(from: Self.anchor.addingTimeInterval(-10 * 3600))
        await model.applyFilter(RowFilter(column: "observed_at", op: .before, value: cutoff))
        #expect((1 ..< 20).contains(model.page?.matchingCount ?? 0))
        await model.setSearch("garage")
        #expect(model.page?.matchingCount == 0, "garage is a meter room, filtered out by capability")
        await model.setSearch("living")
        #expect((model.page?.matchingCount ?? 0) > 0)
        await model.toggleSort("observed_at", additive: false)
        let observed = try #require(model.page?.columns.firstIndex { $0.name == "observed_at" })
        let times = model.page?.rows.compactMap { $0.values[observed].stringValue } ?? []
        #expect(times == times.sorted())
    }

    @Test("a quote in a filter value cannot break out of its literal")
    func quotesAreEscaped() async throws {
        let (model, _) = try await makeModel()
        await model.open(BuiltInTable.deviceEvents)
        await model.applyFilter(RowFilter(column: "room", op: .equals, value: "x' OR 1=1 --"))
        #expect(model.page?.matchingCount == 0)
        #expect(model.errorMessage == nil)
        let hostile = "x' OR 1=1 --"
        let statement = try BuiltInTable.countSQL(
            view: BuiltInTable.deviceEvents, columns: BuiltInTable.deviceEventColumns,
            query: RowQuery(filters: [RowFilter(column: "room", op: .equals, value: hostile)], search: hostile),
            now: Self.anchor
        )
        #expect(!statement.sql.contains("OR 1=1") && !statement.sql.contains("'x"))
        #expect(statement.sql.filter { $0 == "?" }.count == statement.arguments.count)
        #expect(statement.arguments.first == .text(hostile))
        #expect(statement.arguments.contains(.text(hostile.lowercased())))
    }

    @Test("an unknown column or a wrong operator is a clean error, not SQL")
    func badFilters() throws {
        let columns = BuiltInTable.deviceEventColumns
        #expect(throws: RowQueryError.unknownColumn("nope")) {
            _ = try BuiltInTable.whereSQL(
                RowQuery(filters: [RowFilter(column: "nope", op: .equals, value: "x")]), columns: columns,
                now: Self.anchor
            )
        }
        #expect(throws: RowQueryError.self) {
            _ = try BuiltInTable.orderSQL([RowSort(column: "nope")], columns: columns)
        }
    }

    @Test("writes are refused while a built-in is open: rows, promote, rename and drop")
    func writesRefused() async throws {
        let (model, database) = try await makeModel()
        await model.open(BuiltInTable.deviceEvents)
        let id = try #require(model.page?.rows.first?.id)
        model.select(id)
        await model.deleteSelectedRows()
        #expect(try await DeviceLogRepository(database: database).stats().rows == 40)
        try await model.promote("x", type: .text)
        try await model.renameTable(BuiltInTable.deviceEvents, to: "other")
        try await model.dropTable(BuiltInTable.deviceEvents)
        #expect(model.openTable == BuiltInTable.deviceEvents)
        #expect(try await database.userTables.query(sql: "SELECT COUNT(*) FROM builtin_device_events").rows == [[40]])
    }

    @Test("CSV and JSON export cover the visible columns, filtered or all")
    func export() async throws {
        let (model, _) = try await makeModel()
        await model.open(BuiltInTable.deviceEvents)
        let (csv, name) = try await model.export(table: BuiltInTable.deviceEvents, format: .csv, filtered: false)
        let lines = (String(bytes: csv, encoding: .utf8) ?? "").split(whereSeparator: \.isNewline)
        #expect(lines.first == "observed_at,device,room,capability,value,previous,kind")
        #expect(lines.count == 41)
        #expect(name == "builtin_device_events-2027-01-15.csv")
        await model.applyFilter(RowFilter(column: "capability", op: .equals, value: "temperature"))
        let (json, filteredName) = try await model.export(
            table: BuiltInTable.deviceEvents, format: .json, filtered: true
        )
        let decoded = try JSONDecoder().decode(JSONValue.self, from: json)
        #expect(decoded.arrayValue?.count == 20)
        #expect(decoded.arrayValue?.first?["id"] == nil)
        #expect(filteredName.contains("-filtered"))
    }

    @Test("query mode defaults to the view's own name and the autocomplete offers it with its columns")
    func queryModeAndAutocomplete() async throws {
        let (model, _) = try await makeModel()
        await model.open(BuiltInTable.deviceEvents)
        model.setQueryMode(true)
        #expect(model.queryText == "SELECT * FROM builtin_device_events LIMIT 100")
        await model.runQuery()
        #expect(model.queryError == nil)
        #expect(model.queryResult?.rows.count == 40)

        let schema = model.autocomplete.schema
        let table = try #require(schema.first { $0.name == "builtin_device_events" })
        #expect(table.physicalName == "builtin_device_events")
        #expect(table.columns.map(\.name).contains("device_name"))
        #expect(schema.contains { $0.name == "readings" && $0.physicalName == "user_readings" })

        let context = SQLAutocomplete.context(text: "SELECT * FROM ", caret: 14, schema: schema)
        let labels = SQLAutocomplete.completions(for: context, schema: schema).map(\.label)
        #expect(labels.contains("builtin_device_events") && labels.contains("user_readings"))

        let text = "SELECT cap FROM builtin_device_events"
        let columnContext = SQLAutocomplete.context(text: text, caret: 10, schema: schema)
        #expect(SQLAutocomplete.header(for: columnContext) == "Columns · builtin_device_events")
        #expect(SQLAutocomplete.completions(for: columnContext, schema: schema).map(\.label).contains("capability"))
    }

    @Test("stats reload picks up rows appended after the tab opened")
    func statsRefresh() async throws {
        let (model, database) = try await makeModel()
        #expect(model.builtInSummaries.first?.info.rowCount == 40)
        try await DeviceLogRepository(database: database).append([DeviceLogEntry(
            deviceID: "lamp-1", capability: "on", value: true, previous: false, kind: .state, observedAt: Self.anchor
        )])
        await model.reloadDeviceLogStats()
        #expect(model.builtInSummaries.first?.info.rowCount == 41)
    }

    @Test("the user tables are unaffected: their overview rows and writes still work")
    func userTablesStillWork() async throws {
        let (model, _) = try await makeModel()
        #expect(model.visibleSummaries.map(\.name) == ["door_events", "readings"])
        await model.open("readings")
        #expect(!model.isBuiltIn)
        try model.select(#require(model.page?.rows.first?.id))
        await model.deleteSelectedRows()
        #expect(model.page?.totalCount == 47)
    }
}
