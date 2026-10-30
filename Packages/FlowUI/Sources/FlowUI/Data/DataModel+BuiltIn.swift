// DataModel+BuiltIn — the "Built-in" group's side of the Data model (D-57): the single `isBuiltIn` switch, the
// overview rows, a built-in's page through the read-only query path, and its export.

import FlowEngine
import FlowStore
import Foundation

extension DataModel {
    /// How often the built-in row's stats reload while the Data tab is visible; the log grows continuously.
    static let statsRefreshInterval: Duration = .seconds(5)

    /// Reloads the built-in row's stats (through the runtime when there is one, else the injected repository).
    func reloadDeviceLogStats() async {
        if let runtime {
            deviceLogStats = try? await runtime.deviceLogStats()
        } else if let deviceLog {
            deviceLogStats = try? await deviceLog.stats()
        }
    }

    /// Reloads the stats now and every ``statsRefreshInterval`` until cancelled (a view's `.task`).
    func keepStatsFresh(interval: Duration = DataModel.statsRefreshInterval) async {
        while !Task.isCancelled {
            await reloadDeviceLogStats()
            if openTable != nil, isBuiltIn, !isQueryMode {
                await reloadPage()
            }
            try? await Task.sleep(for: interval)
        }
    }

    // MARK: Built-in group (D-57)

    /// The single switch: the open table is a read-only built-in view. Every view that hides or disables a write
    /// (delete table, delete rows, promote, rename) asks this, and the model refuses the same writes.
    var isBuiltIn: Bool {
        BuiltInTable.isBuiltIn(openTable)
    }

    /// The "Built-in" overview rows; empty until the log's stats have loaded.
    var builtInSummaries: [UserTableSummary] {
        deviceLogStats.map { [BuiltInTable.summary($0)] } ?? []
    }

    /// The built-in rows matching the overview search (by title or view name).
    var visibleBuiltInSummaries: [UserTableSummary] {
        let term = overviewSearch.trimmingCharacters(in: .whitespaces).lowercased()
        return builtInSummaries.filter { summary in
            term.isEmpty || BuiltInTable.title(of: summary.name).lowercased().contains(term)
                || summary.name.contains(term)
        }
    }

    /// The breadcrumb and export title of `name`.
    func title(of name: String) -> String {
        BuiltInTable.isBuiltIn(name) ? BuiltInTable.title(of: name) : name
    }

    // MARK: - Table

    /// Opens a table in the grid (`nil` returns to the overview), resetting filters, sort, selection and paging.
    /// A page of a built-in view through query mode's read-only path (the store's allowlist is the guard).
    func builtInPage(
        of view: String, tables: UserTables, query: RowQuery, page: PageRequest
    ) async throws -> RowPage {
        let columns = BuiltInTable.columns(of: view)
        let moment = now()
        let statement = try BuiltInTable.pageSQL(view: view, columns: columns, query: query, page: page, now: moment)
        let result = try await tables.query(sql: statement.sql, arguments: statement.arguments, limit: page.limit)
        let total = try await builtInCount(
            BuiltInTable.countSQL(view: view, columns: columns, query: RowQuery(), now: moment), tables: tables
        )
        let matching = try query.isUnfiltered ? total : await builtInCount(
            BuiltInTable.countSQL(view: view, columns: columns, query: query, now: moment), tables: tables
        )
        return BuiltInTable.page(from: result, columns: columns, total: total, matching: matching, offset: page.offset)
    }

    func builtInCount(_ statement: BuiltInTable.Statement, tables: UserTables) async throws -> Int {
        try await tables.query(sql: statement.sql, arguments: statement.arguments, limit: 1)
            .rows.first?.first?.intValue ?? 0
    }

    /// Every matching row of a built-in, paged through the read-only query path.
    func exportBuiltIn(
        _ view: String, format: DataExportFormat, query: RowQuery, tables: UserTables
    ) async throws -> String {
        let columns = BuiltInTable.columns(of: view).filter { $0.name != "id" }
        let all = BuiltInTable.columns(of: view)
        var rows: [[JSONValue]] = []
        var offset = 0
        while true {
            let request = PageRequest(offset: offset, limit: UserTables.defaultQueryLimit)
            let statement = try BuiltInTable.pageSQL(view: view, columns: all, query: query, page: request, now: now())
            let result = try await tables.query(sql: statement.sql, arguments: statement.arguments)
            rows += result.rows.map { Array($0.prefix(columns.count)) }
            guard result.rows.count == request.limit else { break }
            offset += request.limit
        }
        let gridColumns = columns.map { GridColumn(name: $0.name, type: $0.type) }
        switch format {
        case .csv:
            return DataFormat.csv(columns: gridColumns, rows: rows)
        case .json:
            let objects = rows.map { DataFormat.rowObject(columns: gridColumns, values: $0) }
            return CopyJSON.prettyString(.array(objects))
        }
    }
}
