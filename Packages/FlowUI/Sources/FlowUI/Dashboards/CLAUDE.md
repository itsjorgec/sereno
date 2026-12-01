# Dashboards

The Dashboards section: the list page, one open dashboard's 12-column grid of SQL panels drawn with Swift Charts, the
panel editor sheet and the dashboard time range. Package rules (tokens, previews, hosted tests, sheets): see
`Packages/FlowUI/CLAUDE.md`; the stored model is FlowEngine `Dashboard/`, the document FlowFormat `DashboardDocument`.

## Rules that bind changes here

- ADR 0031 (dashboards), ADR 0032 (sensor history samples); DESIGN §14 (§14.10 time range and its SQL idioms).
- D-63 (superseded by D-72), D-64 grid, D-65 card, D-66 editor (preview, 2026-11-13 note), D-67 chart colours,
  D-72 / D-73 list page, D-119 time range (supersedes D-70; notes 2026-11-14: coarser buckets, 10 s device-log refresh),
  D-120 hover, legend, `series_by`, ⌘D, 200-row table draw, D-121 date-time picker in Custom…, D-123 panel menu,
  D-124 the seeded "Automation health" dashboard, D-125 no layout mode, D-127 import and export.
- Import and export (D-127): the import sheet's dashboard half lives in `Import/` (`DashboardImportPlan`, with
  `ImportModel.performDashboard()` saving through `DashboardListModel.importDashboard(_:replacing:scope:home:)`,
  which discards an open copy before a Replace); ⌘V on the list page is `AppModel.pasteDashboard()` (`ShellKeyCommands`); File ›
  Export… on an open dashboard is `AppModel.dashboardExport(slug:appVersion:at:)` (`App/AppModel+Export.swift`).
  FlowUI's own `DashboardDocument` (the editor) shadows FlowFormat's; reach the file type as
  `DashboardExportDocument`.
- There is no layout mode (D-125): the grip and the resize corner (`Grid/GridHandles.swift`) are always live and
  show on hover (`GridHoverState`, written by the cell's `.onHover` in `DashboardGridView`) and on the selected
  panel (`GridHandleVisibility`); hidden they are transparent and not hit-testable. Only the handles read the hover,
  so a pointer crossing cards re-runs no card body; never put hover into `GridCellSlot`'s equality or the card.
  Arrows and ⇧-arrows act on the selection at any time (`GridKeyCommand.resolve`).
- The card's "…" menu is the app's own (`Panels/PanelMenu.swift`, D-123): E / D / ⌫ only while it is open (pure
  `PanelMenuState`); it draws in the `.appMenuHost()` that `DashboardGridHost` puts around the grid (no host, no
  menu), and on close the grid takes the keyboard back (`.tableHeaderMenuReturnsFocus` in `DashboardGridView`).
- `Panels/` is the only place that may `import Charts` (`LineChartPanel`, `BarChartPanel`; `check-imports.sh`).
- Numbers that are rules, not tuning: a panel query returns at most 1,000 rows (`UserTables.defaultQueryLimit`,
  FlowStore); a table panel and the editor's Rows grid draw at most 200 (`DesignTokens` `dashboard.tableRows`,
  `PanelText.drawnRows`); a chart series at most 500 points (`ChartBucketer.maxPoints`); a refresh's budget is
  `Dashboard.panelDeadline` (2 s, FlowEngine).
- Panel SQL may name only `:from`, `:to`, `:bucket_seconds` and `:home` (`PanelQueryParameters.names`, FlowStore);
  any other parameter fails the panel. A statement naming neither `:from` nor `:to` shows "No time range"
  (`TimeRangeMarker`).
- Homes (ADR 0041 §7, D-160): `:home` is the open dashboard's `homeID` (`PanelRunner.setHome`, the editor preview
  too), `NULL` on an All-homes one. The list asks the store for `homes()`, reads the window's selection
  (`windowHome`, set by `AppModel.dashboardListModel()`; the store's `selectedHome()` without a window) and lists
  `list(home:)` (that home's plus All homes) only while more than one present home exists (`showsHomes`); with one
  home everything behaves as before. A new dashboard defaults to the selected home (Add sheet's Home popup); the row
  menu's Home submenu moves one (`DashboardListModel.setHome`, through the open document's `setHome`, no undo
  entry, kept by undo); an import's Home row (`ImportSheet`, the same `DashboardHomePicker`) defaults to
  `importHome(for:)` of the document's `home_scope` (the selected home for `"home"`, else All homes) and a choice
  wins (`importDashboard(_:replacing:scope:home:)`). `AppModel.reconcileHomeScope()` calls
  `homeSelectionChanged()` whenever the shown home changes.

## Where things live

| Path | What |
|---|---|
| `DashboardsView`, `DashboardToolbar`, `DashboardListView` + `DashboardListGrid` | Section shell, toolbar (Refresh, time range, Add panel: `DashboardToolbar.Item`), list page on `SectionGrid` |
| `DashboardModel`, `DashboardListModel`, `DashboardStore` | Open dashboard (owns `PanelRunner`, `activate` / `deactivate`, `setTimeRange`); list; store seam over `AppRuntime` |
| `DashboardDocument` | Edits, undo, save; `onPanelsChange`; `setTimeRange` (no undo entry) |
| `TimeRange.swift`, `TimeRangePicker`, `CustomRangeSheet` | Pure titles, `interval(now:)`, `parameters(now:)`, `TimeBucket` ladder, `TimeRangeMarker`; picker; Custom… with `DateTimeField`s |
| `Grid/` | `DashboardGridView`, `GridGeometry` (pure), drag and resize handles |
| `Panels/` | `PanelRunner`, `PanelBucketLadder`, `PanelData` (shaping), `PanelCardView`, chart and table panels, `HoverIndex`, `ChartHover`, `ChartLegend`, `PanelText`, `DashboardProbe` (DEBUG) |
| `Editor/` | `PanelEditorSheet`, `PanelEditorModel`, `PanelPreviewPane`, `PanelOptionsForm`, `TimeRangeHelper` (`TimeRangeInsert`, `TimeRangePlacement`) |

## Running panels

- `PanelRunner.Query` takes `(Panel, PanelQueryParameters, Duration)` (the deadline left in the refresh's budget);
  the runner computes the parameters from its `now` at each run, so a preset moves. Live panels go through
  `PanelRunner.runPanel` to `UserTables.query(sql:parameters:deadline:)`, the one panel query path
  (`AppRuntime.runPanelQuery` was removed). Build query closures in a `nonisolated static` function: one formed in a
  main-actor context asserts when the runner calls it off the main actor (see `emptyQuery`).
- Every run (card and editor preview, `DashboardModel.previewQuery`) goes through `PanelBucketLadder.run`: a truncated
  result of a statement naming `:bucket_seconds` re-runs one `TimeBucket.ladder` rung up (at most
  `TimeBucket.extraRungs`) inside `Dashboard.panelDeadline`, on the runner's injected clock. The answer is a
  `PanelQueryRun` (result, bound bucket, the span's bucket). The runner remembers the coarser rung per panel
  (`rungs`, guarded by `rungEpochs` so a run older than a reset cannot store one) and forgets it on a range, SQL or
  options change; the card reads `coarserBucket(for:)` for the "2-h buckets" footer line.
- Device-log panels re-run at most once per `PanelRunner.signalCoalesceWindow` (=
  `Motion.dashboardDeviceLogRefresh`, 10 s), at the window's end; Refresh, a range change, a save and opening a
  dashboard never wait for it. Panels reading the run views (`PanelRunner.flowRunTables`: `builtin_flow_runs`,
  `builtin_flows`, `runs`, `flows`) re-run on `DashboardRefreshSignal.flowRuns` (one per finished run) in the same
  window; the window collects the tables its signals changed (`pendingSignalTables`), so a flush and a finished run
  in one window re-run each panel once (`PanelRunRefreshTests`).
- Samples: `Dashboard.humidityPanels` (the "Add humidity panels" button, D-63: it depends on the user's data) and
  the "Automation health" dashboard (`Dashboard.automationHealth`, five panels over the run views, D-124), seeded
  once per database by `DashboardStore.seedAutomationHealth()`, which `DashboardListModel.load()` calls once per
  model after the Home seed. The runtime store keeps the flag in the database setting
  `dashboards.seeded.automation_health` (`SettingsKey.automationHealthSeeded`); it never overwrites a dashboard
  with the slug and never recreates a deleted one. After the seed it is an ordinary dashboard (no read-only kind).
  `InMemoryDashboardStore` starts with the flag set; pass `automationHealthSeeded: false` to test the seed.
- `PanelEditorModel` takes a `Preview` returning a `PanelQueryRun`; its plain-`QueryResult` initialiser (tests,
  previews) wins for closure literals (`@_disfavoredOverload`).
- The runner follows the document through `DashboardDocument.onPanelsChange` (commits, undo, redo), not view
  `.onChange`, so undo re-runs restored panels and tests need no view. It runs only between
  `DashboardModel.activate()` and `deactivate()`.
- The range is document state, not an edit: `DashboardDocument.setTimeRange` saves at once with no undo entry and
  `restore` keeps the current range over an undo snapshot's.

## Performance rules (dash-perf, 2026-11-14; numbers in PLAN "Follow-ups from dash-perf")

Keep these, or the dashboard lags while idle:

1. The line chart's marks live in `LineChartPlot` (`Equatable`, never reads the hover); the guide, dots and callout
   are `LineHoverLayer` in the chart overlay, placed with the `ChartProxy` (`LineHoverModel` holds the entry).
2. `PanelBody` mounts `LineChartPanel`, `BarChartPanel` and `TablePanel` with `.equatable()`, so a refresh with the
   same rows redraws no chart.
3. Each panel is its own observable `PanelSlot`; a card reads only its own. Never put per-panel state back in one
   observed dictionary. Grid cells sit in an `Equatable` slot keyed on panel and selection: a card reads live
   state through observation in its own body, never through values captured in the cell closure.
4. Results are shaped by a `@concurrent` function inside the run, off the main actor.
5. `TableOrderCache` keeps the table panel's order; `PanelEditorModel.previewContent` keeps the shaped preview per
   result and options, so typing SQL re-shapes nothing.
6. The footer age is a `TimelineView` inside `PanelFooter` only.

## Hover and legend (D-120)

`PanelData.Line.hoverIndex` / `Bar.hoverIndex` (`Panels/HoverIndex.swift`) are built in the shaping initializers,
once per result; a pointer move only looks up (`nearest(to:)`, `entry(at:)`) and writes hover state
(`LineHoverModel`, the bar's `@State`) only when the entry changes. The pointer arrives through `ChartHoverSurface`
(a clear `chartOverlay` with `onContinuousHover`, no AppKit). Callout content is the pure `ChartCallout`; its side
comes from the pointer's half of the plot (`ChartCallout.side`) and the line callout stays inside the plot
(`ChartCallout.calloutX` / `Placement`; the bar callout is a Charts annotation with `.fit(to: .plot)`). Hidden series
are view state (`ChartLegend.visible`), never written into `PanelData`; `chartForegroundStyleScale` keeps every
series in its domain so colours do not shift.

## How to extend

- **A panel option**: FlowEngine `Dashboard/Panel.swift` (`StatOptions`, `BarOptions`, `LineOptions`), FlowFormat's
  `DashboardValidator`, then
  `Editor/PanelOptionsForm`, the shaping in `PanelData`, and a test in `PanelDataTests` / `PanelEditorModelTests`.
- **A visualization**: a new `Panels/<Kind>Panel` mounted `.equatable()` from `PanelBody`, a D-row first (ADR 0031).
- **A time range preset**: FlowFormat `DashboardTimeRange.Preset`, its `title` here, D-119 and DESIGN §14.10.

## Tests

```sh
cd Packages/FlowUI && swift test --filter "Dashboard|Panel|Chart|TimeRange|Grid"
DASH_PERF_PRINT=1 swift test --filter DashboardPerf     # prints the measurements
```

`DashboardInvalidationTests` (hosted, inside the serialized `SectionGridInvalidationTests`) counts bodies through
`DashboardProbe` over the eight-panel `DashboardPerfFixture`; keep its bounds. `ChartLegendProbe` counts drawn
legends. The `ChartProxy` step cannot be driven in a hosted test, so `ChartHoverTests` start from the x.
`PanelBucketLadderTests` and `PanelRefreshWindowTests` pin the ladder and the 10 s window on an injected clock
(`PanelTestClock`).
`TimeRangeTests` and `TimeRangeModelTests` are CI date suites (`DATE_SUITES` in `.github/workflows/ci.yml`).

## Gotchas

- The grid resize corner shows the column cursor: the bridge has no diagonal cursor (`GridResizeCursor`).
- `DashboardModel` keeps its own SQL autocomplete schema builder, duplicating `DataModel.rebuildSchema()` (PLAN).
- Open owner items: per-series vs per-chart point cap, bar redraw per hovered category, `created_at` index (PLAN
  "Follow-ups from dash-perf").
