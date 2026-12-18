# Controls

Shared SwiftUI controls used by every section: buttons, chips, popups, text fields, the device and capability
fields of the inspector (`Fields/`), the app's own date-time picker, the section tables' grid (`SectionGrid/`) and
the Filter button and header menus (`TableFilter/`). Package rules (tokens, `#Preview`, hosted tests, Escape-aware
fields, sheets): see `Packages/FlowUI/CLAUDE.md`. Pure parts are UIKit-free and tested directly.

## Rules that bind changes here

- D-102 one table look everywhere, D-103 Filter, D-106 header menus (Excel-style), D-107 / D-108 (Proposed: click
  to open, local days), D-121 date-time picker, D-109 to D-115 capability set v2 in the fields (ADR 0034),
  D-47 form checklist, D-48 stacked template labels.
- `TableFilterMatcher` mirrors FlowStore's SQL (`UserTables.condition`, `RowListSQL.dateCondition`); change both
  together (`TableFilterMatcherParityTests`). A day is the user's local day (FlowStore `CLAUDE.md`).
- Use `DateTimeField` for any date-and-time input, never SwiftUI's `DatePicker` (it pops the system calendar).

## Where things live

| Path | What |
|---|---|
| top level | `FieldKind`, `Buttons` (with `CopyButton` and `CopyConfirmation`: the label turns into a `success` check and "Copied" for `DesignTokens.Motion.copyConfirmation`, never a toast, D-129; menu rows keep `ToastCenter`), `Chips`, `PopupButton`, `SegmentedControl`, `Toast`, `SectionListHeader` (D-78), `TopLeadingScrollView`, `DeviceConditionWording` ("Fires when", also the canvas wording), `SecretClipboard` (a secret on the clipboard: local only, two-minute expiry, concealed and transient markers, cleared after two minutes only while it still holds our item; `SecretPasteboard` is the seam tests fake; ADR 0047) |
| `Fields/` device configuration | `DeviceFieldDisplay`, `DevicePickerPopover` + `DevicePickerModel`, `DevicePickerRows`, `DevicePickerHighlight`, `DevicePickerReadingFit`, `DevicePickerKeys` (pure key rules: Space, the "Other accessories" stop, ← / →), `HomeAnswer` (the Home-loaded rule shared with the canvas) |
| `Fields/` capabilities | `CapabilityListing` + `CapabilityPickerPopover`, `CapabilityNowLine`, `CapabilityValueField` + `SetToControls` ("Set to"), `CapabilityValueModel+Range`, `SliderScale`, `DeviceConditionField`, `CapabilityChoice` |
| `Fields/` text | `EscapeAwareTextField`, `RoundedTextField`, `FieldTextInput`; `BasicFields.swift`, `PickerFields.swift` (the plain field controls) |
| `Fields/` date and time (D-121) | `DateTimeField` (+ pure `DateTimeFieldText`), `CalendarPopover` (+ `CalendarDayCell`, `CalendarTimeField`, DEBUG `CalendarProbe`), pure `CalendarMonth` / `CalendarTime` |
| `SectionGrid/` | `SectionGrid`, `SectionGridColumn`, `SectionGridRow`, `SectionGridExpansion` (+ `SectionGridDetail`), `SectionGridHeader`, `SectionGridWidths`, `SectionGridKeys`, `SectionGridFocus`, `SectionGridProbe` (DEBUG), `SectionTableHeaderMenu` |
| `Menu/` | `AppMenu` (D-106, D-123): `appMenuSurface()` (the header and panel menus' surface) and `appMenuHost()` (a self-owned `TableHeaderMenuCenter` host for a menu that is not a column's) |
| `TableFilter/` | `TableFilterBar`, `TableFilterEditor`, `TableFilterColumn`, `TableFilterMatcher`; header menu `TableHeaderMenuButton`, `TableHeaderMenu`, `TableHeaderMenuState` (pure staging), `TableHeaderMenuPlacement`, `TableValueList`, `TableValueSelection`, `TableDayInput`; `QuickFilter` (D-141) |

## SectionGrid (D-102, D-106)

The app's own table in the look the system table had (`Metrics.TableLook`, `dataGridCellChrome`), so a header can
host the D-106 menu. A section passes: row values (`Identifiable & Equatable`, ordered by its pure listing function);
`SectionGridColumn`s (id = the model's sort column = `TableFilterColumn.id`, min / ideal widths from
`Theme/DesignTokens+TableColumns.swift`, `.numeric` for counts, a cell builder; `SectionGridText` reads
`\.sectionGridRowIsSelected`); a `SectionGridSort` binding; a `Row.ID?` selection; `activation` (`.singleClick` like
Devices, `.doubleClick` like Credentials; ↩ always opens); `context` (a value every cell depends on, such as the
clock); `columnWidths` kept in the model; an optional `SectionGridGroup`; `rowMenu`, `emptyState`, `headerAccessory`.

- Rows are `Equatable` and skipped while their inputs are equal: a cell must not capture state that changes without
  its row. Put it in `context`, or read it from an `@Observable` model in the cell's own body (`CredentialUsageCell`).
- Users: `Devices/DevicesTable` (`DevicesTable.headers`), `Credentials/CredentialsTable`, `Data/DataOverviewView` +
  `DataOverviewGrid`, `Dashboards/DashboardListView` + `DashboardListGrid`. The Data grid is separate (`Data/`).
- A disabled grid (`.disabled`) takes no focus, keys or clicks (the Devices table under a device page).
- Per-row expansion (D-135, `SectionGridExpansion.swift`): pass `expansion:` (a `Set<Row.ID>` binding the model
  owns, a `SectionGridDetail` per row, the spoken name and count, the nested row's open) and every row gets a chevron
  and opens to a nested plain-text table whose rows are stops (`SectionGridStop.detail`; → / ← open and close, ← on a
  nested row returns to its row, Space unchanged); the selection binding keeps the row's id while a nested row is
  selected. First user: Settings › Custom capabilities.

## Filters and header menus (D-103, D-106)

- A new table declares its `TableFilterColumn`s and a value function (`TableFilterValue` per row and column), keeps
  `[RowFilter]` in its model, passes them to its listing, and puts `SectionTableFilters` in the header's filter slot.
- Quick filter (D-141): pass `quickFilter: SectionGridQuickFilter(columns:value:filters:)` (the same columns, value
  function and `[RowFilter]` binding) and every filterable cell's context menu leads with "Filter for …" / "Exclude …"
  above a divider. The rules are pure in `TableFilter/QuickFilter.swift` (`QuickFilterTests`). The menu is attached per
  cell and drawn by `SectionGridCellMenu`, its own view, which reads the filters; a row never does.
- The header menu is hosted outside the scroll view (`.tableHeaderMenuHost(_:)`), so opening it redraws no row;
  keyboard focus lives in `SectionGridFocus`, which takes focus back when a menu closes
  (`.tableHeaderMenuReturnsFocus`). Each presentation (`TableHeaderMenuCenter.Presentation`) has its own `.id`, so a
  menu opened over another starts from its own column's state. Header buttons register by count per column
  (`register` / `unregister`): a rebuilt header registers before the old one leaves.
- The Data grid's key commands read `DataKeyCommands.areLive`, which looks at the menu center's open column; never
  mirror the menu into `DataModel.isEditingText`.
- A search field or an open menu holds `TextEntryFocus.shared` with `.holdsTextEntry(_:)`
  (`Shell/ShellKeyCommands.swift`) so the bare "?" stands down; the Filter editor, picker searches and Settings
  fields do not hold it yet.
- `DataModel.valueList` answers `.empty` for a cancelled read and callers drop cancelled tasks' answers; any other
  failure reads `DataModel.valueListFailure`. A capped scoped search refuses Apply (`TableValueSelection`).

## Fields

- `CapabilityChoice` is the only place a capability or device pick becomes config edits (one `setConfig`, one undo
  step). `CapabilityChoice.sharedType(of:)` narrows "Set to" words only when every chosen device has one type; mixed
  types get the full list and the executor refuses at run time. `DeviceConditionWording` never narrows by type.
- `SliderScale` (pure) takes the device's `capabilityRanges` entry (D-115): bounds intersected with `valueKind`'s, a
  drag snapped to the step, ticks (`tickFractions`, `Metrics.SliderSteps`) for at most 20 steps, a temperature's
  display step from the device's °C step (`fahrenheitStep(forCelsiusStep:)`), `stored(_:)` snapped into range.
  Temperatures show in the Mac's unit and are written in °C. `SliderScale.format` is the one rounding for the Changed
  cell and the "Now" line of one device (settable capabilities only; readings keep one decimal).
- The inspector's "Set to" slider (`ValueSlider`) uses `SliderScale` when the step's devices report a range
  (`CapabilityValueModel+Range.swift`: `deviceRange` = one device's or `SliderScale.sharedRange`, narrowest bounds
  and coarsest step; `nil` for "Any device" or a device without one, except that a temperature always gets a scale,
  D-111 note 2026-11-09). The slider writes `stored(snap(_))`; a typed number only `inStoredUnit` (never snapped;
  `shownNumber` keeps what was typed). Tests pass `temperatureUnit:` explicitly (DeviceKit's global is Celsius).

## Date-time picker (D-121)

All month and time arithmetic is `CalendarMonth` / `CalendarTime` with calendar, locale and zone injected; tests pin
DST, month ends, leap years, a Monday-first and a 24-hour locale (`CalendarMonthTests`). The popover moves its shown
month only from its own `select(_:)`, never from an `onChange(of: selection)` (which can run after a later ‹ › and
undo it). Edits go to a draft the field writes back when the popover closes, unless ⎋ cancelled. An offscreen
`NSHostingView` exposes no accessibility tree, so `CalendarHostedTests` read and press through `CalendarProbe`
(one global: keep that suite `.serialized`).

## Tests

```sh
cd Packages/FlowUI && swift test --filter "SectionGrid|TableFilter|TableHeaderMenu|SectionHeaderMenu"
cd Packages/FlowUI && swift test --filter "DevicePicker|Calendar|DateTimeField|SetTo|Capability"
```

`SectionGridInvalidationTests` counts bodies over 500 hosted rows; keep its bounds. Hosted count tests extend that
one `.serialized` suite (probes are global), reset
their probe, wait with `HostedSettle.wait` (`Tests/FlowUITests/Controls/SectionGridHarness.swift`) until redraws go
quiet, never a fixed sleep, close their window in a `defer`, and count only the step their name claims. A new
local-day or calendar test belongs in `DATE_SUITES` (`.github/workflows/ci.yml`), which CI runs again under
`TZ=America/Chicago` and `TZ=Pacific/Auckland`.

## Gotchas

- Not in SectionGrid yet: type-to-select, multi-select, column reorder, grey inactive selection (PLAN open items).
