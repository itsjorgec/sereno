# 0031. Dashboards: SQL panels on a 12-column grid, rendered with Swift Charts

- Status: Accepted
- Accepted by Jorge 2026-10-31 (PRD edits applied the same day)
- Date: 2026-10-31
- Deciders: Jorge (request, 2026-10-31); orchestrator (Claude Fable 5.1)
- PRD: §5.1, §5.4, §9.1, §9.3, §16 (Phase 2 "Saved queries and dashboards"), §18 Q6; ADR 0002, 0014, 0016,
  0017, 0018, 0027, 0029, 0030; D-33, D-57

## Context

D-33 and PRD §9.3 left "Grafana-style dashboards" in Phase 2, to be built "on the Data tab's grid and query
surface". That surface exists: `UserTables.query(sql:arguments:limit:)` (`UserTables+Query.swift`) runs one
read-only `SELECT`/`WITH` on a read-only connection, checked with `Statement.isReadonly` and the `DatabaseRegion`
allowlist (`user_*`, `builtin_device_events` and its two backing tables), binds `QueryArgument` values and caps
rows at `defaultQueryLimit` (1000). The device event log (ADR 0030) gives dashboards data from first launch, and
the humidity dogfood (ADR 0032) needs averages per room and per home over a chosen timeframe. Jorge pulled
dashboards into Phase 1 on 2026-10-31 ("pull the trigger on all of the dashboarding components") with an agreed
shape: a Dashboards section, a drag-and-drop 12-column grid, one SQL query plus one visualization per panel,
stat · table · bar · line via Swift Charts, storage in SQLite with a `sereno.dashboard` document; time range,
thresholds, gauge, import/export and multiple dashboards in a second wave.

## Decision

A dashboard is a value (`Dashboard`: slug, name, grid, panels) stored as JSON in the one SQLite file, edited in a
Dashboards section, and rendered panel by panel through the existing read-only query path.

### 1. Model and storage

- `Dashboard`, `Panel`, `Visualization` and `GridLayout` live in `FlowEngine/Dashboard/` (new, pure Swift):
  `FlowStore` depends only on `FlowEngine` (ADR 0016), so the typed model sits where `Flow` does. `GridLayout` is
  pure functions (place, push down on collision, float up) with unit tests.
- Migration `v006_dashboards` (`Migrations/V006Dashboards.swift`) creates `dashboards(id TEXT PK, slug TEXT UNIQUE,
  name, description, definition TEXT CHECK (json_valid(definition)), created_at, updated_at)`; `definition` is
  `{ grid: { columns: 12 }, time_range, panels: [...] }`. An engine table, so the query guard refuses it. No
  version table: in-session undo and the export document are the history. The same additive migration adds
  `meta_user_tables.retention_days INTEGER NULL` for ADR 0032, so one task owns `Migrator.swift` this slice.
- `FlowStore/DashboardRepository.swift`: `list`, `load(slug:)`, `save`, `delete`, one write transaction each.
- A panel: `id` (UUID), `title`, `x y w h` (0 ≤ x, x + w ≤ 12, w ≥ 1, h ≥ 1, y ≥ 0), `visualization`
  (`stat | table | bar | line`; wave 2 adds `gauge`), `sql`, `refresh_seconds` (null = manual, else ≥ 5, default
  60) and `options`: stat `{ unit, decimals }`, bar `{ x, y }`, line `{ x, series[] }`, table `{}`.

### 2. The document

`FlowFormat.DashboardDocument` is `{ format: "sereno.dashboard", format_version: 1, exported_at, app_version,
dashboard }`, encoded and checked like `BackupDocument`. `DashboardValidator` checks the envelope, slug grammar
(`Slug`), unique panel ids, grid bounds, no overlaps, a known visualization, `refresh_seconds` ≥ 5 and a leading
`SELECT`/`WITH` per panel (the real guard runs at query time). Import reuses the ADR 0029 sheet (Replace / Import
as copy). No redaction pass: the document holds titles, layout and the user's SQL text, and no field can carry a
credential, because SQL never reaches the Keychain and `StoreExecutor` refuses `$credential:` placeholders, so
query results cannot contain one either. `sereno.backup` gains a `dashboards` array in wave 2.

### 3. The query contract

Panels call `UserTables.query` and nothing else: same connection, allowlist and 1000-row cap. Three additions in
`UserTables+Query.swift`, behind the existing entry point:

- `QueryResult.tablesRead: Set<String>` from `statement.databaseRegion`, so a panel knows whether it reads the
  device log (refresh on flush) or a user table.
- `query(sql:arguments:limit:deadline:)` installs `sqlite3_progress_handler` on `db.sqliteConnection` for the
  statement and clears it in `defer`; a panel past `Dashboard.panelDeadline` (2 s) fails with "took longer than
  2 s" in the panel, never a hang. The Data tab keeps its unbounded path.
- Wave 2: named parameters `:from`, `:to` (`StoreTimestamp` strings) and `:bucket_seconds`, bound only when
  `sqlite3_bind_parameter_index` reports the name in the prepared statement; any other parameter is rejected.
  Named rather than positional `?` so a panel that ignores the time range still runs. Values are bound, never
  interpolated; the text the user typed is the text SQLite prepares.

Charts draw at most `ChartBucketer.maxPoints` (500): a FlowUI pure function averages a longer series into buckets
by x (wave 1); wave 2 adds SQL-side grouping through `:bucket_seconds`.

> **Note, 2026-10-31 (task 8.2).** GRDB's `databaseRegion` reports a view together with its backing tables, so
> `tablesRead` for a query on `builtin_device_events` includes `device_state_log` and `devices_cache`. Panels
> decide "reads the device log" from that set, so the view and its tables both count.

> **Note, 2026-11-15 (task 8.26, owner request "automation health").** Migration `v010_flow_runs_views` adds two more
> built-in views, admitted beside `builtin_device_events`: `builtin_flow_runs` (one row per run: `id, flow_id,
> flow_slug, flow_name, flow_enabled, trigger_slug, trigger_name, trigger_type, status, started_at, finished_at,
> duration_ms, error_code, error_message, error_action, steps, retries, failed_step`) and `builtin_flows` (one row per
> Flow: `id, slug, name, enabled, version, created_at, updated_at, trigger_type, last_run_at, last_run_status,
> runs_24h, failures_24h`). They deliberately omit every step's `input`, `output` and `error` JSON, every action's
> `config`, and the Flow's `description` and `tags`; the error fields are the engine's `code`, `message` and
> `action` from `runs.error`. Unlike the device log's tables, `runs`, `action_executions`, `flows` and `actions` are
> admitted only as tables a view reads: `checkTables` refuses a column of theirs outside the views' footprint (every
> path), and query mode compiles a statement that touches them a second time, never run, on a schema-only in-memory
> copy in which the four tables exist under other names and the two views are rebuilt over those names, so a
> statement that names one of them itself (bare, `main.`, quoted, or under a CTE named like a view) is refused
> (`UserTables.checkViewOnlyTables`). `tablesRead` reports the view and its tables as for device events (a
> `count(*)` reports the tables only). The 1,000-row cap and the read-only guard are unchanged. Measured on 50,000
> runs × 5 executions over 90 days: 1.5 to 57 ms per sample query; no index was added.

> **Note, 2026-11-15 (task 8.27, D-124).** The "Automation health" panels ship as a dashboard, not a button:
> `Dashboard.automationHealth()` (FlowEngine) is seeded once per database into `dashboards` beside Home, an ordinary
> row like any other, by `DashboardStore.seedAutomationHealth()` (FlowUI; the runtime store reads and writes the
> setting `dashboards.seeded.automation_health`, FlowStore `SettingsKey.automationHealthSeeded`). There is no
> built-in or read-only dashboard kind and no change to §1's storage: once seeded the user may edit, rename or
> delete it, and the flag keeps a deleted one from coming back. A dashboard already holding the slug is left alone.

### 4. Visualizations

Swift Charts (`import Charts`; macOS 13+/macCatalyst 16+, below the 26 floors in `Packages/FlowUI/Package.swift`)
renders bar and line; stat is SwiftUI and table reuses `DataGrid`. Only `FlowUI` imports Charts:
`scripts/check-imports.sh` has no Charts rule today, so the slice adds `Charts` to the UI-framework regex of the
FlowUI-only rule and to the FlowEngine/FlowFormat purity rule. Data shaping (`PanelData`: column roles, defaults,
bucketing, number formatting) is UIKit-free and tested by `swift test`. Series colours reuse existing tokens
(proposed D-67); no new colorsets.

> **Note, 2026-10-31 (task 8.7).** `DataGrid` is bound to `DataModel` (its query result is private), so the table
> panel reuses the grid's cells (`DataGridHeaderCell`, `DataGridCell`) in a small read-only grid, not the grid.

### 5. Grid and editing (UI rules proposed as D-63 to D-66, PLAN slice 8)

12 columns, row height `DesignTokens.Metrics.dashboardRowHeight` (60 pt), gutter `Spacing.sp3`, panel minimum
2×2, default 6×4. "Edit layout" is a toolbar toggle; in edit mode the header grip drags (ghost at the target cell,
live float-up preview, one undo entry per drop) and a bottom-right handle of the `ResizeHandle` family resizes in
column and row steps. Keyboard: a selected panel moves with arrows, resizes with ⇧-arrows, ↩ opens the editor, ⌫
deletes after confirmation. Edits go through a `DashboardDocument` modelled on `EditorDocument` (ADR 0027 §2):
`UndoStack<Dashboard>` snapshots, 1 s autosave to `DashboardRepository`.

### 6. Refresh

Per panel: the `refresh_seconds` timer while the section is visible (the `keepStatsFresh` pattern in
`DataModel+BuiltIn.swift`), a toolbar Refresh, and `AppRuntime.deviceLogFlushes()` (being added for the Data tab
latency item in PLAN "Open items surfaced in slice 8a") coalesced to ≥ 1 s for panels whose `tablesRead` include
`device_state_log` or `builtin_device_events`. Wave 2: `RuntimeEvent.executionFinished` of a Store action
refreshes panels reading that `user_<table>`.

> **Note, 2026-11-15 (task 8.26).** `DashboardRefreshSignal.flowRuns` is sent for every `RuntimeEvent.runFinished`
> (published by `ObservedRunStore.recordRunFinished`; a run's start sends nothing). Panels whose last `tablesRead`
> include `builtin_flow_runs`, `builtin_flows`, `runs` or `flows` re-run at the end of the same 10 s window the
> device-log panels use (`PanelRunner.signalCoalesceWindow`, `t.deviceLogRefresh`); a flush and a finished run in one
> window re-run each panel once.

### 7. Out of scope

Alerting (Flows and Notify do it), template variables beyond the time range, plugins, remote data sources, public
links, annotations, folders, refresh under 5 s, any SQL that writes, dashboards in the MCP surface (ADR 0008).

## Consequences

### Positive

Every panel is one `SELECT` against tables the user already sees in the Data tab, with the same guard, so the
security surface does not grow. The dogfood (ADR 0032) becomes three panels. Model, grid math, validator and data
shaping are pure Swift, tested on a plain macOS runner.

### Negative / risks

A second `@Observable` document next to `EditorDocument`, sharing only `UndoStack`. Swift Charts is a new framework
in FlowUI. Grid drag and drop on Catalyst is hand-made; budget: 20 panels at 60 fps while dragging. A panel over a
512 MiB log can hit the 2 s deadline; the fix is a narrower `WHERE` or wave 2 bucketing.

## Alternatives considered

- **A "Chart" toggle in the Data tab's query mode**: no layout, persistence or multi-panel view.
- **Model in FlowFormat only, JSON blobs in FlowStore**: every layer decodes on read and the store cannot type it.
- **One row per panel (`dashboard_panels`)**: every drag updates many rows and export reassembles them; one JSON
  definition saves the dashboard as one value, as `flow_versions.snapshot` does.
- **A third-party charting package**: Swift Charts is first-party and accessible by default (PRD §5.4).
- **Positional `?` for the time range**: forces every panel to take exactly two values.

## PRD edits (applied 2026-10-31)

- §9.1: add `dashboards(id, slug UNIQUE, name, description, definition JSON, created_at, updated_at)` and
  `meta_user_tables.retention_days` (migration `v006_dashboards`).
- §9.3 last sentence → "Dashboards over user tables and the built-in views ship in Phase 1 slice 8 (ADR 0031);
  saved queries remain Phase 2."
- §16: Phase 2 bullet → "Saved queries over Store tables (dashboards moved to Phase 1, ADR 0031)"; Phase 1 item 8
  → "Dogfood: capture humidity for every sensor into a user table and read it on a dashboard (ADR 0032); run for
  2 weeks; fix reliability bugs."
- §11: new §11.13 "Dashboards view: see DESIGN §14 (D-63 to D-67)".

## Notes

2026-10-31, two owner decisions that change wave 1 scope:

- Dashboards is a top-level sidebar section placed above Flows. It opens a table of dashboards with an "Add
  dashboard" button at the top right; clicking a row opens that dashboard. Multiple dashboards therefore move from
  wave 2 into wave 1 (task 8.16 brought forward).
- Every section's primary "Add <noun>" button must look and sit the same. A new D row will follow.

2026-11-15, import and export (owner: "Can we import dashboards too?", D-127, PLAN 8.17). §2 stands with three
changes. The import sheet is a dashboard variant of the ADR 0029 sheet (`Import/DashboardImportPlan.swift`),
reached by File › Import…, a drop or ⌘V on the Dashboards list page; File › Export… writes the open dashboard.
The validator now also refuses a panel whose SQL text names a table outside the §3 allowlist
(`FlowFormat.DashboardSQL`, a lexical reading that mirrors `UserTables.builtinViews` and its admitted tables; the
compiled-statement guard of §3 still runs at query time), so a document naming `runs` cannot be saved; the sheet
adds a warning per `user_*` table this database lacks. Exported dashboards now go through `SecretRedactor` like
every other export, for one uniform pipeline; for a dashboard the app wrote it changes nothing (the shipped examples
prove it byte for byte). And `sereno.backup` carries `dashboards` from format_version 2 (ADR 0029 note of the same
date), not in wave 2.

## Related

ADR 0002/0014 (one SQLite file, GRDB), 0016 (layering, `check-imports.sh`), 0017 (`DashboardDocument` is
`@MainActor`), 0018 (files only through panels), 0027 §2–§3 (document pattern, runtime seam), 0029 (envelope,
import sheet), 0030 (the log every dashboard reads), 0032 (humidity dogfood); D-33, D-57; PLAN "Phase 1 — slice 8".
