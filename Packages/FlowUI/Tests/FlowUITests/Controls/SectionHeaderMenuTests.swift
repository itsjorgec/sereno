// SectionHeaderMenuTests — the Excel-style header menus on the four section tables (D-106): every header has its
// filter column and the filter-only columns are named; each column's row value (what a cell lists, how it matches);
// Apply replacing only that column's filters; the value list under the quick search and the other columns' filters;
// Devices' list cells by capability name and the lead capability; Credentials listing no secret; where a 284 pt menu
// opens in the first and last columns.

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Header menus on the section tables (D-106)")
@MainActor
struct SectionHeaderMenuTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000) // 2027-01-15T08:00:00Z

    private static func keys(_ list: TableValueList) -> [String?] {
        list.items.map(\.value)
    }

    // MARK: Shared rules

    @Test("Apply replaces only that column's filters, where the first one stood")
    func replacing() {
        let room = RowFilter(column: "room", op: .equals, value: "Den")
        let name = RowFilter(column: "name", op: .contains, value: "Lamp")
        let room2 = RowFilter(column: "room", op: .contains, value: "Hall")
        let seen = RowFilter(column: "lastSeen", op: .today)
        let list = RowFilter(column: "room", op: .isAnyOf, values: ["Den", "Kitchen"])
        let filters = [name, room, seen, room2]
        #expect(SectionTableHeaderMenu.replacing(filters, on: "room", with: [list]) == [name, list, seen])
        #expect(SectionTableHeaderMenu.replacing(filters, on: "room", with: []) == [name, seen])
        let added = SectionTableHeaderMenu.replacing([name], on: "room", with: [list])
        #expect(added == [name, list], "a new one goes last")
    }

    @Test("a header's sort reads the model's: its direction on the sorted column, none elsewhere")
    func sort() {
        #expect(SectionTableHeaderMenu.sort(column: "room", sortedColumn: "room", ascending: false) == .descending)
        #expect(SectionTableHeaderMenu.sort(column: "room", sortedColumn: "room", ascending: true) == .ascending)
        let other = SectionTableHeaderMenu.sort(column: "name", sortedColumn: "room", ascending: true)
        #expect(other == TableHeaderSort.none)
    }

    // MARK: Devices

    private let devices = DeviceFixtures.all + [DeviceFixtures.hub]

    private func deviceValue(_ device: Device, _ column: String) -> TableFilterValue {
        DeviceTableListing.filterValue(of: device, column: column)
    }

    @Test("Devices: every header has a menu over its filter column; Capability and Reachable are Filter-only")
    func devicesHeaders() {
        let headed = Set(DevicesTable.headers.map(\.filter.id))
        let filterOnly = DeviceTableListing.filterColumns.map(\.id).filter { !headed.contains($0) }
        #expect(filterOnly == ["capability", "reachable"])
        #expect(DevicesTable.headers.allSatisfy { DeviceSortColumn(rawValue: $0.id) == $0.sort })
    }

    @Test("Devices: each column's value, as the cell shows it; Controls and Readings tick by capability name")
    func devicesValues() {
        let lamp = DeviceFixtures.lamp
        let climate = DeviceFixtures.climate
        #expect(deviceValue(lamp, "name") == .text("Living Room Lamp"))
        #expect(deviceValue(DeviceFixtures.lock, "room") == .text(DeviceTableListing.noRoom))
        #expect(deviceValue(lamp, "type") == .text("Light"))
        #expect(deviceValue(DeviceFixtures.lock, "lastSeen") == .none, "never seen lists as (Empty)")
        #expect(
            deviceValue(climate, "lastSeen") == .date(Date(timeIntervalSince1970: 500)),
            "unreachable still lists by the day it was last seen"
        )
        guard case let .list(texts, keys) = deviceValue(lamp, "controls") else {
            Issue.record("Controls is a list cell")
            return
        }
        #expect(keys == ["On / off", "Brightness", "Color temperature"])
        #expect(texts.contains("Brightness 60%"), "conditions still read the text: \(texts)")
        guard case let .list(_, readingKeys) = deviceValue(climate, "readings") else {
            Issue.record("Readings is a list cell")
            return
        }
        #expect(
            readingKeys == ["Temperature", "Humidity", "Characteristic VENDOR.X"],
            "an unnamed characteristic ticks by the name the page gives it"
        )
        #expect(deviceValue(DeviceFixtures.lock, "readings").listKeys(type: .text) == [nil], "nothing is (Empty)")
    }

    @Test("Devices: the Controls list ticks by capability; a row matches when any item does")
    func devicesListMatch() async {
        let model = DevicesTableTests.model(devices)
        await model.waitUntilLoaded()
        let controls = await model.headerValues(TableValueQuery(column: "controls"))
        #expect(Self.keys(controls) == ["Brightness", "Color temperature", "Lock", "On / off", nil])
        #expect(controls.rowCount == nil, "a list cell carries no row total")
        model.replaceFilters(on: "controls", with: [
            RowFilter(column: "controls", op: .isAnyOf, values: ["Lock", "Brightness"]),
        ])
        #expect(Set(model.visibleDevices.map(\.name)) == ["Living Room Lamp", "Front Door"])
        model.replaceFilters(on: "controls", with: [RowFilter(column: "controls", op: .isNoneOf, values: [nil])])
        #expect(Set(model.visibleDevices.map(\.name)) == ["Living Room Lamp", "Front Door"], "(Empty) excluded")
        let contains = RowFilter(column: "readings", op: .contains, value: "Battery 87")
        model.tableFilters = [contains]
        #expect(model.visibleDevices.map(\.name) == ["Hall Motion"], "a condition reads the cell's text")
    }

    @Test("Devices: a header filter naming one capability leads the cells; two, or 'is none of', lead nothing")
    func devicesLead() {
        let brightness = RowFilter(column: "controls", op: .isAnyOf, values: ["Brightness"])
        #expect(DeviceTableListing.lead(for: [brightness], in: devices) == .brightness)
        let humidity = RowFilter(column: "readings", op: .isAnyOf, values: ["Humidity", nil])
        #expect(DeviceTableListing.lead(for: [humidity], in: devices) == .humidity, "(Empty) names nothing")
        #expect(DeviceTableListing.lead(for: [brightness, humidity], in: devices) == nil, "two capabilities")
        let two = RowFilter(column: "controls", op: .isAnyOf, values: ["Brightness", "Lock"])
        #expect(DeviceTableListing.lead(for: [two], in: devices) == nil)
        let none = RowFilter(column: "controls", op: .isNoneOf, values: ["Brightness"])
        #expect(DeviceTableListing.lead(for: [none], in: devices) == nil)
        let capability = RowFilter(column: "capability", op: .equals, value: "Brightness")
        #expect(DeviceTableListing.lead(for: [capability, brightness], in: devices) == .brightness, "the same one")
        let lock = RowFilter(column: "capability", op: .equals, value: "Lock")
        #expect(DeviceTableListing.lead(for: [lock, brightness], in: devices) == nil, "different ones")
        #expect(DeviceTableListing.lead(for: [capability], in: devices) == .brightness, "D-104 unchanged")
        // A filter never changes the sort: the listing keeps the sort column and direction it was given.
        let query = DeviceQuery(filters: [brightness], sortColumn: .room, ascending: false)
        #expect(DeviceTableListing.visible(devices, query: query).map(\.name) == ["Living Room Lamp"])
    }

    @Test("Devices: a list counts under the search, the unreachable chip and the other columns' filters")
    func devicesCrossFilter() async {
        let model = DevicesTableTests.model(devices)
        await model.waitUntilLoaded()
        let rooms = await model.headerValues(TableValueQuery(column: "room"))
        #expect(rooms.items == [
            TableValueItem(value: "Bedroom", count: 1), TableValueItem(value: "Hallway", count: 1),
            TableValueItem(value: "Living Room", count: 2), TableValueItem(value: "Unassigned", count: 1),
        ])
        let sensors = await model.headerValues(TableValueQuery(
            column: "room", otherFilters: [RowFilter(column: "type", op: .equals, value: "Sensor")]
        ))
        #expect(Self.keys(sensors) == ["Bedroom", "Hallway"])
        model.searchText = "living"
        let searched = await model.headerValues(TableValueQuery(column: "type"))
        #expect(Self.keys(searched) == ["Light", "Unknown"])
        model.searchText = ""
        model.unreachableOnly = true
        let unreachable = await model.headerValues(TableValueQuery(column: "name"))
        #expect(Self.keys(unreachable) == ["Bedroom Climate"])
        let days = await model.headerValues(TableValueQuery(column: "lastSeen"))
        // Days are local days (D-106): the climate sensor's last-seen instant, 500 s after the epoch, is 1 Jan 1970
        // in UTC and 31 Dec 1969 in Chicago. The list and the matcher both cut in `TimeZone.current`.
        #expect(Self.keys(days) == [RowListSQL.dayKey(of: Date(timeIntervalSince1970: 500), timeZone: .current)])
    }

    // MARK: Credentials

    @Test("Credentials: every header has a menu; the columns are names, kinds, dates and use counts, never a secret")
    func credentialsColumns() {
        #expect(CredentialTableListing.filterColumns.map(\.id) == CredentialSortColumn.allCases.map(\.rawValue))
        #expect(CredentialTableListing.filterColumns.map(\.type) == [.text, .text, .datetime, .datetime, .number])
    }

    @Test("Credentials: the lists show names and kinds, under the search and the other filters, and no secret")
    func credentialsLists() async throws {
        let secret = "sk-live-0123456789"
        let model = try CredentialsModel(
            secretStore: InMemorySecretStore(), repository: CredentialRepository(database: AppDatabase.inMemory()),
            now: { Self.now }
        )
        _ = await model.create(name: "openweather", kind: .apiKey, secret: secret, note: "weather")
        _ = await model.create(name: "pushover", kind: .bearer, secret: secret, note: nil)
        _ = await model.create(name: "hook", kind: .apiKey, secret: secret, note: nil)
        var everything: [String] = []
        for column in CredentialTableListing.filterColumns {
            let list = await model.headerValues(TableValueQuery(column: column.id))
            everything += list.items.compactMap(\.value)
        }
        #expect(!everything.contains { $0.contains(secret) }, "\(everything)")
        let names = await model.headerValues(TableValueQuery(column: "name"))
        #expect(Self.keys(names) == ["hook", "openweather", "pushover"])
        let apiKeys = await model.headerValues(TableValueQuery(
            column: "name", otherFilters: [RowFilter(column: "kind", op: .isAnyOf, values: ["API key"])]
        ))
        #expect(Self.keys(apiKeys) == ["hook", "openweather"])
        model.search = "weather"
        let searched = await model.headerValues(TableValueQuery(column: "kind"))
        #expect(searched.items == [TableValueItem(value: "API key", count: 1)])
        model.replaceFilters(on: "kind", with: [RowFilter(column: "kind", op: .isNoneOf, values: ["Bearer token"])])
        model.search = ""
        #expect(model.visibleItems.map(\.name) == ["hook", "openweather"])
        #expect(model.filters.count == 1)
    }

    // MARK: Data overview

    private static func table(_ name: String, rows: Int, written: TimeInterval?) -> UserTableSummary {
        UserTableSummary(
            info: UserTableInfo(name: name, rowCount: rows, declaredColumns: [], sizeBytes: 4096, createdAt: nil),
            createdAt: nil, lastWriteAt: written.map(Date.init(timeIntervalSince1970:))
        )
    }

    @Test("Data overview: every header has a menu; Built-in is Filter-only")
    func overviewHeaders() {
        let headed = OverviewColumn.allCases.compactMap { DataOverviewGrid.filterColumn(for: $0.rawValue)?.id }
        #expect(headed == OverviewColumn.allCases.map(\.rawValue))
        let filterOnly = DataOverviewListing.filterColumns.map(\.id).filter { !headed.contains($0) }
        #expect(filterOnly == [DataOverviewListing.builtInColumn])
    }

    @Test("Data overview: Written by ticks writer by writer; lists follow the search and the other filters")
    func overviewLists() async {
        let writers = ["readings": ["a_flow/store", "b_flow/store"], "events": ["b_flow/store"]]
        let user = [
            Self.table("readings", rows: 10, written: 100), Self.table("events", rows: 3, written: nil),
            Self.table("scratch", rows: 0, written: nil),
        ]
        let builtIn = [Self.table(BuiltInTable.deviceEvents, rows: 50, written: 50)]
        let rows = DataOverviewListing.rows(
            builtIn: builtIn, user: user, sort: RowSort(column: "name"), writers: writers, retention: ["events": 7]
        )
        let readings = rows.first { $0.id == "readings" }
        #expect(readings.map { DataOverviewListing.filterValue(of: $0, column: "writtenBy") } == .list(
            texts: ["a_flow/store, b_flow/store"], keys: ["a_flow/store", "b_flow/store"]
        ))
        let byWriter = await DataOverviewListing.values(
            rows, query: TableValueQuery(column: "writtenBy"), now: Self.now
        )
        #expect(byWriter.items == [
            TableValueItem(value: "a_flow/store", count: 1), TableValueItem(value: "b_flow/store", count: 2),
            TableValueItem(value: nil, count: 2),
        ])
        let matched = DataOverviewListing.rows(
            builtIn: builtIn, user: user, sort: RowSort(column: "name"), writers: writers, retention: [:],
            filters: [RowFilter(column: "writtenBy", op: .isAnyOf, values: ["a_flow/store"])]
        )
        #expect(matched.map(\.id) == ["readings"], "a row matches when any writer does")
        let userOnly = await DataOverviewListing.values(rows, query: TableValueQuery(
            column: "rows", otherFilters: [RowFilter(column: DataOverviewListing.builtInColumn, op: .isFalse)]
        ), now: Self.now)
        #expect(Self.keys(userOnly) == ["0", "3", "10"])
        let searched = DataOverviewListing.searched(user, writers: writers, search: "B_FLOW")
        #expect(searched.map(\.name) == ["readings", "events"])
    }

    // MARK: Dashboards list

    private static func dashboard(_ slug: Slug, _ name: String, panels: Int, _ text: String?) -> DashboardSummary {
        DashboardSummary(
            slug: slug, name: name, description: text, panelCount: panels,
            updatedAt: Date(timeIntervalSince1970: 1_799_990_000)
        )
    }

    @Test("Dashboards list: its four headers have menus; lists follow the search and the other filters")
    func dashboardsLists() async {
        let headed = DashboardListModel.Column.allCases.compactMap {
            DashboardListGrid.filterColumn(for: $0.rawValue)?.id
        }
        #expect(headed == DashboardListModel.filterColumns.map(\.id), "no Filter-only column")
        let summaries = [
            Self.dashboard("home", "Home", panels: 4, "Humidity"), Self.dashboard("energy", "Energy", panels: 4, nil),
            Self.dashboard("garden", "Garden", panels: 1, "  "),
        ]
        let panels = await DashboardListModel.values(summaries, query: TableValueQuery(column: "panels"), now: Self.now)
        #expect(panels.items == [TableValueItem(value: "1", count: 1), TableValueItem(value: "4", count: 2)])
        let described = await DashboardListModel.values(summaries, query: TableValueQuery(
            column: "name", otherFilters: [RowFilter(column: "description", op: .isNotEmpty)]
        ), now: Self.now)
        #expect(Self.keys(described) == ["Home"])
        let blank = await DashboardListModel.values(
            summaries, query: TableValueQuery(column: "description"), now: Self.now
        )
        #expect(Self.keys(blank) == ["Humidity", nil], "a blank description is (Empty)")
        let searched = await DashboardListModel.values(
            DashboardListModel.filter(summaries, search: "hum"), query: TableValueQuery(column: "name"), now: Self.now
        )
        #expect(Self.keys(searched) == ["Home"])
    }

    // MARK: Placement in narrow windows

    @Test("a 284 pt menu: right-aligned under a last column, flipped under a first column, inside the host")
    func placement() {
        let width = DesignTokens.Metrics.HeaderMenu.width
        let menu = CGSize(width: width, height: 300)
        // A 900 pt window with a 220 pt sidebar: the table spans 220…900; headers 28 pt high at y 60.
        let host = CGRect(x: 220, y: 0, width: 680, height: 600)
        let first = CGRect(x: 220, y: 60, width: 180, height: 28)
        let firstButton = CGRect(x: first.maxX - 8 - 18, y: 65, width: 18, height: 18)
        let flipped = TableHeaderMenuPlacement.origin(
            button: firstButton, column: first, tableMinX: 220, menu: menu, bounds: host
        )
        #expect(flipped.x == first.minX, "flips to the first column's leading edge")
        #expect(flipped.y > first.maxY, "never covers its own header")
        let last = CGRect(x: 780, y: 60, width: 120, height: 28)
        let lastButton = CGRect(x: last.maxX - 8 - 18, y: 65, width: 18, height: 18)
        let trailing = TableHeaderMenuPlacement.origin(
            button: lastButton, column: last, tableMinX: 220, menu: menu, bounds: host
        )
        #expect(trailing.x + width == lastButton.maxX, "its trailing edge on the button's")
        #expect(trailing.x >= host.minX && trailing.x + width <= host.maxX)
        // A column wider than the room left of its button, in a table narrower than the menu: kept inside the host.
        let narrowHost = CGRect(x: 600, y: 0, width: 300, height: 600)
        let wide = CGRect(x: 600, y: 60, width: 300, height: 28)
        let wideButton = CGRect(x: wide.maxX - 8 - 18, y: 65, width: 18, height: 18)
        let kept = TableHeaderMenuPlacement.origin(
            button: wideButton, column: wide, tableMinX: 600, menu: menu, bounds: narrowHost
        )
        #expect(kept.x >= narrowHost.minX && kept.x + width <= narrowHost.maxX)
    }
}
