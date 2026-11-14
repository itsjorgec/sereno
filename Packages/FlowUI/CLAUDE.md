# FlowUI

Everything the user sees: the app shell, sidebar, inspector, runs drawer, Devices, Data, Credentials, Settings,
import sheet, command palette, template editor and the UIKit canvas. It reads and commands the runtime only through
`AppRuntime` (FlowServices) and the `HostServices` seam. It must never import HomeKit, `HomeKitAdapter`, AppKit
(outside one guarded clipboard fallback) or ServiceManagement, and views never see GRDB or `URLSession`.
The canvas has its own guide in `Sources/FlowUI/Canvas/CLAUDE.md`. Repo-wide rules: see the root `CLAUDE.md`.

## Layering

- Depends on every other package except `HomeKitAdapter`: `FlowEngine`, `FlowFormat`, `FlowStore`, `DeviceKit`,
  `FlowServices`, plus `SimulatedBackend` for previews (`Package.swift`). ADR 0016, ADR 0027 §3.
- UIKit code sits under `#if canImport(UIKit)` so `swift build` on macOS still compiles. SwiftUI-only and logic
  files stay UIKit-free. `scripts/check-imports.sh` allows `SwiftUI`/`UIKit`/`AppKit` only in FlowUI and `App/`.
- macOS-only calls (login item, Dock icon, status item, power assertion, resize cursors) go through
  `HostServices` (`App/HostServices.swift`); the App implements them (ADR 0028 §1). Previews use `NoHostServices`.

## Map

All under `Sources/FlowUI/`.

| Folder | Responsibility | Key types |
|---|---|---|
| `App/` | Root state, editor document, undo, clipboard, Back / Forward | `AppModel`, `AppModel+Navigation`, `NavigationHistory`, `EditorDocument`, `UndoStack`, `HostServices` |
| `Shell/` | Window layout, toolbar, sidebar, panes | `AppShellView`, `SidebarView`, `ResizeHandle` |
| `Inspector/` | Generated config forms, footer, test; `InspectorData` is the Home as the form sees it (devices, live `feed` while a picker is open, `knownNames` for devices that left) | `ActionSchemas`, `FieldSchema`, `InspectorFieldRow`, `InspectorData` (`isHomeLoaded`, `InspectorNowFeed`), `DeviceEventValueStyle` |
| `Controls/` | Shared controls and field kinds. `Fields/` holds the device configuration: `DeviceFieldDisplay` (closed Device field and its state line), `DevicePickerPopover` + `DevicePickerModel` (listing and highlight state), `DevicePickerRows`, `DevicePickerHighlight`, `DevicePickerReadingFit` and `DevicePickerKeys` (the pure key rules: Space, the "Other accessories" header stop, ← / →), `CapabilityListing` + `CapabilityPickerPopover` (capability list), `CapabilityNowLine`, `CapabilityValueField` + `SetToControls` ("Set to"), `DeviceConditionField` + `Controls/DeviceConditionWording` ("Fires when", also the canvas wording), `CapabilityChoice` (the one rule for a capability pick and a device pick: what resets, what is cleared, what is kept), and the app's own date-time picker (D-121): `DateTimeField` (+ the pure `DateTimeFieldText` format / parse), `CalendarPopover` (+ `CalendarDayCell`, `CalendarTimeField`, DEBUG `CalendarProbe`) and the pure `CalendarMonth` / `CalendarTime`. `SectionGrid/` is the section tables' own table (`SectionGrid`, `SectionGridColumn`, `SectionGridRow`, `SectionGridHeader`, `SectionGridWidths`, `SectionGridKeys`, `SectionGridFocus`, `SectionGridProbe` for DEBUG counts, `SectionTableHeaderMenu`). `TableFilter/` is the Filter button, editor, chips and matcher (D-103) and the header menu (D-106): `TableHeaderMenuButton`, `TableHeaderMenu`, `TableHeaderMenuState` (the pure staging model), `TableHeaderMenuPlacement`, `TableValueList` (`TableValueLister`, `TableRowValues`), `TableValueSelection`, `TableDayInput`. Pure parts are UIKit-free and tested directly | `FieldKind`, `Buttons`, `Chips`, `Toast` |
| `Template/` | `{{ }}` editor, pills, autocomplete | `TemplateEditor`, `AutocompleteModel`, `PillSegmenter` |
| `Palette/` | Command palette, menu model, keymap | `MenuCommand`, `ShellMenuBindings`, `KeyboardMap` |
| `Runs/` | Runs drawer | `RunsDrawerView`, `RunsModel`, `RunStepsPane` |
| `Dashboards/` | Dashboards section (D-63 (superseded by D-72), D-64–D-68, D-72, D-73, D-119, ADR 0031): shell, `Grid/`, `Panels/` (the only `import Charts`), `Editor/`; the time range (D-119): `TimeRange.swift` (pure: titles, `interval(now:)`, `parameters(now:)`, `TimeBucket`, `TimeRangeMarker`), `TimeRangePicker`, `CustomRangeSheet` (From / To are `DateTimeField`s, D-121), `Editor/TimeRangeHelper.swift` (`TimeRangeInsert`: `place` reads the statement through `SQLOutline`, `TimeRangePlacement`, the editor's Time range row) | `DashboardModel` (owns `PanelRunner`, `activate`/`deactivate`, `setTimeRange`), `DashboardListModel`, `DashboardListView`, `NewDashboardSheet`, `DashboardDocument`, `DashboardGridView`, `PanelCardView`, `PanelEditorSheet` |
| `Devices/`, `Data/`, `Credentials/` | Section views and models | `DevicesModel`, `DataModel`, `CredentialsModel`; `Data/BuiltInTable.swift` + `DataModel.isBuiltIn` are the one switch for the read-only Built-in group (D-57) |
| `Devices/` in detail | The readings table (`DevicesTable`, `DeviceReadings`, `DeviceTableListing`); the device page that replaces the table when a device opens (`DevicePageView`, `DevicePage` = sections, Used in Flows, previous/next order and the row menu as pure code, `DevicePageSide`; routing in `DevicesModel+Page`, device-log reads in `DevicesModel+Log`); `DeviceLogExclusionSheet`; `LatestWinsWriter` (live sliders, D-96) | `DevicesModel`, `DevicePageLayout`, `DeviceUsage`, `LatestWinsWriter` |
| `Data/` opened from elsewhere | `DataModel+Open`: `DataOpenRequest` (carried by `AppModel.pendingDataOpen`) opens a table with `DataFilterPreset`s set and chips in product words; the filters are ordinary removable `RowFilter`s ("View history in Data" uses the hidden `device_id` column) | `DataOpenRequest`, `DataFilterPreset` |
| `Import/` | Import plan and mapping sheet; ⌘V on the Flows list with no Flow open sends a whole `sereno.flow` document on the clipboard through the same sheet (`AppModel.pasteFlow()` → `pendingPaste`, `ImportPlan.isFlowDocument`; the key lives in `ShellKeyCommands`, D-122) | `ImportPlan`, `ImportModel`, `ImportSheet` |
| `Settings/` | Settings panes | `SettingsView`, `SettingsPane`, `SettingsModel` (`DeviceLogForm` = the four `device_log.*` keys) |
| `JSON/` | JSON viewer and editor | `JSONViewer`, `JSONEditor` |
| `Theme/` | Tokens and theme preference | `DesignTokens`, `ThemePreference` |
| `Canvas/` | UIKit canvas, see its own guide | `CanvasView`, `CanvasHost`, `LayerTreeRenderer` |

## Invariants

- Legacy `custom(<UUID>)` capabilities (ADR 0034 §7): `InspectorFieldCoding.resolvedLegacyCapability` /
  `resolvingLegacyCapability` / `storingResolvedCapability` show the capability the characteristic became and store
  the user's edit back; `InspectorFieldRow` keeps `storedConfig` (what is saved) apart from the resolved `config`
  (what the form shows). `EditorDocument.adoptRewrittenCapabilities(from:)` takes the store's one-time rename into
  the open Flow with no undo entry (undo and redo snapshots are updated too); `AppModel.reloadChanged(_:)` feeds it
  from `RuntimeEvent.flowsChangedInStore`; `RunsModel` ignores that event.
- UI state is `@MainActor`; `AppModel` is `@MainActor @Observable`. `EditorDocument` owns one `Flow` value and is
  the only writer: undo, validation, 1 s autosave and trigger re-registration all hang off it (ADR 0027 §2).
  Add edits there, never in a view. No `@unchecked Sendable` or `nonisolated(unsafe)` (none exist today).
- The engine is the only validator: forms edit raw `[String: JSONValue]` config and show `ActionConfigs.issues`.
- Tokens only: colours, sizes, radii, motion come from `DesignTokens` (`Typography`, `Spacing`, `Radius`, `Metrics`,
  `Motion`, `Colors`, `Shadows`; `Theme/DesignTokens.swift`). Colours are colorsets in `Resources/Colors.xcassets`
  with light and dark values, mirrored in DESIGN §2. No literal `Color(...)`, hex or magic point sizes in views.
- Every view has a `#Preview` that compiles; use `ControlPreviewPair` for light and dark side by side.
- Secrets: credential values are write-only in the UI, never rendered, logged, copied or exported (ADR 0019).
  Exports show names only; the redactor runs in FlowServices before `AppModel.pendingExport` is set.
- Files move only through `.fileExporter` / `.fileImporter` / drop with security scope (ADR 0018, ADR 0029 §4).
- UI rules live in `docs/DECISIONS.md` as `D-NN` rows (spec in `docs/DESIGN.md`). Check the table before changing
  layout, labels or shortcuts; tests such as `FormChecklistTests` enforce some of them.

## How to extend

**Add a Settings pane.** Add a case, `title` and `symbol` to `SettingsPane` (`Settings/SettingsPane.swift`), a pane
view `Settings/<Name>Pane.swift`, and a `case` in `SettingsView.paneBody`. Put state in `SettingsModel`. Deep links
use `model.settingsPane` (`SettingsPane.init(deepLink:)`).

**Add an inspector field kind.** Add the case to `FieldKind` (`Controls/FieldKind.swift`), its control under
`Controls/Fields/`, its mapping in `InspectorFieldRow`, and the stored-value coding in `InspectorFieldCoding` if it
is not plain. Describe fields per action in `ActionSchemas.table`; a missing type fails `ActionSchemasTests`.
Follow the D-47 form checklist (sentence-case labels, help line, example placeholders).

**Add a menu command.** Add a `MenuCommand` case with `title` and `shortcut`, list it in `MenuModel`, bind it in
`ShellMenuBindings.make(model:)`, add the row to `KeyboardMap` and DESIGN §7. The App's `MenuBar` builds the
`UIMenu` from `MenuModel`; canvas-routed commands use `.canvas(tag)` routing.

**Add a D-NN rule.** Append the next row to `docs/DECISIONS.md` (status `Proposed`), write the rule in the DESIGN
section it names, add the PLAN task row, and implement. Never edit a row to reverse it: add a new row and mark the
old one `Superseded by D-NN`.

## Testing / running

```sh
cd Packages/FlowUI && swift test --parallel     # macOS, no app, no Catalyst
swiftformat . --config .swiftformat && swiftlint --strict
scripts/build-app.sh --no-sign                  # compiles the UIKit and SwiftUI views
```

`swift test` covers everything UIKit-free (`EditorDocument`, schemas, menu model, canvas math) against an in-memory
`AppRuntime` on `SimulatedBackend`. Views and the UIKit canvas are checked by the Catalyst build, previews and a
hands-on pass. Launch rules for the real app are in `App/CLAUDE.md`.

## Gotchas

- A `.sheet` on Catalyst opens page-sized unless its content sets `.presentationSizing(.fitted)` (or an explicit
  frame); every sheet does.
- The Devices table stays in the view hierarchy, hidden, while a device page is open, so sort, filters and scroll
  survive; its selection binding ignores writes while a page is open. The page registers ⎋, ⇧⌘[ and ⇧⌘] only while no
  sheet or the exclusion confirmation is up (a registered ⎋ would take the sheet's).
- Back / Forward (D-101): `AppModel+Navigation` derives `currentPlace` from the sections' own state and one
  `withObservationTracking` loop records it a turn later, so navigation code never touches `NavigationHistory`
  (pure, `App/NavigationHistory.swift`; the model side is
  `App/AppModel+Navigation.swift`). A new place type or a new way to open one only has to show up in
  `currentPlace` and `restore(_:)`; anything that sets a place across two turns records a stray entry, which is why
  the Data section takes a request with the synchronous `DataModel.begin(_:)`. `AppModel.devicesModel` and
  `dataModel` live for the window (sections keep their place) but are started and stopped per visit
  (`DevicesView` / `DataView` `.task` and `.onDisappear`), so `start()` must be safe after `stop()`;
  `isNavigationBlocked` lists what stands the arrows down (the ⌘K palette and help sheet, the HomeKit sheet,
  `pendingImport` and the import picker and export, and per section the Devices add-device / Flow draft / exclusion
  prompt, the Data sheet / import / export, the Dashboards sheet and panel editor, and
  `CredentialsModel.isPresentingSheet`), and a new sheet must be added there. A dialog a view holds in its own state
  (the Test action sheet, the Delete Flow confirmation, the Delete panel alert) must add
  `.blocksNavigation(while:)` (`Shell/NavigationBlocking.swift`, `AppModel.navigationBlocker`) or Back / Forward
  stay live under it. `restore()` writes the place it reached into the entry (`NavigationHistory.updateCurrent`); a
  shown place whose target is gone falls back without clearing Forward (`record(_:isAvailable:)`). Data reloads on
  return (`DataModel.reloadPage()` drops a late read by generation), a query-mode place keeps its SQL text and never
  runs it, and `DevicesModel.stop()` / `DataModel.stop()` close their sheets and prompts. ⌘[ / ⌘] are menu items
  (`MenuCommand.back` / `.forward`).
- The open device page and Devices follow `runtime.deviceLogFlushes()` (`DevicesModel.flushTask`, started in
  `start()`, cancelled in `stop()`) and re-read the log after each flush; do not add a second timer for it.
- `Metrics.detailPanelWidth` is no longer the device panel (there is none); popovers still use it as a width (the
  `capabilityColumn*` tokens are gone).
- `LatestWinsWriter` is for controls that write to a device (the device page); the inspector's "Set to" slider edits the
  Flow's stored value and commits on release. `send` returns an `Outcome` (`sent`, `failed`, `failedUnreported`) and is
  told whether it may report; `stopReporting()` (from `DevicesModel.stop()`) drops the waiting value of a drag not yet
  released but lets released values go out, unreported. A switch or choice is its own release: `DeviceControls` calls
  `release`, not `set`, for them. The 100 ms spacing is kept across bursts (`lastStarts`).
- Inspector: `CapabilityChoice` is the only place a capability or device pick becomes config edits (one `setConfig`, one
  undo step); `InspectorNowFeed` is the one live feed for "Now", the "Set to" mark and the "now" clause;
  `InspectorData.isHomeLoaded` (hub has answered: connected, reconnecting, access refused or failed connect;
  a refused connect reads `notAuthorized`, `DeviceHub.state(afterFailedConnect:reported:)`, so the permission sheet
  shows) gives the
  device picker its empty state; the rule is `Controls/Fields/HomeAnswer`, one rule shared with the canvas; `DeviceEventValueStyle` decides text or number for the trigger's value per step,
  capability and condition, never per keystroke.
- Device-log exclusion is global: the page's menu item asks first (`DeviceLogExclusionWording`) and the setting is shared
  with Settings › Advanced, which saves only the exclusions changed in its own pane.
- UIKit files compile to nothing under `swift test`; a green test run does not prove the Catalyst build. Run
  `scripts/build-app.sh --no-sign` before claiming UI work done.
- Section tables (D-102, D-106) are drawn by `Controls/SectionGrid/SectionGrid`, the app's own table in the look the
  system table had (`Metrics.TableLook`, `dataGridCellChrome`), so a header can host D-106's menu. A section passes its
  row values (`Identifiable & Equatable`, ordered by its pure listing function), `SectionGridColumn`s (id = the
  model's sort column = `TableFilterColumn.id`, min / ideal widths from `Theme/DesignTokens+TableColumns.swift`,
  `.numeric` for counts, a cell builder; `SectionGridText` reads `\.sectionGridRowIsSelected` for text on the accent),
  a `SectionGridSort` binding over the model's sort, a `Row.ID?` selection, `activation` (`.singleClick` opens like
  Devices, `.doubleClick` like Credentials; ↩ always opens), `context` (a value every cell depends on, such as the
  clock), `columnWidths` kept in the model, an optional closing `SectionGridGroup`, `rowMenu`, `emptyState` and
  `headerAccessory` (the D-106 contract). Rows are `Equatable` and skipped while their inputs are equal, so a cell
  must not capture state that changes without its row (put it in `context`, or read it from an `@Observable` model
  in the cell's own body, as `CredentialUsageCell` does). `SectionGridInvalidationTests` counts bodies over 500
  hosted rows; keep its bounds. All four section tables are on it: `Devices/DevicesTable` (`DevicesTable.headers`
  maps its columns), `Credentials/CredentialsTable`, `Data/DataOverviewView` + `DataOverviewGrid`,
  `Dashboards/DashboardListView` + `DashboardListGrid`. The header menu (D-106) is hosted outside the scroll view
  (`.tableHeaderMenuHost(_:)` in `Controls/TableFilter/`), so opening it redraws no row, and keyboard focus lives in
  `SectionGridFocus`, which takes focus back when a menu closes
  (`.tableHeaderMenuReturnsFocus`). Header-menu gotchas: the Data grid's key commands read
  `DataKeyCommands.areLive` (`Data/DataView.swift`), which looks at the menu center's open column, so never mirror
  the menu into `DataModel.isEditingText` (the old `HeaderMenuKeyGuard` is gone). Each presentation
  (`TableHeaderMenuCenter.Presentation`) has its own `.id`, so a menu opened over another starts from its own
  column's state. Header buttons register by count per column (`register` / `unregister`), because a rebuilt header
  registers before the old one leaves. A search field or an open menu holds `TextEntryFocus.shared` with
  `.holdsTextEntry(_:)` (`Shell/ShellKeyCommands.swift`) so the bare "?" stands down; the Filter editor, the picker
  searches and Settings fields do not hold it yet. `DataModel.valueList` answers `.empty` for a cancelled read and
  callers drop the answers of cancelled tasks; any other failure reads `DataModel.valueListFailure`. A capped
  scoped search refuses Apply (`TableValueSelection`). CI runs the date suites of FlowStore and FlowUI again under
  `TZ=America/Chicago` and `TZ=Pacific/Auckland` (`.github/workflows/ci.yml`): a new local-day test belongs in its
  `DATE_SUITES` list. Hosted count tests extend the one `.serialized` suite
  `SectionGridInvalidationTests` (the probe is global) and wait with `HostedSettle.wait`
  (`Tests/FlowUITests/Controls/SectionGridHarness.swift`) until redraws go quiet, never a fixed sleep. A disabled
  grid (`.disabled`) takes no focus, keys or clicks (the Devices table under a device page). The Data grid is
  separate (frozen column, type tags, ⇧-click sort, expandable
  cells). The grid and the table panel share `DataGridCellChrome`
  (`Data/DataGridLook.swift`) and `Metrics.TableLook`; query-result and panel sorting is `DataGridResultSort`.
  Filters (D-103): a new table declares its `TableFilterColumn`s and a value function (`TableFilterValue` per row and
  column), keeps `[RowFilter]` in its model and passes them to its listing, and puts `SectionTableFilters` in the
  header's filter slot and under it. `TableFilterMatcher` mirrors FlowStore's SQL (`UserTables.condition`);
  `TableFilterMatcherParityTests` pins it, so change both together.
- The Data grid stays cheap at 500 rows only while `DataGrid.body` reads nothing that changes per frame: rows are
  `Equatable` `DataGridRow`s keyed by table `id` that never read `DataModel` in their body (the row menu is its own
  view); the horizontal scroll and the hover live in `Data/DataGridLiveState.swift` (frozen cells and the two
  hovered rows read them); `reloadPage()` writes a property only when its value changed. `DataGridInvalidationTests`
  hosts the grid and counts bodies (`DataGridProbe`, DEBUG only); keep its bounds. Probes are global and views are
  shared across sections (the dashboard's table panel and the editor's Rows grid draw `DataGridCell`), so every
  hosted count test, `DataGridInvalidationTests` included (a nested suite), lives inside the serialized
  `SectionGridInvalidationTests`, resets its probe before it hosts, settles with `HostedSettle.wait`, closes its window
  in a `defer`, and counts only the step its name claims.
- `NavigationSplitView` is not used: D-19/D-28 need the hand-made 6 pt `ResizeHandle` (ADR 0027 §1).
- Resize cursors on Catalyst need the bridge; UIKit resets them on pointer move, so the handle re-sends on hover.
- ⌘F needs an open Flow and yields to the sidebar search when focused (D-05); ⌘K and ⌘⇧F work without one.
- Template fields always use the stacked label (D-48); JSON and rules rows too (D-15).
- HomeKit connects ~8 s after launch, so any view that snapshots `hub.devices()` must key its reload on the
  device count (`status.deviceCount`), as `InspectorView.reloadKey` does; otherwise a restored Flow shows every
  device as a raw id "not in this Home" (7c.7).
- Undo is snapshot-based and coalesces typing within 500 ms; do not add per-edit inverse commands.
- Dashboard time range (D-119): `PanelRunner.Query` takes `(Panel, PanelQueryParameters, Duration)` (the deadline
  left in the refresh's budget); the runner computes the parameters from its `now` at each run, so a preset moves.
  Every run (card and editor preview, `DashboardModel.previewQuery`) goes through `PanelBucketLadder.run`
  (`Panels/PanelBucketLadder.swift`, D-119 note 2026-11-14): a truncated result of a statement naming
  `:bucket_seconds` re-runs one `TimeBucket.ladder` rung up (at most `TimeBucket.extraRungs`) inside
  `Dashboard.panelDeadline`, measured on the runner's injected clock; the answer is a `PanelQueryRun` (result, bound
  bucket, the span's bucket). The runner remembers the coarser rung per panel (`rungs`, guarded by `rungEpochs` so a
  run older than a reset cannot store one) and forgets it on a range, SQL or options change; the card reads
  `coarserBucket(for:)` for the "2-h buckets" footer line. `PanelEditorModel` takes a `Preview` returning a
  `PanelQueryRun`; its plain-`QueryResult` initialiser (tests, previews) wins over it for closure literals
  (`@_disfavoredOverload`). Live panels query `UserTables.query(sql:parameters:
  deadline:)` through `PanelRunner.runPanel`, the one panel query path (`AppRuntime.runPanelQuery` was removed). Build query
  closures in a `nonisolated static` function: one formed in a main-actor context asserts when the runner calls it
  off the main actor (as `emptyQuery` notes). The range is document state, not an edit: `DashboardDocument.
  setTimeRange` saves at once with no undo entry and `restore` keeps the current range over an undo snapshot's.
- Dashboards: the `PanelRunner` follows the document through `DashboardDocument.onPanelsChange` (commits, undo and
  redo), not through view `.onChange`, so undo re-runs restored panels and tests need no view. It runs only between
  `DashboardModel.activate()` and `deactivate()` (the section's appear/disappear). Grid cells sit in an `Equatable`
  slot keyed on panel, selection and mode: a card must read live state (runner results) through observation inside
  its own body, never through values captured in the cell closure, or it will not update.
- Chart hover and legend (D-120): `PanelData.Line.hoverIndex` / `Bar.hoverIndex` (`Panels/HoverIndex.swift`) are
  built in the shaping initializers, once per result; a pointer move only looks up (`nearest(to:)` binary search,
  `entry(at:)` for text x) and writes the hover state (`LineHoverModel`, the bar's `@State`) only when the hovered
  entry changes. The pointer arrives
  through `ChartHoverSurface` (a clear `chartOverlay` layer with `onContinuousHover`, no AppKit); its `ChartProxy`
  step cannot be driven in a hosted test, so tests start from the x (`ChartHoverTests`). Callout content is the
  pure `ChartCallout`; the side is chosen from the pointer's half of the plot (`ChartCallout.side`) and the line
  callout is kept inside the plot by `ChartCallout.calloutX` / `ChartCallout.Placement` (the bar callout is still a
  Charts annotation with `.fit(to: .plot)`). Hidden series are view state
  (`ChartLegend.visible`), never written back into `PanelData`; `chartForegroundStyleScale` keeps every series in
  its domain so colours do not shift when one is hidden. `ChartLegendProbe` (DEBUG) counts drawn legends for the
  hosted test. Table panels and the editor Rows grid draw `PanelText.drawnRows` (`dashboard.tableRows`).
- Dashboard performance (dash-perf, 2026-11-14; numbers in PLAN "Follow-ups from dash-perf"). Keep these, or the
  dashboard lags while idle: (1) the line chart's marks live in `LineChartPlot` (`Equatable`, never reads the hover);
  the guide, dots and callout are `LineHoverLayer` in the chart overlay, placed with the `ChartProxy`
  (`LineHoverModel` holds the hovered entry). (2) `PanelBody` mounts `LineChartPanel`, `BarChartPanel` and
  `TablePanel` with `.equatable()` (equal on their data), so a refresh with the same rows, which device-log panels get
  up to once per 10 s window (`PanelRunner.signalCoalesceWindow` = `Motion.dashboardDeviceLogRefresh`, D-119 note
  2026-11-14; the run is at the window's end, user refreshes never wait for it), redraws no chart. (3) `PanelRunner` keeps each panel in its own observable `PanelSlot`: a card
  reads only its own panel; never put per-panel state back in one observed dictionary. (4) Results are shaped by a
  `@concurrent` function inside the run, off the main actor. (5) `TableOrderCache` keeps the table panel's order;
  `PanelEditorModel.previewContent` keeps the shaped preview per result and options. (6) The footer age is a
  `TimelineView` inside `PanelFooter` only. `DashboardInvalidationTests` (hosted, part of the serialized
  `SectionGridInvalidationTests` suite) counts bodies through `DashboardProbe` (DEBUG) over an eight-panel dashboard
  (`DashboardPerfFixture`); keep its bounds.
- Date-time picker (D-121): use `DateTimeField` for any date-and-time input, never SwiftUI's `DatePicker` (it pops the
  system calendar). All month and time arithmetic is `CalendarMonth` / `CalendarTime` with the calendar, locale and
  zone injected; tests pin them (DST, month ends, leap years, a Monday-first and a 24-hour locale in
  `CalendarMonthTests`). The popover moves its shown month only from its own `select(_:)`, never from an
  `onChange(of: selection)`, which can run after a later ‹ › and undo it. Its edits go to a draft the field writes
  back when the popover closes, unless ⎋ cancelled. An offscreen `NSHostingView` exposes no accessibility tree, so
  `CalendarHostedTests` read and press through `CalendarProbe` (DEBUG, one global: keep that suite `.serialized`).
- The tray shows the D-52 hover card (`Canvas/Tray/TrayHoverCard.swift`, schedule in `TrayHoverSchedule`); only
  the ⌘K Add Action rows still use a system `.help` tooltip.
- Inside a sheet or a hosted popover, a `ScrollView`/`LazyVStack` capped only by `maxHeight` measures as its
  padding and renders empty (SQL popover 2026-10-31, CSV sheet 2026-11-04). Give lists an explicit
  `.frame(height:)` computed from the item count (`SQLAutocompleteView.listHeight`, `CSVColumnsList.height`,
  `DataSheetLayout.previewHeight`); a sheet that must fit the window clamps with `WindowMetrics.windowHeight`.
- On Catalyst a focused SwiftUI `TextField` consumes the first ⎋ (it ends editing); `onKeyPress(.escape)` and
  `.cancelAction` only see the second. Never rely on either for a focused field: use `EscapeAwareTextField`
  (`onEscape`, two-way `focused: Binding<Bool>`, `bordered`, `isSecure`; palette, sidebar search, Flow rename) or
  `TextFieldControl` / `FieldTextInput` / `RoundedTextField` (the `.roundedBorder` look) / `SecretFieldInput`
  inside a container that sets `.escapeAction { cancel }` (sheet frames, picker and Data popovers). Such a field
  takes ↩ through its delegate, so a sheet with a default action also sets `.submitAction { confirm }` and its
  confirm ignores a second report of the same press (`guard canConfirm, !working`).
- Two branches that both append to `docs/DECISIONS.md` conflict at merge; the orchestrator resolves by keeping the
  newer row text and the new rows in number order.
- A `ScrollView` centres content smaller than its viewport; any grid or table in a two-axis scroll view uses
  `Controls/TopLeadingScrollView.swift` (Data grid, table panel, the editor preview's Rows grid). Equal-width
  `maxWidth: .infinity` segments under `.fixedSize()` each get the average label width and truncate the longest;
  size the control from its widest label (`VisualizationPicker` in `PanelEditorSheet.swift`, `PreviewModePicker` in
  `PanelPreviewPane.swift`).
- Temperatures on the device page are shown in the Mac's unit and written in °C: `SliderScale` converts and rounds
  the track inward to its display step. `SliderScale` (pure, `Controls/Fields/SliderScale.swift`) takes the device's
  `capabilityRanges` entry (D-115): bounds intersected with `valueKind`'s, a drag snapped to the step, ticks
  (`tickFractions`, `Metrics.SliderSteps`) for at most 20 steps, a temperature's display step from the device's °C step
  (`fahrenheitStep(forCelsiusStep:)`), and `stored(_:)` snapped into the device's range. A later change of control
  type should reuse it. `DevicesModel` verifies against the value `DeviceHub.write` returned
  (`LatestWinsWriter.Outcome.written`); a different number read back is `VerifyState.rounded` (D-114, tertiary text,
  not the warning colour) unless it equals the value before the write (`previousValues`,
  `VerifyTracker.finish(_:readBack:previous:)`), which stays `notVerified`.
  The inspector's "Set to" slider (`ValueSlider`) takes the same `SliderScale` when the step's devices report a
  range (`CapabilityValueModel+Range.swift`: `deviceRange` = one device's or `SliderScale.sharedRange`, narrowest
  bounds and coarsest step; `nil` for "Any device", a device without one or not in the Home, which keeps today's
  static slider, except that a temperature always gets a scale, so "Set to" is in the Mac's unit with or without a
  range, D-111 note 2026-11-09). With a scale the slider and its number field read in the display unit (a
  temperature without a device step: whole display units, the number to one decimal); the slider writes
  `stored(snap(_))`, a typed number only `inStoredUnit` (never snapped, so typing is not rewritten; `shownNumber`
  keeps what was typed). `SliderScale.format` is the one rounding for the Changed cell and the "Now" line of one
  device (settable capabilities only; readings keep one decimal). Tests pass `temperatureUnit:` explicitly
  (DeviceKit's global is Celsius until the app sets it).
- `CapabilityChoice.sharedType(of:)` narrows "Set to" words only when every chosen device has one type; with mixed
  types it offers the full list (so Off for `thermostat_mode`) and the executor refuses at run time.
  `DeviceConditionWording` intentionally does not narrow by device type: a trigger condition reads the same.

## Read next

ADR 0027 (shell, state, canvas seam), 0015 (canvas), 0016, 0028 §1, 0029 §1; `docs/DESIGN.md` §2 tokens, §7
keyboard map, §8 inspector, §12 components; `docs/DECISIONS.md`; PLAN "Open items surfaced in slice 6".
