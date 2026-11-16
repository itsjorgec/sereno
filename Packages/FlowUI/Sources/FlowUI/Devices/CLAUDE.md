# Devices

The Devices section: the readings table of every HomeKit accessory, the device page that replaces it when a device
opens (live controls, readings, Used in Flows, the device event log), Add device and Create Flow from a device. It
is the one place in the app that writes to a real device on the user's command. Package rules: see
`Packages/FlowUI/CLAUDE.md`; the device model, capabilities and write rules are DeviceKit's
(`Packages/DeviceKit/CLAUDE.md`), and FlowUI keeps no copy of them.

## Rules that bind changes here

- DESIGN §10 (Devices), §11.9; mockup `mockups/05-device-capabilities.html` ("Chosen design").
- D-36 Add device, D-78 header, D-79 chips, D-80 to D-86 table and page, D-96 live sliders, D-97 global
  exclusion, D-98 View history in Data, D-99 previous / next, D-102 / D-104 table and Filter, D-109 to D-115
  capability set v2 (ADR 0034): read-only per device (D-113), rounded write (D-114), device ranges (D-115); D-132
  where a custom capability's alias shows (ADR 0037).
- A write happens only from an explicit user action on the device page. Writable words and subsets come from
  DeviceKit (`Capability.writableValues(on:)`, `Device.canWrite(_:)`); the model refuses a read-only control or a
  report-only word, not only the view (D-113).
- Temperatures show in the Mac's unit and are written in °C (`SliderScale`, `Controls/CLAUDE.md`).

## Where things live

| Path | What |
|---|---|
| `DevicesView`, `DevicesHeaderControls`, `DeviceSheets` | Section shell, header (search, Filter, "N unreachable"), Add device and Create Flow overlays |
| `DevicesModel` (+ `Listing`, `Page`, `Log`) | Devices kept live from `DeviceHub.events()`; listing; page routing and order; device-log reads |
| `DevicesTable`, `DeviceTableCells`, `DeviceTableListing`, `DeviceReadings`, `DeviceReadingViews`, `DeviceReadingSort` | The table on `SectionGrid` (pure listing, readings and sort) |
| `DevicePageView`, `DevicePage`, `DevicePageSide`, `DeviceControls` | The page; its pure sections, Used in Flows, previous / next and row menu; one capability row |
| `LatestWinsWriter`, `DeviceVerification` | Coalesced writes of continuous controls (D-96); the Verifying… state machine |
| `DeviceLogExclusionSheet`, `DeviceLabels`, `HomeKitHealthSummary` | Exclusion confirmation; names, glyphs and value text; health pill |
| `AppModel+DeviceFlows`, `DeviceFlowDraft` | Create Flow from this device; View history in Data |

## Invariants

- The table stays in the view hierarchy, hidden and `.disabled`, while a page is open, so sort, filters and scroll
  survive; its selection binding ignores writes while a page is open. The page registers ⎋, ⇧⌘[ and ⇧⌘] only while
  no sheet or the exclusion confirmation is up (a registered ⎋ would take the sheet's).
- `AppModel.devicesModel` lives for the window and is started and stopped per visit (`DevicesView` `.task` /
  `.onDisappear`): `start()` must be safe after `stop()`; `stop()` closes sheets and prompts and calls
  `LatestWinsWriter.stopReporting()`.
- The open page and the table follow `runtime.deviceLogFlushes()` (`DevicesModel.flushTask`, started in `start()`,
  cancelled in `stop()`) and re-read the log after each flush; do not add a second timer.
- `LatestWinsWriter` is for controls that write to a device: per key one write in flight, a newer value replaces the
  waiting one, writes at least `Motion.continuousWriteInterval` (100 ms) apart, also across bursts (`lastStarts`).
  `send` returns an `Outcome` (`sent`, `failed`, `failedUnreported`); `stopReporting()` drops the waiting value of a
  drag not yet released and lets released values go out unreported. A switch or choice is its own release:
  `DeviceControls` calls `release`, not `set`. The inspector's "Set to" slider is not a device write and does not use
  it.
- Verification compares against the value `DeviceHub.write` returned (`LatestWinsWriter.Outcome.written`): a
  different number read back is `VerifyState.rounded` (D-114, tertiary text, not the warning colour) unless it
  equals the value before the write (`previousValues`, `VerifyTracker.finish(_:readBack:previous:)`), which stays
  `notVerified`.
- Custom capability aliases (ADR 0037, D-132) arrive on each `Device` from the hub (`capabilityAliases`,
  `aliasedCapabilities`); this folder never loads them. `DeviceLabels.isShown` leaves out a hidden alias and a custom
  its treated alias shows under the standard capability; `DeviceLabels.isCustom` gives the "Custom" `BadgePill`;
  `DeviceValueFormatter.format(_:for:on:)` writes a named custom's value with its unit or List label. The page keeps
  named and unnamed customs in Other (an unnamed row: `DevicePageLayout.unnamedLine` under its name, the raw value in
  `textSecondary` monospace and "Name this…"); the table's Readings cell lists only named, shown customs, never a
  count of the rest. "Edit custom capability…" and "Name this…" call `DevicePageActions.editCustom`, which opens
  Settings › Custom capabilities until the D-131 sheet exists.
- Device-log exclusion is global (ADR 0030 §4, D-97): the page's menu item asks first (`DeviceLogExclusionWording`)
  and the setting is shared with Settings › Advanced, which saves only the exclusions changed in its own pane.

## How to extend

- **A column**: `DeviceTableListing` (pure sort and filter value, tests in `DeviceTableListingTests`), a
  `SectionGridColumn` in `DevicesTable` with widths from `Theme/DesignTokens+TableColumns.swift`, the
  `DevicesTable.headers` mapping, and its `TableFilterColumn`.
- **A control kind on the page**: `DeviceControls`, driven by DeviceKit's `valueKind` and subsets; continuous
  values go through `LatestWinsWriter`, discrete ones call `release`. Tests in `ContinuousWriteTests` /
  `DiscreteControlWriteTests`.
- **A page section or side row**: `DevicePage` (pure, `DevicePageTests`) first, then the view.

## Tests

```sh
cd Packages/FlowUI && swift test --filter "Device|LatestWins|VerifyTracker|HomeKitHealth"
```

Everything runs on `SimulatedBackend` (`DeviceFixtures`, `Fixtures/devices.json`); `DevicesTableHostedTests` is a
hosted suite (see `Controls/CLAUDE.md` for the hosted-test rules). Tests pass `temperatureUnit:` explicitly.

## Gotchas

- `Metrics.detailPanelWidth` is no longer a device panel (there is none); popovers still use it as a width.
- Fan speed was confirmed on real hardware; covering, door and garage position writes are verified only by tests
  and the simulator (README, PLAN "Capability set v2").
