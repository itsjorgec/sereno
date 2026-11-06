// DataHeaderMenuTests — the header menus on an open Data table (D-106): the value lists a user table and Device events
// answer, Apply replacing a column's filters, the menu's sort, the chips' words, the editor's list operators and the
// in-memory lister of section tables.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Header menus on the Data table (D-106)")
@MainActor
struct DataHeaderMenuTests {
    private static let anchor = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15T08:00:00Z

    /// The seeded Device events' timestamps with their room and capability, read straight from the view.
    private struct Event {
        let day: String
        let room: String?
        let capability: String
    }

    private func events(_ model: DataModel) async throws -> [Event] {
        let tables = try #require(model.tables)
        let result = try await tables.query(sql: "SELECT observed_at, room, capability FROM builtin_device_events")
        return result.rows.map { row in
            let date = row[0].stringValue.flatMap(StoreTimestamp.date(from:)) ?? .distantPast
            // The local day in this process's zone, which SQLite's 'localtime' also follows.
            return Event(
                day: RowListSQL.dayKey(of: date, timeZone: .current), room: row[1].stringValue,
                capability: row[2].stringValue ?? ""
            )
        }
    }

    private func makeModel(open table: String) async throws -> DataModel {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        try await DataPreview.seedDeviceLog(database, now: Self.anchor)
        let model = try DataModel(
            runtime: nil, tables: database.userTables, deviceLog: DeviceLogRepository(database: database),
            defaults: UITest.defaults(), now: { Self.anchor }
        )
        await model.start()
        await model.open(table)
        return model
    }

    // MARK: Value lists

    @Test("a user table lists a column's values with counts, under the other filters and the quick search")
    func userTableList() async throws {
        let model = try await makeModel(open: "readings")
        let all = await model.valueList(TableValueQuery(column: "room"))
        #expect(all.items == ["attic", "garage", "kitchen", "porch"].map { TableValueItem(value: $0, count: 12) })
        #expect(all.rowCount == 48 && !all.isCapped && all.failure == nil)
        let moving = await model.valueList(TableValueQuery(
            column: "room", otherFilters: [RowFilter(column: "motion", op: .isTrue)]
        ))
        #expect(moving.rowCount == 16)
        let flags = await model.valueList(TableValueQuery(column: "motion"))
        #expect(flags.items.map(\.value) == ["false", "true"])
        await model.setSearch("sensor-1")
        let searched = await model.valueList(TableValueQuery(column: "room"))
        #expect(searched.rowCount == 8, "the quick search narrows the list too")
    }

    @Test("Device events lists through the read-only query path: rooms with (Empty), days newest first")
    func builtInList() async throws {
        let model = try await makeModel(open: BuiltInTable.deviceEvents)
        let rooms = await model.valueList(TableValueQuery(column: "room"))
        #expect(rooms.items == [
            TableValueItem(value: "Garage", count: 17), TableValueItem(value: "Living room", count: 20),
            TableValueItem(value: nil, count: 3),
        ])
        let days = await model.valueList(TableValueQuery(column: "observed_at"))
        let local = try await events(model).map(\.day)
        #expect(days.items == Set(local).sorted(by: >).map { day in
            TableValueItem(value: day, count: local.count { $0 == day })
        }, "local days, newest first")
        let lamps = await model.valueList(TableValueQuery(
            column: "room", search: "liv", otherFilters: [RowFilter(column: "capability", op: .equals, value: "on")]
        ))
        #expect(lamps.items == [TableValueItem(value: "Living room", count: 20)])
        let refused = await model.valueList(TableValueQuery(column: "nope"))
        #expect(refused.failure != nil && refused.items.isEmpty)
    }

    @Test("Device events filters by list and by day in SQL")
    func builtInFilters() async throws {
        let model = try await makeModel(open: BuiltInTable.deviceEvents)
        await model.replaceFilters(on: "room", with: [RowFilter(column: "room", op: .isNoneOf, values: ["Garage"])])
        #expect(model.page?.matchingCount == 23, "Living room and the three without a room")
        await model.replaceFilters(on: "observed_at", with: [RowFilter(column: "observed_at", op: .today)])
        // Today is the local day of the model's clock; the Garage rows are already out.
        let today = RowListSQL.dayKey(of: Self.anchor, timeZone: .current)
        let expected = try await events(model).count { $0.day == today && $0.room != "Garage" }
        #expect(model.page?.matchingCount == expected)
        #expect(expected > 0)
    }

    // MARK: Apply and sort

    @Test("Apply replaces the column's filters where the first one stood and reads the page again")
    func replace() async throws {
        let model = try await makeModel(open: "readings")
        let first = RowFilter(column: "temperature_c", op: .gt, value: "0")
        let room = RowFilter(column: "room", op: .equals, value: "attic")
        let last = RowFilter(column: "motion", op: .isTrue)
        await model.applyFilter(first)
        await model.applyFilter(room)
        await model.applyFilter(last)
        let list = RowFilter(column: "room", op: .isAnyOf, values: ["garage", "porch"])
        await model.replaceFilters(on: "room", with: [list])
        #expect(model.grid.filters == [first, list, last])
        #expect(model.page?.matchingCount == 8)
        await model.replaceFilters(on: "room", with: [])
        #expect(model.grid.filters == [first, last])
        #expect(model.page?.matchingCount == 16)
    }

    @Test("a sort row sorts by that column alone")
    func menuSort() async throws {
        let model = try await makeModel(open: "readings")
        await model.toggleSort("room", additive: false)
        await model.toggleSort("motion", additive: true)
        await model.sort(by: "temperature_c", ascending: false)
        #expect(model.grid.sort == [RowSort(column: "temperature_c", ascending: false)])
        #expect(model.grid.headerSort(for: "temperature_c") == .descending)
        #expect(model.grid.headerSort(for: "room") == TableHeaderSort.none)
    }

    // MARK: Chips and the editor

    @Test("chip words: the first two entries and how many more, a day short, a range without a value")
    func chipWords() {
        let label = TableFilterChipLabel(column: "room", isIdentifier: true, type: .text)
        let rooms = RowFilter(column: "room", op: .isAnyOf, values: ["Kitchen", "Den", "Hall", nil])
        #expect(label.valueText(for: rooms) == "Kitchen, Den +2")
        #expect(label.spokenValue(for: rooms) == "Kitchen, Den, Hall, (Empty)")
        let kind = TableFilterChipLabel(column: "type", isIdentifier: true, type: .text)
        #expect(kind.valueText(for: RowFilter(column: "type", op: .isNoneOf, values: ["command"])) == "command")
        let time = TableFilterChipLabel(column: "time", isIdentifier: true, type: .datetime)
        let today = RowFilter(column: "time", op: .today)
        #expect(!time.showsValue(for: today) && today.op.label == "today")
        let days = time.valueText(for: RowFilter(column: "time", op: .isAnyOf, values: ["2026-11-06"]))
        #expect(days.contains("6"), "\(days)")
        let range = RowFilter(column: "time", op: .onDays, value: "2026-11-01", secondValue: "2026-11-06")
        let words = time.valueText(for: range)
        #expect(words.contains("1") && words.contains("6") && words.contains("–"), "\(words)")
        let one = time.valueText(for: RowFilter(
            column: "time",
            op: .onDays,
            value: "2026-11-06",
            secondValue: "2026-11-06"
        ))
        #expect(!one.contains("–"), "one day reads as the day")
        #expect(time.valueText(for: RowFilter(column: "time", op: .onDays, value: "2026-11-01")).hasSuffix("or later"))
        #expect(time.valueText(for: RowFilter(column: "time", op: .onDays, secondValue: "2026-11-06"))
            .hasSuffix("or earlier"))
        let between = RowFilter(column: "time", op: .between, value: "2026-11-01", secondValue: "2026-11-06")
        let short = { (key: String) in TableValueLabel.short(key, type: .datetime) }
        #expect(
            time.valueText(for: between) == "\(short("2026-11-01")) and \(short("2026-11-06"))",
            "bare dates as days"
        )
        let stamps = RowFilter(
            column: "time", op: .between, value: "2026-11-01T00:00:00Z", secondValue: "2026-11-06T00:00:00Z"
        )
        #expect(time.valueText(for: stamps) == "2026-11-01T00:00:00Z – 2026-11-06T00:00:00Z", "timestamps as written")
    }

    @Test("the Filter editor offers the list operators only with a value source")
    func editorOperators() {
        #expect(TableFilterEditor.operators(for: .text, hasValueLists: true).contains(.isAnyOf))
        #expect(!TableFilterEditor.operators(for: .text, hasValueLists: false).contains(.isAnyOf))
        #expect(TableFilterEditor.operators(for: .datetime, hasValueLists: false).contains(.today))
    }

    @Test("the table view's menu center opens only a column whose button is on screen")
    func requestOpen() {
        let center = TableHeaderMenuCenter()
        #expect(!center.requestOpen("device_id"), "a hidden column: the chip opens the Filter editor")
        center.register("room")
        #expect(center.requestOpen("room") && center.pendingOpen == "room")
        center.clearRequest()
        center.unregister("room")
        #expect(!center.requestOpen("room"))
    }
}

@Suite("Value lists of section tables, in memory (D-106)")
struct TableValueListerTests {
    private struct Device {
        let name: String
        let room: String?
        let capabilities: [String]
        let level: Double?
    }

    private static let devices = [
        Device(name: "Lamp", room: "Den", capabilities: ["Power", "Brightness"], level: 40),
        Device(name: "Strip", room: "den", capabilities: ["Power"], level: 40),
        Device(name: "Plug", room: "Kitchen", capabilities: ["Power", "Power draw"], level: 7.5),
        Device(name: "Sensor", room: nil, capabilities: [], level: nil),
        Device(name: "Fan", room: "", capabilities: ["Power"], level: 100),
    ]

    private static let columns = [
        TableFilterColumn(id: "room", title: "Room", type: .text),
        TableFilterColumn(id: "capability", title: "Capability", type: .text),
        TableFilterColumn(id: "level", title: "Level", type: .number),
        TableFilterColumn(id: "data", title: "Data", type: .json),
    ]

    private static func value(_ device: Device, _ column: String) -> TableFilterValue {
        switch column {
        case "room": .text(device.room)
        case "capability": .list(texts: device.capabilities.map { "\($0) on" }, keys: device.capabilities)
        case "level": device.level.map { .number($0) } ?? .none
        default: .none
        }
    }

    private func list(_ column: Int, _ query: TableValueQuery) -> TableValueList {
        TableValueLister.values(
            rows: Self.devices, column: Self.columns[column], query: query, now: Date(),
            table: TableRowValues(columns: Self.columns, value: Self.value)
        )
    }

    @Test("text: case-insensitive then exact order, (Empty) merges NULL and empty text, last")
    func text() {
        let rooms = list(0, TableValueQuery(column: "room"))
        #expect(rooms.items == [
            TableValueItem(value: "Den", count: 1), TableValueItem(value: "den", count: 1),
            TableValueItem(value: "Kitchen", count: 1), TableValueItem(value: nil, count: 2),
        ])
        #expect(rooms.rowCount == 5 && rooms.distinctCount == 4)
    }

    @Test("a list cell counts once per item key and carries no row total")
    func listCells() {
        let caps = list(1, TableValueQuery(column: "capability"))
        #expect(caps.items == [
            TableValueItem(value: "Brightness", count: 1), TableValueItem(value: "Power", count: 4),
            TableValueItem(value: "Power draw", count: 1), TableValueItem(value: nil, count: 1),
        ])
        #expect(caps.rowCount == nil)
        let filter = RowFilter(column: "capability", op: .isAnyOf, values: ["Brightness", "Power draw"])
        let matched = TableFilterMatcher.filter(Self.devices, by: [filter], columns: Self.columns, now: Date()) {
            Self.value($0, $1)
        }
        #expect(matched.map(\.name) == ["Lamp", "Plug"], "a row matches when any item does")
        let contains = RowFilter(column: "capability", op: .contains, value: "draw on")
        #expect(TableFilterMatcher.filter(Self.devices, by: [contains], columns: Self.columns, now: Date()) {
            Self.value($0, $1)
        }.map(\.name) == ["Plug"], "a condition reads the texts")
    }

    @Test("cross-filtering, the value search, the cap, numbers in order, JSON has none")
    func narrowing() {
        let others = [RowFilter(column: "room", op: .isAnyOf, values: ["Den", "den"])]
        let levels = list(2, TableValueQuery(column: "level", otherFilters: others))
        #expect(levels.items == [TableValueItem(value: "40", count: 2)])
        let all = list(2, TableValueQuery(column: "level"))
        #expect(all.items.map(\.value) == ["7.5", "40", "100", nil])
        let searched = list(0, TableValueQuery(column: "room", search: "DE"))
        #expect(searched.items.map(\.value) == ["Den", "den"])
        let empty = list(0, TableValueQuery(column: "room", search: "(emp"))
        #expect(empty.items.map(\.value) == [nil])
        let capped = list(0, TableValueQuery(column: "room", limit: 2))
        #expect(capped.items.count == 2 && capped.isCapped && capped.distinctCount == 4)
        #expect(list(3, TableValueQuery(column: "data")) == .empty)
    }
}
