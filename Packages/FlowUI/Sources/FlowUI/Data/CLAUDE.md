# Data

The Data section: the overview of user tables and the read-only Built-in group, one open table's grid (filters,
sort, frozen column, expandable cells, paging), the read-only SQL query mode with autocomplete, add / rename /
retention / CSV import sheets, and export. Package rules (tokens, sheets that fit, Escape-aware fields, hosted
tests): see `Packages/FlowUI/CLAUDE.md`. SQL itself lives in FlowStore (`UserTables*`, `RowListSQL`); read
`Packages/FlowStore/CLAUDE.md` before changing filters, value lists or local days.

## Rules that bind changes here

- DESIGN §10 (Data tab, table view); ADR 0030 (device event log), ADR 0032 §3 (retention).
- D-57 Built-in group, D-68 retention, D-74 Add table from CSV, D-75 one flat overview with a Built-in pill,
  D-102 table look, D-103 Filter, D-106 header menus (`Controls/CLAUDE.md`), D-170 name-only headers, D-108 local
  days (Proposed).
- `Data/BuiltInTable.swift` + `DataModel.isBuiltIn` are the one switch for the read-only Built-in group; a built-in
  is read through the read-only query path, never written. The group has three tables (D-57 note 2026-11-15):
  Device events, Flow runs (`builtin_flow_runs`) and Flows (`builtin_flows`). Each has its column table
  (`deviceEventColumns`, `flowRunColumns`, `flowColumns`), `viewColumns(of:)` for query mode and the autocomplete,
  and `defaultOrder(of:)`; `hiddenByDefault` is one set across them (each grid hides the ones it has). The run views'
  ids are text, so `BuiltInTable.page` numbers their rows by position; boolean columns (1 / 0 in SQLite) become
  booleans there. Their overview rows come from one count query each (`runViewStatsSQL`, `runViewSummary`,
  `DataModel.loadRunViewSummaries`, size unknown).
- Device events and custom capability aliases (D-132, ADR 0037 §4): `BuiltInTable.capabilityDisplay` /
  `valueDisplay` give a cell's alias name (tooltip: the stored slug) and value text; display only, the column
  expressions, filters, value lists and SQL keep the stored `custom(<UUID>)` slug and the raw value. The grid
  reaches them through `DataGridColumnLayout.aliases` (`DataGridAliasColumn`, set only on the Device events grid
  outside query mode); `DataModel.capabilityAliases` is read from the hub's devices with each Device events page
  (`reloadCapabilityAliases()`) and at once on `RuntimeEvent.capabilityAliasesChanged` (`isAliasChange`).
- Query mode is one read-only `SELECT` / `WITH`, capped at 1,000 rows (`UserTables.defaultQueryLimit`), guarded in
  FlowStore; never relax the guard from here.

## Where things live

| Path | What |
|---|---|
| `DataView`, `DataTableView`, `DataQueryBar` | Section shell, one table, query mode; `DataKeyCommands` (in `DataView.swift`) |
| `DataModel` (+ `BuiltIn`, `Open`, `Overview`, `Import`) | State, paging, reloads, value lists; `DataOpenRequest` / `DataFilterPreset` |
| `DataOverviewView`, `DataOverviewGrid`, `DataOverviewListing` | Overview on `SectionGrid` (pure listing) |
| `DataGrid`, `DataGridRow`, `DataGridLiveState`, `DataGridLook`, `DataGridProbe` | The custom grid; per-frame state; shared cell chrome |
| `GridState` | Filters, quick search, multi-sort, columns, density, paging (value type, pure) |
| `DataGridResultSort` | In-memory sort for query results and the dashboard table panel |
| `SQLEditor`, `SQLAutocomplete`, `SQLAutocompletePlacement` | Query editor and its popover (shared with the panel editor) |
| `DataSheets`, `DataCSVSheetParts`, `CSVImportModel`, `DataPopovers`, `DataPreview` | Add / rename / retention / CSV sheets, Filter and Columns popovers |

## Invariants

- The grid stays cheap at 500 rows only while `DataGrid.body` reads nothing that changes per frame: rows are
  `Equatable` `DataGridRow`s keyed by table `id` that never read `DataModel` in their body (the row menu is its own
  view); the horizontal scroll and the hover live in `DataGridLiveState` (frozen cells and the two hovered rows read
  them); `reloadPage()` writes a property only when its value changed.
- The row menu is attached per cell (D-141): `DataGridRowMenu` gets the cell (`DataGridMenuCell`: column, stored
  value, alias text) and leads with "Filter for …" / "Exclude …" (`QuickFilter.value(of:type:)` reads the stored value
  as the SQL reads its column), applied with `replaceFilters(on:with:)`; none in query mode.
- The grid is not `SectionGrid` (frozen column, ⇧-click sort, expandable cells), but shares its look:
  `DataGridCellChrome` (`DataGridLook.swift`) and `Metrics.TableLook`. Headers show the name only (D-170): the type
  is the header menu's first line (`TableFilterColumn.typeCaption`, `DataFormat.typeCaption`) and the Columns
  popover's tag. The dashboard's table panel and the panel editor's Rows grid draw `DataGridCell` too, so a change here shows in Dashboards.
- Opening Data from elsewhere goes through `DataModel+Open`: a `DataOpenRequest` (carried by
  `AppModel.pendingDataOpen`) opens a table with `DataFilterPreset`s set as ordinary removable `RowFilter`s, chips in
  product words ("View history in Data" uses the hidden `device_id` column). Take a request with the synchronous
  `DataModel.begin(_:)`: setting a place across two turns records a stray Back / Forward entry (D-101).
- `DataModel` lives for the window (`AppModel.dataModel`) and is started and stopped per visit (`DataView`
  `.task` / `.onDisappear`): `start()` must be safe after `stop()`, `stop()` closes its sheets and prompts, a return
  reloads with `reloadPage()` (a late read is dropped by generation), and a query-mode place keeps its SQL and never
  re-runs it.
- Built-in rows follow the recorder's flushes; `DataModel+BuiltIn` coalesces close flushes and polls only without a
  runtime (previews, tests).

## How to extend

- **A grid column behaviour**: `GridState` (pure, `GridStateTests`) first, then `DataGrid`; keep rows `Equatable`.
- **A new built-in table**: a case in `BuiltInTable` (columns, filters, the read-only query), the FlowStore
  allowlist for its view, and the overview row; a new built-in is an architecture change (ADR 0030 added the
  first), so it needs an ADR.
- **A filter operator**: FlowStore `RowFilter.Operator` and `RowListSQL`, then `TableFilterMatcher` in
  `Controls/TableFilter/` (parity test), then the editor and chips.

## Tests

```sh
cd Packages/FlowUI && swift test --filter "Data|BuiltIn|GridState|SQLAutocomplete|CSVImport|DeviceHistory|Retention"
```

`DataGridInvalidationTests` hosts the grid over `DataGridHarness` and counts bodies through `DataGridProbe` (DEBUG);
it is a nested suite inside the serialized `SectionGridInvalidationTests` (see `Controls/CLAUDE.md` for the hosted
test rules). Keep its bounds.

## Gotchas

- The run views' overview rows live in the stored `DataModel.runViewSummaries` (an extension cannot hold state),
  reloaded with the device-log stats in `reloadDeviceLogStats()` and written only when they changed; the
  autocomplete schema takes each built-in's own row count from `builtInSummaries`. A built-in's empty-grid text is
  `BuiltInTable.emptyText(of:)` (`BuiltInRunViewsOverviewTests`).
- The toolbar Import… and Add table › From CSV file… both create a table from a CSV (open: merge them; PLAN
  slice 8 wave 1 open items).
- Two near-identical search fields exist: `SectionListHeader`'s and `DataSearchField` in `DataView.swift`.
- Import… (`DataView.importFile`) checks the file's size against `ImportPreview.maxFileBytes` (10 MB) before reading
  it, and the preview refuses more than `bulkInsertRowLimit` rows; the error shows the "The file is … MB" wording.
- A bare-date value in a cell, and CSV import's dates, are read as midnight UTC (D-108 open).
