// SectionTableFilterTests — D-103 in each section table: the columns the Filter editor offers, each row's value as
// the table shows it, and the filters as one more input of the pure listings, ANDed with search and (in Devices)
// with the unreachable chip, without touching the sort.

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

@Suite("Section table filters")
@MainActor
struct SectionTableFilterTests {
    private let now = Date(timeIntervalSince1970: 1_000_000)

    // MARK: Devices

    @Test("Devices offers every column, Capability and Reachable, titled as the headers read")
    func deviceColumns() {
        let columns = DeviceTableListing.filterColumns
        #expect(columns.map(\.title)
            == ["Name", "Room", "Type", "Capability", "Controls", "Readings", "Reachable", "Last seen"])
        #expect(columns.map(\.type) == [.text, .text, .text, .text, .text, .text, .boolean, .datetime])
        #expect(Set(columns.map(\.id)).count == columns.count)
    }

    @Test("a device's values are what its row shows")
    func deviceValues() {
        let climate = DeviceFixtures.climate
        #expect(DeviceTableListing.filterValue(of: climate, column: "room") == .text("Bedroom"))
        #expect(DeviceTableListing.filterValue(of: DeviceFixtures.lock, column: "room") == .text("Unassigned"))
        #expect(DeviceTableListing.filterValue(of: climate, column: "type") == .text(DeviceLabels.typeName(.sensor)))
        #expect(DeviceTableListing.filterValue(of: climate, column: "reachable") == .boolean(false))
        #expect(DeviceTableListing.filterValue(of: DeviceFixtures.lock, column: "lastSeen") == .none)
        guard case let .list(texts, keys) = DeviceTableListing.filterValue(of: climate, column: "readings") else {
            Issue.record("readings are a list cell")
            return
        }
        // Both halves: the texts are what the cell shows, the keys are the capability names the checklist ticks.
        #expect(texts.contains { $0.hasPrefix("Humidity") })
        #expect(keys.contains(DeviceLabels.name(of: .humidity, on: climate)), "keys are capability names")
        #expect(!keys.contains { $0.contains("%") }, "keys carry no reading text")
        #expect(DeviceTableListing.filterValue(of: climate, column: "nope") == .none)
    }

    private func names(_ filters: [RowFilter], search: String = "") -> [String] {
        DeviceTableListing.visible(DeviceFixtures.all, query: DeviceQuery(
            search: search, filters: filters, now: now
        )).map(\.name)
    }

    @Test("Capability contains Humidity; Reachable; Last seen; ANDed with each other and the search")
    func deviceFilters() {
        let humidity = RowFilter(column: "capability", op: .contains, value: "Humidity")
        #expect(names([humidity]) == ["Bedroom Climate"])
        #expect(names([RowFilter(column: "reachable", op: .isFalse)]) == ["Bedroom Climate"])
        #expect(names([RowFilter(column: "lastSeen", op: .isEmpty)]).isEmpty, "a date column has no is empty")
        let seen = RowFilter(column: "lastSeen", op: .before, value: "1970-01-01T00:16:00Z") // 960 s
        #expect(names([seen]) == ["Bedroom Climate"])
        #expect(names([RowFilter(column: "room", op: .equals, value: "Unassigned")]) == ["Front Door"])
        let hallway = RowFilter(column: "room", op: .equals, value: "Hallway")
        #expect(names([RowFilter(column: "name", op: .contains, value: "o"), hallway]) == ["Hall Motion"])
        #expect(names([humidity, hallway]).isEmpty, "every chip applies")
        #expect(names([humidity], search: "lamp").isEmpty)
        #expect(names([RowFilter(column: "controls", op: .contains, value: "Brightness")]) == ["Living Room Lamp"])
    }

    @Test("the model's chips narrow the count and keep the sort")
    func devicesModel() async {
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: "homekit", devices: DeviceFixtures.all))
        await hub.connectAll()
        let model = DevicesModel(
            hubProvider: { hub }, defaults: UserDefaults(suiteName: "filters-\(UUID().uuidString)") ?? .standard,
            pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        defer { model.stop() }
        #expect(!model.isNarrowed)
        model.toggleSort(.name)
        model.tableFilters = [RowFilter(column: "reachable", op: .isTrue)]
        #expect(model.isNarrowed)
        #expect(model.visibleDevices.map(\.name) == ["Living Room Lamp", "Hall Motion", "Front Door"])
        #expect(model.sortColumn == .name && !model.sortAscending)
        model.tableFilters = []
        #expect(!model.isNarrowed)
    }

    // MARK: Credentials

    private static func credential(
        _ name: String, _ kind: CredentialKind, created: TimeInterval?, used: TimeInterval?, uses: Int
    ) -> CredentialItem {
        CredentialItem(
            name: name, kind: kind, createdAt: created.map(Date.init(timeIntervalSince1970:)),
            lastUsedAt: used.map(Date.init(timeIntervalSince1970:)), note: "never searched for its value",
            hasMetadata: created != nil,
            uses: (0 ..< uses).map { CredentialUse(flowSlug: "flow", actionSlug: "action_\($0)") }
        )
    }

    private let credentials = [
        credential("owm_key", .apiKey, created: 100, used: 999_000, uses: 2),
        credential("bearer", .bearer, created: 200, used: nil, uses: 0),
        credential("orphan", .custom, created: nil, used: nil, uses: 1),
    ]

    @Test("Credentials offers its five columns and never a value")
    func credentialColumns() {
        #expect(CredentialTableListing.filterColumns.map(\.title)
            == ["Name", "Kind", "Created", "Last used", "Referenced by"])
        #expect(CredentialTableListing.filterColumns.map(\.type) == [.text, .text, .datetime, .datetime, .number])
        #expect(!CredentialTableListing.filterColumns.contains { $0.title.lowercased().contains("secret") })
    }

    @Test("Kind by its label, never used is empty, Referenced by counts")
    func credentialFilters() {
        func names(_ filter: RowFilter) -> [String] {
            CredentialTableListing.filtered(credentials, by: [filter], now: now).map(\.name)
        }
        #expect(names(RowFilter(column: "kind", op: .equals, value: "Bearer token")) == ["bearer"])
        #expect(names(RowFilter(column: "lastUsed", op: .last24Hours)) == ["owm_key"])
        #expect(names(RowFilter(column: "lastUsed", op: .before, value: "2026-01-01")) == ["owm_key"])
        #expect(names(RowFilter(column: "created", op: .after, value: "1970-01-01T00:02:00Z")) == ["bearer"])
        #expect(names(RowFilter(column: "referencedBy", op: .ge, value: "1")) == ["owm_key", "orphan"])
        #expect(names(RowFilter(column: "referencedBy", op: .eq, value: "0")) == ["bearer"])
    }

    @Test("the Credentials model ANDs its chips with the search and keeps the sort")
    func credentialsModel() async throws {
        let database = try AppDatabase.inMemory()
        let model = CredentialsModel(
            secretStore: InMemorySecretStore(), repository: CredentialRepository(database: database),
            now: { [now] in now }
        )
        _ = await model.create(name: "owm_key", kind: .apiKey, secret: "s3cret-value", note: nil)
        _ = await model.create(name: "pushover", kind: .apiKey, secret: "other", note: nil)
        _ = await model.create(name: "token", kind: .bearer, secret: "s3cret-value", note: nil)
        model.filters = [RowFilter(column: "kind", op: .equals, value: "API key")]
        #expect(model.isNarrowed)
        model.sort = CredentialSort(column: .name, ascending: false)
        #expect(model.visibleItems.map(\.name) == ["pushover", "owm_key"])
        model.search = "owm"
        #expect(model.visibleItems.map(\.name) == ["owm_key"])
        model.search = "s3cret"
        #expect(model.visibleItems.isEmpty, "the search never sees a value")
    }

    // MARK: Data overview

    private static func table(
        _ name: String, rows: Int, size: Int64?, written: TimeInterval?, created: TimeInterval?
    ) -> UserTableSummary {
        UserTableSummary(
            info: UserTableInfo(
                name: name, rowCount: rows, declaredColumns: [], sizeBytes: size,
                createdAt: created.map(Date.init(timeIntervalSince1970:))
            ),
            createdAt: nil, lastWriteAt: written.map(Date.init(timeIntervalSince1970:))
        )
    }

    private func overview(_ filters: [RowFilter], ascending: Bool = true) -> [String] {
        DataOverviewListing.rows(
            builtIn: [Self.table(BuiltInTable.deviceEvents, rows: 500, size: 4096, written: 999_990, created: nil)],
            user: [
                Self.table("readings", rows: 48, size: 2048, written: 999_000, created: 10),
                Self.table("door_events", rows: 12, size: nil, written: nil, created: 20),
            ],
            sort: RowSort(column: OverviewColumn.name.rawValue, ascending: ascending),
            writers: ["readings": ["log_climate/store"]], retention: ["readings": 30],
            filters: filters, now: now
        ).map(\.summary.name)
    }

    @Test("the overview offers its seven columns plus Built-in; Size is in bytes")
    func overviewColumns() {
        let columns = DataOverviewListing.filterColumns
        #expect(columns.map(\.title)
            == ["Name", "Rows", "Size", "Last write", "Retention", "Created", "Written by", "Built-in"])
        #expect(columns.map(\.type) == [.text, .number, .number, .datetime, .text, .datetime, .text, .boolean])
        #expect(columns.first { $0.title == "Size" }?.placeholder?.contains("bytes") == true)
    }

    @Test("overview filters: by type, as shown, built-ins included, the sort kept")
    func overviewFilters() {
        let events = BuiltInTable.deviceEvents
        #expect(overview([]) == [events, "door_events", "readings"])
        #expect(overview([RowFilter(column: "builtIn", op: .isTrue)]) == [events])
        #expect(overview([RowFilter(column: "rows", op: .lt, value: "100")]) == ["door_events", "readings"])
        #expect(overview([RowFilter(column: "size", op: .ge, value: "2048")], ascending: false) == ["readings", events])
        #expect(overview([RowFilter(column: "retention", op: .equals, value: "Forever")]) == ["door_events"])
        #expect(overview([RowFilter(column: "retention", op: .isEmpty)]) == [events], "a built-in shows —")
        #expect(overview([RowFilter(column: "writtenBy", op: .contains, value: "climate")]) == ["readings"])
        #expect(overview([RowFilter(column: "lastWrite", op: .last24Hours)]) == [events, "readings"])
        #expect(overview([RowFilter(column: "name", op: .contains, value: "device")]) == [events], "by the title")
    }

    @Test("the Data model keeps overview filters beside its search; the count narrows")
    func dataModel() async throws {
        let database = try AppDatabase.inMemory()
        try await DataPreview.seed(database.userTables)
        let defaults = try #require(UserDefaults(suiteName: "data-filters-\(UUID().uuidString)"))
        let model = DataModel(runtime: nil, tables: database.userTables, defaults: defaults)
        await model.start()
        #expect(!model.isOverviewNarrowed)
        model.overviewFilters = [RowFilter(column: "rows", op: .gt, value: "20")]
        #expect(model.isOverviewNarrowed)
        #expect(model.overviewRows.map(\.summary.name) == ["readings"])
        #expect(model.visibleSummaries.map(\.name) == ["readings"])
        model.overviewSearch = "door"
        #expect(model.overviewRows.isEmpty)
    }

    // MARK: Dashboards

    private func dashboard(_ slug: Slug, _ name: String, panels: Int, updated: TimeInterval, _ text: String?)
        -> DashboardSummary
    {
        DashboardSummary(
            slug: slug, name: name, description: text, panelCount: panels,
            updatedAt: Date(timeIntervalSince1970: updated)
        )
    }

    @Test("Dashboards offers its four columns; a blank description is empty")
    func dashboardFilters() {
        #expect(DashboardListModel.filterColumns.map(\.title) == ["Name", "Panels", "Last updated", "Description"])
        #expect(DashboardListModel.filterColumns.map(\.type) == [.text, .number, .datetime, .text])
        let all = [
            dashboard("home", "Home", panels: 4, updated: 999_000, nil),
            dashboard("energy", "Energy", panels: 1, updated: 10, "Plugs"),
            dashboard("garden", "Garden", panels: 0, updated: 20, "  "),
        ]
        func slugs(_ filter: RowFilter) -> [Slug] {
            DashboardListModel.filter(all, by: [filter], now: now).map(\.slug)
        }
        #expect(slugs(RowFilter(column: "description", op: .isEmpty)) == ["home", "garden"])
        #expect(slugs(RowFilter(column: "panels", op: .between, value: "1", secondValue: "4")) == ["home", "energy"])
        #expect(slugs(RowFilter(column: "updated", op: .last7Days)) == ["home"])
        #expect(slugs(RowFilter(column: "name", op: .startsWith, value: "g")) == ["garden"])
    }

    @Test("the Dashboards model ANDs chips with search; the count narrows")
    func dashboardsModel() async {
        let store = InMemoryDashboardStore(dashboards: [
            Dashboard(slug: "energy", name: "Energy", description: "Plugs and the heat pump"),
            Dashboard(slug: "garden", name: "Garden", description: "Humidity outside"),
        ])
        let list = DashboardListModel(store: store)
        await list.load()
        #expect(!list.isNarrowed)
        list.filters = [RowFilter(column: "description", op: .contains, value: "OUTSIDE")]
        #expect(list.isNarrowed)
        #expect(list.sortedSummaries.map(\.slug) == ["garden"])
        list.search = "energy"
        #expect(list.sortedSummaries.isEmpty)
    }
}
