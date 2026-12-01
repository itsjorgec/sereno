// DataModel — the Data tab's state (DESIGN §10, D-33): the overview, the open table's grid, selection, query mode
// with history, and import. Every read and write goes through FlowStore's `UserTables`; FlowUI never sees SQL
// beyond the user's own query text (ADR 0027 §3).

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Observation
import os

/// The overview's sortable columns (DESIGN §10 "Name · Rows · Size · Last write · Created · Written by").
enum OverviewColumn: String, CaseIterable, Sendable, Hashable {
    case name, rows, size, lastWrite, retention, created, writtenBy

    var title: String {
        switch self {
        case .name: "Name"
        case .rows: "Rows"
        case .size: "Size"
        case .lastWrite: "Last write"
        case .retention: "Retention"
        case .created: "Created"
        case .writtenBy: "Written by"
        }
    }
}

/// The sheet the Data tab presents (DESIGN §10: every destructive step behind a confirm sheet).
enum DataSheet: Identifiable, Hashable {
    case newTable
    case importPreview
    case rename(String)
    case retention(String)
    case deleteTable(String)
    case deleteRows
    case rowDetail(Int64)

    var id: String {
        switch self {
        case .newTable: "new"
        case .importPreview: "import"
        case let .rename(name): "rename:\(name)"
        case let .retention(name): "retention:\(name)"
        case let .deleteTable(name): "delete:\(name)"
        case .deleteRows: "deleteRows"
        case let .rowDetail(id): "row:\(id)"
        }
    }
}

/// An export waiting for the save panel.
struct DataExport: Equatable {
    var data: Data
    var filename: String
    var format: DataExportFormat
}

/// What the grid shows: a page of the open table, or a query result.
struct GridContent: Equatable {
    var columns: [GridColumn]
    /// One per row; `rowIDs[i]` is the table `id` (`nil` for query rows).
    var rowIDs: [Int64?]
    var values: [[JSONValue]]

    static let empty = GridContent(columns: [], rowIDs: [], values: [])
}

@MainActor
@Observable
final class DataModel {
    static let logger = Logger(subsystem: "sereno.ui", category: "data")
    static let historyLimit = 10
    /// More than one home exists: a built-in's Home column shows when it opens (D-158); `AppModel` sets it.
    @ObservationIgnored var showsHomeColumn = false

    // MARK: Overview

    private(set) var summaries: [UserTableSummary] = []
    var overviewSearch = ""
    /// The overview's Filter chips (D-103), ANDed with its search; kept for the window's life like the search.
    var overviewFilters: [RowFilter] = []
    /// The overview table's sort (D-102); its header's chevron follows it. Name ascending until a header is clicked.
    var overviewSort = RowSort(column: OverviewColumn.name.rawValue)
    /// The overview's selected table (D-106); kept for the window's life like the sort.
    var overviewSelection: String?
    /// Overview column widths the user dragged, by column id (D-106); kept for the window's life.
    var overviewColumnWidths: [String: CGFloat] = [:]
    /// The overview's open header menu (D-106); `DataOverviewView` hosts it (`DataModel+Overview`).
    @ObservationIgnored let overviewHeaderMenus = TableHeaderMenuCenter()
    /// Table → `flow/action` slugs of the Store actions writing it.
    private(set) var writers: [String: [String]] = [:]
    /// Table → retention in days; a table without an entry keeps its rows forever (D-68).
    private(set) var retentionByTable: [String: Int] = [:]
    private(set) var isAvailable = false

    // MARK: Table

    private(set) var openTable: String?
    private(set) var columns: [ColumnInfo] = []
    private(set) var page: RowPage?
    /// The owner's custom capability aliases, as the hub's devices carry them (ADR 0037, D-132): the Device events
    /// grid shows a custom's alias name and value text. Read again with each Device events page
    /// (``reloadCapabilityAliases()``), so a renamed alias shows after the next device-log flush or reload.
    var capabilityAliases: CapabilityAliasTable = .empty
    var grid = GridState()
    /// Product words for filters another section set ("device is Dining Lights"), by filter id (``open(_:filters:)``).
    private(set) var filterCaptions: [UUID: DataFilterCaption] = [:]
    var selection: Set<Int64> = []
    /// Expanded JSON cells, as `rowKey:column`.
    var expandedCells: Set<String> = []
    /// The last failure, shown inline in the current view.
    var errorMessage: String?

    // MARK: Query mode

    var isQueryMode = false
    var queryText = ""
    private(set) var queryResult: QueryResult?
    private(set) var queryError: QueryError?
    private(set) var isRunningQuery = false
    private(set) var history: [String]
    let autocomplete = SQLAutocompleteModel()

    // MARK: Presentation

    var sheet: DataSheet?
    var pendingExport: DataExport?
    var isImporting = false
    /// A Data text field has focus: the grid's ⌘C, ↩ and ⌫ stand down.
    var isEditingText = false

    // MARK: Import

    var importPreview: ImportPreview?
    var importTableName = ""

    /// Device-log stats for the "Built-in" row; `nil` until loaded (tests set it).
    var deviceLogStats: DeviceLogStats?
    /// The "Flow runs" and "Flows" overview rows (D-57 note 2026-11-15); empty until loaded.
    var runViewSummaries: [UserTableSummary] = []

    @ObservationIgnored var tables: UserTables?
    @ObservationIgnored var deviceLog: DeviceLogRepository?
    @ObservationIgnored let runtime: AppRuntime?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let now: @MainActor () -> Date
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    /// The coalesced built-in reload a device-log flush scheduled (``scheduleBuiltInReload(after:)``).
    @ObservationIgnored var pendingBuiltInReload: Task<Void, Never>?
    /// How many times ``reloadBuiltIn()`` finished; tests read it to see flushes coalesce.
    @ObservationIgnored var builtInReloads = 0
    /// Reads a user table's page instead of the store (tests hold a read here to answer it late); `nil` reads
    /// `tables`.
    @ObservationIgnored var pageLoader: (@MainActor (String, RowQuery, PageRequest) async throws -> RowPage)?
    /// Counts page reads and grid resets; a read applies its answer only while it is still the newest.
    @ObservationIgnored private var pageGeneration = 0
    /// The page read leaving query mode started (``setQueryMode(_:)``); tests await it.
    @ObservationIgnored private(set) var pendingPageReload: Task<Void, Never>?
    /// The open header menu of the table view (D-106); the table view hosts it, the header buttons and chips use it.
    @ObservationIgnored let headerMenus = TableHeaderMenuCenter()
    /// Answers a header menu's value list instead of the store (tests); `nil` reads `tables`.
    @ObservationIgnored var valueLoader: (@MainActor (TableValueQuery) async -> TableValueList)?

    enum Keys {
        static let history = "ui.data.queryHistory"
        static let density = "ui.data.density"
        static let pageSize = "ui.data.pageSize"
    }

    init(
        runtime: AppRuntime?,
        tables: UserTables? = nil,
        deviceLog: DeviceLogRepository? = nil,
        defaults: UserDefaults = .standard,
        now: @escaping @MainActor () -> Date = { Date() }
    ) {
        self.runtime = runtime
        self.tables = tables
        self.deviceLog = deviceLog
        self.defaults = defaults
        self.now = now
        history = defaults.stringArray(forKey: Keys.history) ?? []
        grid.density = defaults.string(forKey: Keys.density).flatMap(DataDensity.init(rawValue:)) ?? .compact
        let size = defaults.integer(forKey: Keys.pageSize)
        grid.pageSize = GridState.pageSizes.contains(size) ? size : GridState.pageSizes[0]
    }

    // MARK: - Lifecycle

    /// Resolves the tables (waiting for the runtime to run), loads the overview, reads the open table again and
    /// follows Store writes. The model lives for the window (D-101) and is stopped while the section is hidden, when
    /// no Store write reaches it: every `start()` therefore reloads the table list and the open page (filters, sort
    /// and the selection of rows that still exist are kept), and a user table deleted meanwhile returns Data to the
    /// overview.
    func start() async {
        while tables == nil, let runtime, !Task.isCancelled {
            tables = await runtime.userTables
            if tables == nil {
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
        isAvailable = tables != nil
        if deviceLog == nil, let runtime {
            deviceLog = await runtime.deviceLog
        }
        await reloadOverview()
        if let openTable, !hasTable(openTable) {
            resetState(to: nil, filters: [])
        } else if openTable != nil {
            await reloadPage()
        }
        if let runtime, eventTask == nil {
            let stream = runtime.events()
            eventTask = Task { [weak self] in
                for await event in stream {
                    if Self.isStoreWrite(event) {
                        self?.scheduleRefresh()
                    } else if Self.isAliasChange(event) {
                        await self?.reloadCapabilityAliases()
                    }
                }
            }
        }
    }

    /// The section left (the view disappeared). The model lives for the window (D-101), so its sheet, file picker and
    /// save panel go with the section, or they would be up again on return with Back and Forward blocked; the open
    /// table, its filters and query mode stay (they are the place).
    func stop() {
        sheet = nil
        isImporting = false
        pendingExport = nil
        // A field focused when ⌘[ left the section goes away without reporting that it lost focus.
        isEditingText = false
        eventTask?.cancel()
        eventTask = nil
        refreshTask?.cancel()
    }

    /// A finished Store action wrote a row: the overview and the open page may be stale.
    nonisolated static func isStoreWrite(_ event: RuntimeEvent) -> Bool {
        if case let .executionFinished(execution, _) = event {
            return execution.actionType == .store && execution.status == .succeeded
        }
        return false
    }

    /// The owner saved, removed or imported an alias (ADR 0037 §7): the Device events grid re-reads the alias table
    /// at once, without waiting for the next page.
    nonisolated static func isAliasChange(_ event: RuntimeEvent) -> Bool {
        if case .capabilityAliasesChanged = event {
            return true
        }
        return false
    }

    /// Coalesces bursts of Store writes into one refresh 300 ms after the last.
    func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.refresh()
        }
    }

    /// Reloads the overview and, outside query mode, the open page.
    func refresh() async {
        await reloadOverview()
        if openTable != nil, !isQueryMode {
            await reloadPage()
        }
    }

    // MARK: - Overview

    func reloadOverview() async {
        guard let tables else { return }
        do {
            summaries = try await tables.overview()
            retentionByTable = try await tables.retentionDaysByTable()
            await reloadDeviceLogStats()
            await rebuildSchema()
        } catch {
            fail(error, doing: "load the tables")
        }
    }

    func updateWriters(flows: [Flow]) {
        let next = DataWriters.tables(in: flows)
        if next != writers {
            writers = next
        }
    }

    /// The user tables of the overview, searched by name or writer and in the overview's sort
    /// (`DataOverviewListing`, the same order the table shows).
    var visibleSummaries: [UserTableSummary] {
        let matching = DataOverviewListing.searched(summaries, writers: writers, search: overviewSearch)
        return DataOverviewListing.rows(
            builtIn: [], user: matching, sort: overviewSort, writers: writers, retention: retentionByTable,
            filters: overviewFilters, now: now()
        ).map(\.summary)
    }

    /// The overview table's rows: built-in and user tables searched, filtered and sorted together (D-75, D-103).
    var overviewRows: [DataOverviewRow] {
        DataOverviewListing.rows(
            builtIn: visibleBuiltInSummaries, user: visibleSummaries, sort: overviewSort, writers: writers,
            retention: retentionByTable, filters: overviewFilters, now: now()
        )
    }

    /// Whether a search or a filter narrows the overview (the count reads "M of N").
    var isOverviewNarrowed: Bool {
        SectionCount.isSearching(overviewSearch) || !overviewFilters.isEmpty
    }

    var openSummary: UserTableSummary? {
        isBuiltIn ? builtInSummaries.first { $0.name == openTable } : summaries.first { $0.name == openTable }
    }

    func open(_ table: String?) async {
        guard table != openTable else { return }
        await reset(to: table, filters: [])
    }

    /// Opens `table` and sets `filters` (``open(_:filters:)``), or with none clears the grid; always resets.
    func reset(to table: String?, filters: [DataFilterPreset]) async {
        resetState(to: table, filters: filters)
        if table != nil {
            await reloadPage()
        }
    }

    /// The synchronous half of ``reset(to:filters:)``: the table, the fresh grid and the filters are in place when it
    /// returns, so a place recorded or reopened in the same turn reads them (D-101); the rows follow `reloadPage()`.
    func resetState(to table: String?, filters: [DataFilterPreset]) {
        // A read still in flight was for the grid being replaced.
        pageGeneration += 1
        openTable = table
        autocomplete.openTable = table
        let density = grid.density
        let pageSize = grid.pageSize
        grid = GridState()
        grid.density = density
        grid.pageSize = pageSize
        if BuiltInTable.isBuiltIn(table) {
            grid.hidden = BuiltInTable.hiddenByDefault
            if !showsHomeColumn {
                grid.hidden.insert(BuiltInTable.homeColumn)
            }
        }
        grid.filters = filters.map(\.filter)
        filterCaptions = Dictionary(
            filters.compactMap { preset in preset.caption.map { (preset.filter.id, $0) } },
            uniquingKeysWith: { first, _ in first }
        )
        selection = []
        expandedCells = []
        page = nil
        columns = []
        errorMessage = nil
        // A query result belongs to the grid it was run in; it never shows under another table or a reopened one.
        queryResult = nil
        queryError = nil
    }

    /// Reads the open table's page with the grid's filters, sort and paging. Only the newest read is applied: a read
    /// that answers after another one started, or after the table changed (`resetState`), is dropped, so one table's
    /// rows (and the ids that feed selection and Delete Rows) never land under another (Back / Forward, D-101).
    func reloadPage() async {
        guard let tables, let openTable else { return }
        pageGeneration += 1
        let generation = pageGeneration
        do {
            let request = PageRequest(offset: grid.offset, limit: grid.pageSize)
            if openTable == BuiltInTable.deviceEvents {
                await reloadCapabilityAliases()
            }
            let page = if isBuiltIn {
                try await builtInPage(of: openTable, tables: tables, query: grid.query, page: request)
            } else if let pageLoader {
                try await pageLoader(openTable, grid.query, request)
            } else {
                try await tables.rows(in: openTable, query: grid.query, page: request, now: now())
            }
            guard generation == pageGeneration else { return }
            // Every write below is skipped when the value is unchanged (`update`): Device events reads its page again
            // after every device-log flush, and an unchanged page must not rebuild the grid (2026-11-06).
            update(\.columns, page.columns)
            var adopted = grid
            adopted.adopt(page.columns.map(GridColumn.init))
            update(\.grid, adopted)
            if page.rows.isEmpty, page.matchingCount > 0, grid.pageIndex > 0 {
                grid.clampPage(matching: page.matchingCount)
                return await reloadPage()
            }
            update(\.page, page)
            update(\.selection, selection.intersection(page.rows.map(\.id)))
            update(\.errorMessage, nil)
        } catch {
            guard generation == pageGeneration else { return }
            errorMessage = String(describing: error)
        }
    }

    /// Reads the alias table from the hub's devices (the hub applies it to every device it hands out, ADR 0037 §7);
    /// written only when it changed. Without a runtime or a hub (previews, tests) the table is kept as it is.
    func reloadCapabilityAliases() async {
        guard let hub = await runtime?.deviceHub else { return }
        await update(\.capabilityAliases, Self.aliasTable(from: hub.devices()))
    }

    /// Every alias the devices carry, one per characteristic.
    nonisolated static func aliasTable(from devices: [Device]) -> CapabilityAliasTable {
        CapabilityAliasTable(devices.flatMap { Array($0.capabilityAliases.values) })
    }

    /// Writes `value` only when it differs: an `@Observable` write invalidates every reader even when the value is
    /// equal, so a live reload that changed nothing must not write.
    private func update<Value: Equatable>(_ keyPath: ReferenceWritableKeyPath<DataModel, Value>, _ value: Value) {
        if self[keyPath: keyPath] != value {
            self[keyPath: keyPath] = value
        }
    }

    /// What the grid draws in the current mode.
    var content: GridContent {
        if isQueryMode {
            guard let result = queryResult else { return .empty }
            return GridContent(
                columns: result.columns.map { GridColumn(name: $0.name, type: $0.type) },
                rowIDs: result.rows.map { _ in nil },
                values: result.rows
            )
        }
        guard let page else { return .empty }
        // The visible columns and where each sits in the stored row are worked out once, not per row.
        let visible = grid.visibleColumns(page.columns.map(GridColumn.init))
        let sources = visible.map { column in page.columns.firstIndex { $0.name == column.name } }
        return GridContent(
            columns: visible,
            rowIDs: page.rows.map(\.id),
            values: page.rows.map { row in
                sources
                    .map { index in index.flatMap { row.values.indices.contains($0) ? row.values[$0] : nil } ?? .null }
            }
        )
    }

    func toggleSort(_ column: String, additive: Bool) async {
        guard !isQueryMode else { return }
        grid.toggleSort(column, additive: additive)
        await reloadPage()
    }

    func setPage(_ index: Int) async {
        grid.pageIndex = max(0, index)
        await reloadPage()
    }

    func setPageSize(_ size: Int) async {
        grid.setPageSize(size)
        defaults.set(grid.pageSize, forKey: Keys.pageSize)
        await reloadPage()
    }

    func setDensity(_ density: DataDensity) {
        grid.density = density
        defaults.set(density.rawValue, forKey: Keys.density)
    }

    func applyFilter(_ filter: RowFilter) async {
        grid.upsertFilter(filter)
        await reloadPage()
    }

    func removeFilter(_ id: UUID) async {
        grid.removeFilter(id)
        filterCaptions[id] = nil
        await reloadPage()
    }

    func setSearch(_ text: String) async {
        grid.search = text
        grid.pageIndex = 0
        await reloadPage()
    }

    /// Plain click selects one row, ⌘-click toggles, ⇧-click extends from the last selected row.
    func select(_ id: Int64, toggle: Bool = false, extend: Bool = false) {
        let ids = page?.rows.map(\.id) ?? []
        if extend, let anchor = selection.compactMap({ ids.firstIndex(of: $0) }).max(),
           let target = ids.firstIndex(of: id)
        {
            selection.formUnion(ids[min(anchor, target) ... max(anchor, target)])
        } else if toggle {
            if selection.contains(id) {
                selection.remove(id)
            } else {
                selection.insert(id)
            }
        } else {
            selection = [id]
        }
    }

    /// ⌘C: the selected rows as CSV with a header, in grid order (DESIGN §10).
    func selectionCSV() -> String? {
        let content = content
        let rows = content.rowIDs.indices.filter { content.rowIDs[$0].map(selection.contains) ?? false }
        guard !rows.isEmpty else { return nil }
        return DataFormat.csv(columns: content.columns, rows: rows.map { content.values[$0] })
    }

    /// The whole stored row as one object, every column (hidden ones too), for the row-detail sheet.
    func rowObject(id: Int64) -> JSONValue? {
        guard let page, let row = page.rows.first(where: { $0.id == id }) else { return nil }
        return DataFormat.rowObject(columns: page.columns.map(GridColumn.init), values: row.values)
    }

    /// The `data` values on this page, for "Promote to column" suggestions.
    var pageDataValues: [JSONValue] {
        guard let page, let index = page.columns.firstIndex(where: { $0.name == "data" }) else { return [] }
        return page.rows.map { $0.values[index] }
    }

    var promotableKeys: [String] {
        DataFormat.promotableKeys(in: pageDataValues, existing: Set(columns.map(\.name)))
    }

    // MARK: - Writes

    func deleteSelectedRows() async {
        guard let tables, let openTable, !selection.isEmpty, !isBuiltIn else { return }
        do {
            try await tables.deleteRows(ids: Array(selection), in: openTable)
            selection = []
            await reloadPage()
            await reloadOverview()
        } catch {
            fail(error, doing: "delete the rows")
        }
    }

    func createTable(_ name: String, columns: [DeclaredColumn]) async throws {
        guard let tables else { return }
        try await tables.createTable(name, columns: columns)
        await reloadOverview()
    }

    func renameTable(_ name: String, to newName: String) async throws {
        guard let tables, !BuiltInTable.isBuiltIn(name) else { return }
        try await tables.renameTable(name, to: newName)
        if openTable == name {
            openTable = newName
            autocomplete.openTable = newName
        }
        await reloadOverview()
    }

    func dropTable(_ name: String) async throws {
        guard let tables, !BuiltInTable.isBuiltIn(name) else { return }
        try await tables.dropTable(name)
        if openTable == name {
            await open(nil)
        }
        await reloadOverview()
    }

    func promote(_ key: String, type: ColumnType) async throws {
        guard let tables, let openTable, !isBuiltIn else { return }
        try await tables.promoteColumn(key, type: type, in: openTable)
        await reloadPage()
        await reloadOverview()
    }

    /// The exported bytes and a file name; `filtered` uses the grid's filters, search and sort.
    func export(table: String, format: DataExportFormat, filtered: Bool) async throws -> (Data, String) {
        guard let tables else { throw CocoaError(.fileWriteUnknown) }
        let query = filtered && table == openTable ? grid.query : nil
        let text: String = if BuiltInTable.isBuiltIn(table) {
            try await exportBuiltIn(table, format: format, query: query ?? RowQuery(), tables: tables)
        } else {
            switch format {
            case .csv: try await tables.exportCSV(table: table, query: query, now: now())
            case .json: try await tables.exportJSON(table: table, query: query, now: now())
            }
        }
        let name = DataFormat.exportFilename(table: table, format: format, filtered: query != nil, now: now())
        return (Data(text.utf8), name)
    }

    // MARK: - Import

    private func fail(_ error: any Error, doing what: String) {
        Self.logger.error("could not \(what, privacy: .public): \(String(describing: error), privacy: .public)")
        errorMessage = "Could not \(what): \(error)"
    }
}

// MARK: - Header menus (D-106)

extension DataModel {
    /// The value list a header menu (or the Filter editor's checklist) shows for a column of the open table: its
    /// distinct values with row counts under the other filters and the quick search. A user table reads it from
    /// FlowStore (`UserTables.distinctValues`); Device events through the read-only query path like its page. A
    /// failure comes back as the list's message, never as a thrown error. No list in query mode.
    func valueList(_ query: TableValueQuery) async -> TableValueList {
        if let valueLoader {
            return await valueLoader(query)
        }
        guard let tables, let openTable, !isQueryMode else { return .empty }
        let request = DistinctValuesRequest(
            query: RowQuery(filters: query.otherFilters, search: grid.search), valueSearch: query.search,
            limit: query.limit, now: now()
        )
        do {
            guard isBuiltIn else {
                return try await TableValueList(tables.distinctValues(
                    in: openTable, column: query.column, filters: request.query.filters, search: request.query.search,
                    valueSearch: request.valueSearch, limit: request.limit, now: request.now
                ))
            }
            let columns = BuiltInTable.columns(of: openTable)
            let type = columns.first { $0.name == query.column }?.type ?? .text
            let statement = try BuiltInTable.distinctSQL(
                view: openTable, columns: columns, column: query.column, request: request
            )
            let result = try await tables.query(sql: statement.sql, arguments: statement.arguments, limit: query.limit)
            return TableValueList(RowListSQL.values(from: result.rows, type: type))
        } catch where error is CancellationError || Task.isCancelled {
            // Not a failure: the menu asked again (another character typed) or closed, and GRDB interrupted SQLite
            // (it surfaces the interrupt of a cancelled task as `CancellationError`). The caller drops the answer of
            // a cancelled task, so no failure line is shown and no newer answer is replaced.
            return .empty
        } catch {
            // Product words only: no raw error text in the menu, and nothing logged (it could name the table).
            return .failed(Self.valueListFailure)
        }
    }

    /// What a header menu (or the Filter editor's checklist) says when the values cannot be listed.
    static let valueListFailure = "Could not list this column’s values."

    /// A header menu's Apply: `filters` replace every filter on `column`, and the page reads again.
    func replaceFilters(on column: String, with filters: [RowFilter]) async {
        let kept = Set(filters.map(\.id))
        for filter in grid.filters where filter.column == column && !kept.contains(filter.id) {
            filterCaptions[filter.id] = nil
        }
        grid.replaceFilters(on: column, with: filters)
        await reloadPage()
    }

    /// A header menu's sort row: sort by `column` alone.
    func sort(by column: String, ascending: Bool) async {
        guard !isQueryMode else { return }
        grid.setSort(column, ascending: ascending)
        await reloadPage()
    }
}

// MARK: - Query mode

extension DataModel {
    /// The Query toggle. Leaving query mode always reads the table's page again: Store writes made meanwhile are not
    /// followed in query mode, and a place reopened in query mode may not have its rows yet.
    func setQueryMode(_ on: Bool) {
        let wasOn = isQueryMode
        isQueryMode = on
        selection = []
        if on, queryText.isEmpty, let openTable {
            let source = isBuiltIn ? openTable : UserTables.tableNamePrefix + openTable
            queryText = "SELECT * FROM \(source) LIMIT 100"
        }
        if wasOn, !on, openTable != nil {
            pendingPageReload = Task { [weak self] in await self?.reloadPage() }
        }
    }

    func runQuery() async {
        guard let tables, !isRunningQuery else { return }
        let sql = queryText
        isRunningQuery = true
        defer { isRunningQuery = false }
        do {
            queryResult = try await tables.query(sql: sql)
            queryError = nil
            remember(sql)
        } catch let error as QueryError {
            queryError = error
        } catch {
            queryError = QueryError(kind: .sqlite, message: String(describing: error))
        }
    }

    /// Keeps the last ten distinct queries, newest first.
    func remember(_ sql: String) {
        let trimmed = sql.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        history.removeAll { $0 == trimmed }
        history.insert(trimmed, at: 0)
        history = Array(history.prefix(Self.historyLimit))
        defaults.set(history, forKey: Keys.history)
    }
}

extension DataModel {
    /// Reloads every table's columns for the autocomplete.
    func rebuildSchema() async {
        guard let tables else { return }
        var schema: [SQLSchemaTable] = []
        for summary in summaries {
            let columns = await (try? tables.schema(of: summary.name)) ?? []
            schema.append(SQLSchemaTable(
                name: summary.name, rowCount: summary.info.rowCount, columns: columns.map(GridColumn.init)
            ))
        }
        if deviceLogStats != nil {
            schema += builtInSummaries.map { summary in
                SQLSchemaTable(
                    name: summary.name, rowCount: summary.info.rowCount,
                    columns: BuiltInTable.viewColumns(of: summary.name)
                )
            }
        }
        autocomplete.schema = schema
    }
}

extension DataModel {
    /// The retention of a user table in days; `nil` keeps rows forever. Built-in tables have none.
    func retentionDays(for table: String) -> Int? {
        BuiltInTable.isBuiltIn(table) ? nil : retentionByTable[table]
    }

    /// "Forever" or "30 days" (the overview cell and the sheet summary).
    nonisolated static func retentionLabel(_ days: Int?) -> String {
        guard let days else { return "Forever" }
        return days == 1 ? "1 day" : "\(days) days"
    }

    /// Sets (or with `nil` clears) a user table's retention, reloads the overview; failures land in `errorMessage`.
    @discardableResult
    func setRetention(table: String, days: Int?) async -> Bool {
        guard let tables, !BuiltInTable.isBuiltIn(table) else { return false }
        do {
            try await tables.setRetentionDays(table: table, days: days)
        } catch {
            fail(error, doing: "set the retention of \(table)")
            return false
        }
        errorMessage = nil
        await reloadOverview()
        return true
    }
}

extension UserTableSummary {
    /// The overview's "Created": the creation time kept in `meta_user_tables` (tables that predate v004 carry
    /// the migration time), else the oldest row's `created_at`; `nil` (shown as "—") when neither exists.
    var tableCreatedAt: Date? {
        info.createdAt ?? createdAt
    }
}
