// DataModel+BuiltIn — the "Built-in" group's side of the Data model (D-57): the single `isBuiltIn` switch, the
// overview rows (Device events from the log's stats; Flow runs and Flows from one count query each, D-57 note
// 2026-11-15), a built-in's page through the read-only query path, and its export.

import FlowEngine
import FlowServices
import FlowStore
import Foundation

extension DataModel {
    /// With a runtime, how often the built-in row and table reload even without a flush: a safety net so a missed
    /// signal never leaves the view stale for long.
    static let safetyPollInterval: Duration = .seconds(30)
    /// Flushes closer together than this produce one reload (a 200-row batch flush can follow the 1 s tick).
    static let flushCoalesceWindow: Duration = .milliseconds(250)
    /// Without a runtime (previews, tests over an injected repository) there is no flush stream: poll instead.
    static let fallbackPollInterval: Duration = .seconds(5)

    /// Reloads the built-in row's stats (through the runtime when there is one, else the injected repository).
    /// An unchanged answer is not written back, so a flush or poll that found nothing new redraws nothing.
    func reloadDeviceLogStats() async {
        let stats: DeviceLogStats?
        if let runtime {
            stats = try? await runtime.deviceLogStats()
        } else if let deviceLog {
            stats = try? await deviceLog.stats()
        } else {
            return
        }
        if stats != deviceLogStats {
            deviceLogStats = stats
        }
        if let runViews = await loadRunViewSummaries(), runViews != runViewSummaries {
            runViewSummaries = runViews
        }
    }

    /// The stats, and the open page when a built-in table is open outside query mode.
    func reloadBuiltIn() async {
        await reloadDeviceLogStats()
        if openTable != nil, isBuiltIn, !isQueryMode {
            await reloadPage()
        }
        builtInReloads += 1
    }

    /// Keeps the built-in row and table fresh until cancelled (the Data view's `.task`): driven by the runtime's
    /// device-log flushes, or a ``fallbackPollInterval`` poll without a runtime.
    func keepStatsFresh() async {
        await keepStatsFresh(flushes: runtime?.deviceLogFlushes())
    }

    /// Reloads once, then after every flush on `flushes` (a burst within `coalesce` is one reload, at most
    /// `coalesce` after the first flush) and every `safetyPoll`. A `nil` stream polls every `poll` instead.
    func keepStatsFresh(
        flushes: AsyncStream<DeviceLogFlush>?,
        safetyPoll: Duration = DataModel.safetyPollInterval,
        coalesce: Duration = DataModel.flushCoalesceWindow,
        poll: Duration = DataModel.fallbackPollInterval
    ) async {
        await reloadBuiltIn()
        guard let flushes else {
            while !Task.isCancelled {
                try? await Task.sleep(for: poll)
                guard !Task.isCancelled else { return }
                await reloadBuiltIn()
            }
            return
        }
        defer {
            pendingBuiltInReload?.cancel()
            pendingBuiltInReload = nil
        }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { [weak self] in
                for await _ in flushes {
                    await self?.scheduleBuiltInReload(after: coalesce)
                }
            }
            group.addTask { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: safetyPoll)
                    guard !Task.isCancelled else { return }
                    await self?.reloadBuiltIn()
                }
            }
        }
    }

    /// Reloads `delay` after the first flush of a burst; later flushes join the pending reload rather than
    /// pushing it back, so a steady stream of flushes cannot starve the view.
    func scheduleBuiltInReload(after delay: Duration) {
        guard pendingBuiltInReload == nil else { return }
        pendingBuiltInReload = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.pendingBuiltInReload = nil
            await self?.reloadBuiltIn()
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
        Self.builtInSummaries(deviceLog: deviceLogStats, runViews: runViewSummaries)
    }

    /// Device events (once its stats loaded), then the run views that answered.
    static func builtInSummaries(
        deviceLog: DeviceLogStats?, runViews: [UserTableSummary]
    ) -> [UserTableSummary] {
        (deviceLog.map { [BuiltInTable.summary($0)] } ?? []) + runViews
    }

    /// The overview rows of Flow runs and Flows, read through the query path; a view that fails to answer (a
    /// database before v010, a stopped runtime) is left out. `nil` without tables.
    func loadRunViewSummaries() async -> [UserTableSummary]? {
        guard let tables else { return nil }
        var summaries: [UserTableSummary] = []
        for view in BuiltInTable.runViews {
            if let stats = try? await tables.query(sql: BuiltInTable.runViewStatsSQL(of: view), limit: 1) {
                summaries.append(BuiltInTable.runViewSummary(view, stats: stats))
            }
        }
        return summaries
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
        let all = BuiltInTable.columns(of: view)
        // The Home column goes out only while it shows (more than one home, D-158).
        let hidden = BuiltInTable.hiddenByDefault.union(showsHomeColumn ? [] : [BuiltInTable.homeColumn])
        let columns = all.filter { !hidden.contains($0.name) }
        let indices = columns.compactMap { column in all.firstIndex(of: column) }
        var rows: [[JSONValue]] = []
        var offset = 0
        while true {
            let request = PageRequest(offset: offset, limit: UserTables.defaultQueryLimit)
            let statement = try BuiltInTable.pageSQL(view: view, columns: all, query: query, page: request, now: now())
            let result = try await tables.query(sql: statement.sql, arguments: statement.arguments)
            rows += result.rows.map { row in indices.map { row[$0] } }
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
