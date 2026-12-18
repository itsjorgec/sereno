# Sereno — Design specification

Status: **ready for checkpoint (a) review**.
Source of truth for the SwiftUI/UIKit build (Phase 1). Derived from `docs/PRD.md` §11 and the Phase 0 mockups in
`mockups/`. Tokens here are mirrored 1:1 by `mockups/shared/tokens.css` (Phase 0) and by the Asset Catalog +
a `DesignTokens` enum in `FlowUI` (Phase 1). When this file and a mockup disagree, this file wins once it is signed off.

## 1. Principles

1. **Native Mac, not a web app in a window.** System font, 13pt controls, 4pt grid, small radii, subtle depth,
   source-list sidebar, Xcode-style inspector. Every surface must look right in light and dark, with Reduce Motion
   and Increase Contrast honored.
2. **Keyboard-first, right-click everywhere.** Every canvas and inspector operation has a keyboard path and a
   context-menu path. Shortcuts appear in the menu bar (Catalyst `UIMenuBuilder`) so they are discoverable.
3. **The canvas is the product.** Pan/zoom/drag must be 120 Hz-smooth at 500 nodes (PRD §11.11). The canvas is
   UIKit/Core Animation; SwiftUI is for chrome.
4. **Data flows visibly.** Event references are pills, sample values are one hover away, executed paths light up.

## 2. Tokens

Names are the canonical semantic names. CSS custom properties in Phase 0 are `--<name>` with kebab-case; Swift
uses the same names in camelCase (`surfaceRaised`). Values are sRGB hex or alpha-black/white.

### 2.1 Typography

| Token | Value | Use |
|---|---|---|
| `font.ui` | SF Pro Text (system) | everything |
| `font.mono` | SF Mono (system monospace) | templates, JSON, slugs, IDs |
| `fs.xs` | 10 | port labels, badges |
| `fs.sm` | 11 | subtitles, meta, section headers, inspector labels |
| `fs.md` | 13 | body, node names, controls |
| `fs.lg` | 15 | panel titles |
| `fs.xl` | 17 | Flow title |
| `lh.tight` / `lh.normal` | 1.2 / 1.45 | |
| `fw.regular` / `medium` / `semibold` / `bold` | 400 / 500 / 600 / 700 | |

Inspector uses Dynamic Type; canvas node text does not scale with Dynamic Type (it scales with zoom).

### 2.2 Spacing, radii, metrics

| Token | Value | Token | Value |
|---|---|---|---|
| `sp.1…10` | 4, 8, 12, 16, 20, 24, 32, 40 | `r.node` | 10 |
| `node.w` | 280 | `r.panel` | 8 |
| `node.minH` | 56 | `r.control` | 6 |
| `node.stripeW` | 4 | `r.pill` | 4 |
| `port.size` / `port.hit` | 10 / 24 | `edge.w` | 2 |
| `grid.snap` / `grid.dot` | 8 / 24 | `zoom.min` / `zoom.max` | 0.10 / 3.00 |
| `toolbar.h` | 44 | `sidebar.w` | 240 |
| `inspector.w` | 380 (default; user-resizable) | `drawer.h` | 260 |
| `minimap.w` × `minimap.h` | 180 × 120 | `row.h` | 28 (inspector and source-list rows) |
| `popover.w` | 380 (`detailPanelWidth`: exclusion and Data popovers) | `sheet.w` | 440 |
| `settingsNav.w` | 190 | `dashboard.rowH` / `dashboard.editorW` | 60 / 960 (§14) |
| `dashboard.editorH` / `dashboard.sqlRows` | 720 / 10 rows | `dashboard.previewRows` | 8 rows min (§14.6) |
| `sectionSearchWidth` | 200 (section list headers, D-78) | `devicesNarrowWidth` | 1100 (D-82, D-85) |
| `chart.dot` / `chart.swatch` | 7 / 8 (hover dot, legend and callout swatch, D-120) | `dashboard.tableRows` | 200 rows drawn (§14.7, D-120) |
| `calendar.cell` / `calendar.gridW` | 28 / 220 (7 cells + 6 × `sp.1`; date-time picker, D-121) | `calendar.timeFieldW` / `dashboard.customRangeW` | 32 / 420 (§12, §14.10, D-121) |

Device tokens (D-80 to D-96, `DesignTokens.Metrics` nested groups; every size in the Devices section, the device
page, the pickers and the "Set to" controls is one of these, none is written into a view):

- `DeviceColumns`: min / ideal widths of the table columns: Name 140 / 212, Room 90 / 116, Type 80 / 128,
  Controls 120 / 240, Readings 160 / 360, Last seen 100 / 184. Beside it `readingSwatchSize` 12 (the colour dot of a
  Color reading) and `devicesNarrowWidth` 1100.
- `DevicePage`: the capability card's columns, full width and below 1100 pt (`…Mid`): glyph 18, name 184 / 178,
  Changed 136 / 116, Used in 72 / 56, menu 24; row minimum 44, column header row 28, the side column (Used in Flows,
  Details) 312, Details' label column 76, the identity tile 32, the colour swatch 14, a disabled control at 50%
  opacity, and the 2 s a capability opened from a table reading stays highlighted.
- `DevicePicker`: the device picker popover 360 wide and at most 440 tall; two-line device row 44, search strip 40,
  footer strip 28, tick / glyph column 14, the closed Device field 24 tall.
- `CapabilityPicker`: the capability list 300 wide and at most 400 tall; the "Now" line's "changed … ago" is re-read
  every 30 s while it shows.
- `ValueControls`: the "Set to" row and the "Fires when" number fields: control height 24, number field 56 wide
  (was 76), slider track 4, hue strip 8, knob 16, current-value mark 2 × 18 with a 6 dot, slider minimum width 40
  before the row wraps, segment padding 12, `{{ }}` button padding 6.
- `Motion.continuousWriteInterval` 100 ms: the shortest gap between two writes of one slider while it is dragged
  (D-96), so at most ten writes a second per device and capability.

- `Metrics.FlowRow` (D-179; `DesignTokens.swift`): `disabledTextOpacity` 0.5 (a disabled Flow's name and relative
  time in the Flows list) and `dotRing` 1.5 (the status dot's ring; a hollow dot is the ring alone).
- `Metrics.Docs` (D-177, D-178; `DesignTokens.swift`): `readingWidth` 720 (the reading column's widest), `quoteBar` 3,
  `calloutSymbolColumn` 16, `notFoundSymbol` 32 and `notFoundTopInset` 120, `exampleIconTile` 26,
  `exampleCollapsedLines` 12 (an example's JSON shows this many lines until "Show all"), `imageMaxPixels` 4096,
  `searchResultLimit` 20 and `paletteResultLimit` 3 (D-173). The section itself is described in §15.

Pane limits (PRD §11.1 "all panes remember size per window"): sidebar 200–360 pt, inspector 300–560 pt, runs
drawer 160 pt to 60% of the window height. Panes are resized by dragging their
inner edge (6 pt hit area, `col-resize`/`row-resize` cursor), double-click resets the default, and ⌘1 / ⌘2 / ⌘3
collapse them entirely. Sizes persist per window. The toolbar carries a third pane toggle for the runs & events
drawer (symbol `rectangle.bottomthird.inset.filled`, tooltip "Hide Runs & Events (⌘3)" / "Show Runs & Events (⌘3)"),
built like the sidebar and inspector ones and sharing ⌘3's state; right side order: theme, drawer, inspector (D-58).
The drawer belongs to the Flows section (D-76): it shows only while Flows is selected and its remembered open flag is
set; other sections hide it without changing what is remembered, and there its toolbar toggle is hidden and ⌘3 is
disabled. The toolbar's "Flows ▾" chooser shows only while the sidebar is collapsed (D-77); with the sidebar showing,
the toolbar starts with the sidebar toggle and then the title.

Window (D-126): the main window is at least 900 × 600 pt and reopens at the size and position it had when the app
last quit, in full screen if it was in full screen; the first launch uses the system's default size, and a second
window opens at the default size.

Back and Forward (D-101) sit right after the sidebar toggle in every section: two icon buttons (`chevron.backward`,
`chevron.forward`, 28 pt square, `navArrowSpacing` apart), each off when there is nothing in that direction. The
tooltip names the destination and the key ("Back to Den Lights (⌘[)"), the spoken label the destination ("Back to
Den Lights"); with nothing there, "Back" / "Forward". A place is a section plus what is open in it: a Flow, the
Devices table or a device page, the Data overview or a table (with its filters and query mode as left), the
Dashboards list or a dashboard, Credentials, Settings (with its pane). Any navigation other than Back / Forward adds
the place reached and clears the forward list; the same place twice in a row is one entry; filter or pane changes on
the place shown update its entry. Previous / next device replaces the entry. Back / Forward reopen the place through
the open path a click uses; a place whose target is gone is skipped and dropped, and a shown place whose target is
gone falls back to its section without clearing Forward. The entry records the place actually reached. A table left
in query mode is remembered with its SQL text only: Back shows the editor and never runs SQL on its own. Data
reloads its table list and open page each time it is shown again (filters, sort and the selection of rows that
remain are kept, scroll is not); if the table was deleted meanwhile it returns to the overview. Leaving Devices or
Data closes that section's sheets and prompts. Back / Forward are off under any sheet, confirmation or alert,
including the Credentials sheets and the dialogs a view holds itself (Test action, Delete Flow, Delete panel).
Selection, viewport, inspector, sheets, popovers, the drawer, sidebar search, scroll and sort are not history. Per
window, in memory, 50 entries.

### 2.3 Motion

| Token | Value | Use |
|---|---|---|
| `t.fast` | 120 ms | hover, press, badge changes |
| `t.base` | 180 ms | panels, popovers, selection ring |
| `t.slow` | 240 ms | fit-to-screen, auto-layout, drawer |
| `t.errorBeat` | 800 ms | a field that refused its text keeps its `danger` border (D-121) |
| `t.copyConfirmation` | 2 s | a copy button shows its green check and "Copied" (§2.5, D-129) |
| `t.deviceLogRefresh` | 10 s | device-log dashboard panels re-run at most once per window (§14.10, D-119 note 2026-11-14) |
| `t.docsHighlightHold` | 1 s | a Learn more target heading keeps its `accentSoft` tint, then fades over `t.slow` (D-174) |
| `t.docsHighlightHoldReduced` | 2 s | the same hold with Reduce Motion; it disappears without a fade |
| `ease` | cubic-bezier(0.2, 0.8, 0.2, 1) | default |
| `ease.in` | cubic-bezier(0.4, 0, 1, 1) | dismissals |

Reduce Motion: all durations collapse to 1 ms (state changes remain, movement does not). Live-run edge animation
becomes a static highlight.

### 2.4 Color

| Token | Light | Dark | Use |
|---|---|---|---|
| `surface` | #FFFFFF | #1E1E20 | panels, inspector, drawer |
| `surfaceRaised` | #FFFFFF | #2A2A2D | node cards, popovers, menus |
| `surfaceSunken` | #F2F2F7 | #161618 | canvas background, sidebar |
| `surfaceHover` | black 4% | white 6% | |
| `surfaceActive` | black 8% | white 10% | |
| `border` | black 10% | white 10% | |
| `borderStrong` | black 22% | white 24% | port rings, "never run" badge |
| `textPrimary` | #1D1D1F | #F5F5F7 | |
| `textSecondary` | (60,60,67) 60% | (235,235,245) 60% | |
| `textTertiary` | (60,60,67) 30% | (235,235,245) 30% | non-executed-branch pills |
| `textOnAccent` | #FFFFFF | #FFFFFF | |
| `accent` | #007AFF | #0A84FF | follows system accent in the app |
| `accentSoft` | accent 12% | accent 20% | selection fills, pill backgrounds |
| `danger` | #FF3B30 | #FF453A | errors, error port, the confirming button of a delete or discard (D-105) |
| `dangerSoft` | danger 12% | danger 20% | error panels |
| `warning` | #FF9500 | #FF9F0A | unresolved references |
| `warningSoft` | warning 14% | warning 22% | unresolved pill fill, validation banner |
| `success` | #34C759 | #30D158 | ok badge |
| `successSoft` | success 14% | success 20% | test-result panel |
| `info` | #5AC8FA | #64D2FF | |
| `infoSoft` | #5AC8FA 16% | #64D2FF 22% | Docs `[!NOTE]` callout fill (D-177) |
| `scrim` | black 28% | black 50% | behind sheets / modal popovers |
| `cat.trigger` | #FF9500 | #FF9F0A | device_event, schedule, webhook |
| `cat.device` | #34C759 | #30D158 | device_action |
| `cat.logic` | #AF52DE | #BF5AF2 | condition, delay, send_to_flow |
| `cat.data` | #5856D6 | #5E5CE6 | transform, store |
| `cat.io` | #32ADE6 | #64D2FF | http_request, notify |
| `gridDot` | black 10% | white 8% | |
| `edge` | black 28% | white 28% | |
| `json.key` / `string` / `number` / `bool` / `null` | #7A3E9D / #C41A16 / #1C00CF / #AA0D91 / #8E8E93 | #D0A8FF / #FF8170 / #D9C97C / #FF7AB2 / #98989D | JSON viewer |

Shadows: `shadow.node` = 0 1 2 black 6% + 0 2 8 black 6% (dark: 40% / 30%); `shadow.popover` = 0 8 24 black 14% +
1px hairline; `shadow.drag` = 0 8 24 black 18% (dark 60%). Selection ring = 2 px `accent`, no fill.

Chart series (§14) reuse `accent` and the five `cat.*` tokens in that order; no chart-specific colorsets (D-67).

### 2.5 Shared controls

- **Buttons:** primary = `accent` fill, `textOnAccent`; secondary = `surfaceRaised` with a `border` hairline;
  danger (D-105, `DangerButtonStyle`) = `danger` fill, `textOnAccent`, for the confirming button of a confirmation
  that deletes or discards something that cannot be undone (system dialogs use the destructive role); Cancel stays
  secondary; text button = accent text, no border, `surfaceHover` on hover (used for in-panel actions such as Copy JSON,
  Raw JSON, + Add key); icon button = 22–28 pt square, borderless. All 28 pt tall in toolbars and footers,
  22 pt inside dense panels. Never the platform's default push-button chrome.
- **Segmented controls** (Tree/Raw, Succeed/Fail, theme): hairline-bordered group, selected segment `accentSoft`
  with `accent` text. **Tabs** (Input/Output/Error): underline tabs, 2 pt `accent` underline on the selected tab.
  **Switches:** accent track, white knob. **Popups:** macOS popup button style, 24 pt tall in forms, sheets and
  panes (`Metrics.popupFieldHeight`); a popup in a toolbar, header or footer row takes the row's control
  height (`ControlDensity.regular` beside 28 pt buttons: the dashboard time range, D-125, and the Data footer's rows
  per page). The Runs drawer's filter popups sit beside 22 pt chips, so they keep 24 pt.
- **Copy JSON:** every view that shows JSON has a "Copy JSON" text button in its header — event-pane tabs,
  sample event, test result, declared output shape, data-grid rows (on hover), diagnostics. It copies the
  pretty-printed value. Per-key and per-value click-to-copy remain in tree views.
- **Copy confirmation (D-129):** a copy *button* (`CopyButton`: Copy JSON, Copy run JSON, Copy accessory details, the
  device ID icon) confirms in place, not with a toast: its label becomes a `success` checkmark and "Copied" for
  `t.copyConfirmation` (2 s), then returns; both labels share one frame so the width never jumps, and a second click
  restarts the 2 s. The JSON viewer and editor headers, the Webhook pane's base URL "Copy" and the test result use
  it too. Copies that have no button surface (menu and context-menu rows, ⌘C in the Data grid) keep the
  "Copied …" toast.
- **Resize handles** (reference: the runs drawer in mockup 03): a 6 pt transparent strip centered on the
  boundary that fills `accentSoft` on hover and for the whole drag; `col-resize` / `row-resize` cursor; live
  resize with no ghost; double-click resets the default; limits per §2.2; size persisted. The strip is focusable
  (`role="separator"`) and arrow keys nudge 10 pt. Applies to the sidebar, inspector, runs drawer and test-result
  section.

## 3. Node anatomy (PRD §11.2)

The twelfth action, Approval, has two output ports (Approved, Denied) and its own node look: D-142.

The thirteenth action, Run Command (D-169, ADR 0042), uses the HTTP Request layout: category `io` colour, symbol
`terminal`, label "Run Command", subtitle the chosen command's header name (the slug when it is not Ready, "No
script" when none is chosen), ports input, output and error. A node whose command is not Ready, or whose params
do not match the script's header, carries the standard warning badge with the matching D-166 line (D-168).

```
┌─┬──────────────────────────────────────────────┐
│▌│ [icon]  Name (13 semibold)              ● badge│   ▌ = 4px category stripe
│▌│         subtitle (11 secondary, 1 line)        │   icon = 26×26 tile, cat color @16% fill
├─┴──────────────────────────────────────────────┤
│   footer: note / last error (11, optional)      │
└───────────────○──────────────○──────────────────┘
      ports: in (top center) · outputs (bottom, 56px apart, labeled) · error (rightmost, hover/connected only)
```

- Width 280, height content-driven (min 56). Name truncates in the middle; subtitle truncates at the end. While a run
  is shown the duration label takes 72 pt (64 and its gap) from the subtitle line; the widths are `CanvasGeometry`'s.
- Subtitle is derived from config per type (see `mockups/shared/sample-flow.js` `summary` functions); it is not
  user-editable.
- **Device node text (D-93, PRD §11.2).** A node that names a device reads as a sentence of names and formatted
  values, never an identifier: "Dining Lights · Brightness → 40%", "Bathroom Climate · Humidity rises above 60%",
  "3 devices · On / off → Off", "Any device · Leak"; a trigger with Held for adds "for 10 min" (D-136). The
  condition words are the inspector's "Fires when" words (§8). The device is named as the inspector names it, and
  follows a rename; when two devices in one room share a name the type is added in brackets ("Back Door (Lock)").
  The canvas shows what the Flow will do, not what the Home is doing, so a changing value never changes node text.
  - Fit is measured, not estimated: the line is measured at its real 11 pt width in the 218 pt between the icon tile
    and the right padding. When it does not fit, the device name shortens in the middle ("Back…Lock)") so the
    capability and the value stay whole, down to a minimum of 3 characters including the ellipsis. Beside a run's
    duration label the line is fitted to the narrower 146 pt, so the same rule applies there. A template at the
    end of the line is cut at the end with an ellipsis instead.
  - A step with no usable device starts its line with "Choose a device" (none chosen, or an import left it open)
    or "Missing device" (it has left the Home) as a run in `warning`; the rest of the line stays in `textSecondary`.
    While HomeKit is still connecting the node shows the capability part only (capability and value, no warning).
    Once HomeKit has answered, including for an empty Home or refused access, a device that is not in the Home
    reads "Missing device".
  - Hovering a node whose line is shortened or cut shows the whole line as a tooltip.
  - VoiceOver reads the whole line as the node's value, with the warning in words ("Needs a device", "Device is no
    longer in this Home"), not the shortened text.
- Badge: `never` = hollow ring `borderStrong`; `ok` = `success`; `error` = `danger`; `running` = `accent` with a
  1 s pulse.
- States: hover = hairline `borderStrong` ring; selected = 2 px `accent` ring; dragging = `shadow.drag`;
  disabled = 50% opacity + dashed border; drop-target = accent ring + 6 px `accentSoft` halo; on executed path =
  `accentSoft` ring; dimmed (not on path) = 35% opacity.
- Ports: 10 px ring, 24 px hit target, scale 1.3× when hovered or a valid drop target; connected ports fill
  `borderStrong`. The `error` port is `danger` and appears on hover, selection, or when connected.

## 4. Edges

Cubic bezier, vertical tangents, control offset `clamp(|dy|/2, 40, 120)`; when the target is above the source, an
S-curve with a 60 pt minimum offset. 2 pt stroke `edge`; hover/selected `accent`; on executed path `accent`; error
edge `danger`; live run: 6/6 dash moving at 20 pt/s. Hit path 14 pt wide. Edge paths are cached per (from, to,
positions) and invalidated only when an endpoint node moves.

## 5. Canvas interactions (PRD §11.3, as finalized)

Validated in `mockups/01-canvas.html`.

- **Pan:** plain wheel/trackpad scroll, space+drag, middle-drag. **Zoom:** ⌘+wheel and pinch, ⌘+/⌘− in 1.2× steps,
  ⌘0 fit (24 pt padding, animated 240 ms, capped at 100% so small Flows don't balloon), ⌘⇧0 = 100%. Zoom is always
  around the cursor; range 10%–300%. The toolbar shows the zoom percentage; clicking it opens Fit / 100% / 50% / 200%.
- **Fit follows the window (D-126):** opening a Flow fits it, and that fit is provisional: until the user zooms or
  pans (scroll, ⌘+wheel, pinch, space- or middle-drag, ⌘+ / ⌘−, ⌘⇧0, the toolbar's 100% / 50% / 200%, a minimap
  jump, centring on a node), any change in the canvas's size (window resize, full screen, a pane shown, hidden or
  dragged) fits again with the same rule and cap, at once, not animated. ⌘0 and Fit make the fit provisional again
  and re-fit what they fitted (the selection of more than one node, else the Flow). Once the view was moved, a resize
  keeps the zoom and keeps the canvas point at the centre of the canvas at its centre.
- **Select:** click; ⇧click add/remove; drag-marquee on empty canvas (1 pt accent stroke, `accentSoft` fill); ⌘A.
  Multi-select shows "N actions selected" in the inspector with bulk Enable / Disable / Delete.
- **Move:** drag; ↑↓←→ nudge 1 pt, ⇧ = 10 pt; snap-to-grid 8 pt, on by default, toggled from the canvas menu,
  bypassed while ⌥ is held. Smart alignment guides (1 pt accent lines against neighbor edges and centers) snap
  within 6 pt at 100%.
- **Connect:** drag from an output port; valid input ports scale 1.3× as the cursor approaches; drop on a node body
  connects to its input; drop on empty canvas opens the Add Action palette at that point and auto-connects the new
  node; ⌥-drag from a port does the same. A node cannot connect to itself; a trigger has no input port and no error
  port; duplicate edges are ignored.
- **Insert between:** dragging a node so its center is within 24 pt of an edge highlights the edge; release
  splices A→B→C.
- **Add:** ⌘K palette (560 pt wide, top at 16% of window height; fuzzy search grouped Actions / Flows / Devices /
  Commands with right-aligned shortcut hints; ↑↓ ↩ ⎋); double-click on empty canvas opens the palette anchored to
  that point; the left tray rail (44 pt) lists the 13 types grouped by category for drag-to-canvas. Hovering a
  tile for 250 ms shows a hover card to its right (240 pt, popover surface and shadow): icon tile, name with the
  category, the one-line description, and "Click to add · Drag onto the canvas"; it follows the pointer along the
  rail without a new delay and hides on exit, click, drag or ⎋ (D-52). Action rows in the palette lead with the
  action's icon tile (20 pt in the 28 pt row) instead of a colour dot; Find rows too (D-59).
- **Run Command in the palette (D-169).** Palette and tray description "Runs an approved script from Sereno's
  scripts folder."; ⌘K also matches "script", "shell", "command" and "terminal".
- **Find:** ⌘F opens the palette in find mode (results limited to this Flow's nodes; choosing one selects and
  centers it). ⌘⇧F searches across Flows (Phase 1).
- **Delete:** ⌫ removes the selection and reconnects through (A→B→C minus B = A→C); ⇧⌫ leaves the gap.
- **Duplicate / clipboard:** ⌘D duplicates offset 24 pt. ⌘C/⌘X put export-format JSON on the clipboard
  (`{ format, format_version, actions, edges }`, PRD §10 superset); ⌘V accepts a full export or a fragment and pastes
  at the cursor with fresh unique slugs; pasting non-JSON text does nothing.
- **Undo/redo:** ⌘Z / ⇧⌘Z for every graph and config change; typing in one field coalesces within 500 ms.
- **Rename:** double-click the name (or ⌘L) → inline edit; ↩ commits, ⎋ cancels; slug auto-derives until edited.
- **Flow return:** the node marked as the Flow's return shows a footer line "Flow return".
- **Minimap:** bottom-right 180×120, hidden when the canvas is narrower than 600 pt; click to jump, drag the
  viewport.
- **Auto-layout:** ⇧⌥L, layered top-down, 340 pt column pitch, 140 pt row pitch, animated 240 ms.
- **Cut from MVP:** frames (⌘G) and sticky notes (N) — PRD stretch items; ⌘⇧F across-Flows search is Phase 1.
- **Performance note:** the DOM mockup remains usable at 500 nodes with transform-based pan/zoom, rAF-batched
  drag, cached edge paths, and dirty-edge redraw; Phase 1 must meet PRD §11.11 with `CALayer`s (ADR 0015).

## 6. Context menus (PRD §11.4, complete list)

| Surface | Items (in order; `—` = separator) |
|---|---|
| Node | Run from here `⌘R` · Test this action `⌘⇧R` — Edit name `⌘L` · Duplicate `⌘D` · Disable/Enable `⌘E` — Copy `⌘C` · Copy as JSON — Set as Flow return · Add note — Open device *(device types only)* — Delete `⌫` |
| Edge | Insert action… — Delete edge |
| Canvas | Add action… `⌘K` · Paste `⌘V` — Select all `⌘A` — Fit to screen `⌘0` · Auto-layout `⇧⌥L` — ✓ Show grid · ✓ Snap to grid · ✓ Show minimap |
| Port (output) | Connect to… (searchable list of valid targets) |
| Port (input) | Connect to… · Disconnect all inputs |
| Sidebar Flow | Run `⌘R` · Enable/Disable — Duplicate · Duplicate to Home… *(more than one home, D-159)* · Export… `⌘⇧E` — Rename · Delete |

Grouping and separators are a Phase 0 decision (the PRD lists items only). Additions to PRD §11.4: "Snap to grid"
(canvas) and "Disconnect all inputs" (input port). Items marked ✓ are checkmark toggles.

## 7. Keyboard map (final)

| Keys | Action | | Keys | Action |
|---|---|---|---|---|
| ⌘K | Command palette / add action | | ⌘A | Select all |
| ⌘N | Add Flow | | ⌘D | Duplicate |
| ⌘S | Save: bump version + snapshot | | ⌘C / ⌘X / ⌘V | Copy / cut / paste as JSON |
| ⌘R | Run Flow now | | ⌘Z / ⇧⌘Z | Undo / redo |
| ⌘⇧R | Test selected action with last event | | ⌫ / ⇧⌫ | Delete, reconnect through / keep gap |
| ⌘E | Enable/disable selected | | ↑↓←→ / ⇧ | Nudge 1 pt / 10 pt |
| ⌘3 | Toggle runs drawer | | ⌘+ / ⌘− | Zoom in / out |
| ⌘1 / ⌘2 | Toggle sidebar / inspector | | ⌘0 / ⌘⇧0 | Fit to screen / 100% |
| ⌘F / ⌘⇧F | Find in Flow / across Flows | | ⇧⌥L | Auto-layout |
| ⌘L | Rename selected node | | Space+drag | Pan |
| ↩ | Focus inspector for selection | | ⌥+drag node | Ignore snap |
| ⎋ | Deselect / close palette or menu / leave field | | ⌥+drag port | New connected node via palette |
| ⇥ / ⇧⇥ | Next / previous node in graph order | | ⌘⇧E | File › Export…: the open Flow, or the open dashboard in Dashboards (D-127) |
| ⌘↑ / ⌘↓ | Jump upstream / downstream | | ⌘, | Settings |
| ⌘V (Flows, no Flow open) | Import a `sereno.flow` document from the clipboard through the import sheet (D-122) | | ⌘⇧I | File › Import…: a `.flow.json` or `.dashboard.json` (D-127) |
| ⌘V (Dashboards list page) | Import a `sereno.dashboard` document from the clipboard through the import sheet (D-127) | | | |
| ⌘⌃1 … ⌘⌃9 | Show the first nine homes, in the picker's order (more than one home, D-157) | | | |

Dashboards (§14; D-63, D-64, D-72, D-73, D-120, D-125, D-127):

| Keys | Action | | Keys | Action |
|---|---|---|---|---|
| ⌘5 | Dashboards section | | ↑↓←→ / ⇧↑↓←→ | Move / resize the selected panel by one cell |
| ⌘⇧N | Add dashboard (in the section) | | ↩ | Open the selected panel's editor |
| ⌘⌥N | Add panel | | ⌫ | Delete the selected panel, after a confirm sheet |
| ⌘⌥R | Refresh dashboard | | ⎋ | Clear the panel selection |
| | | | ⌘D | Duplicate the selected panel (D-120) |

There is no layout mode (D-125): the arrow keys move and resize the selected panel whenever the grid has the
keyboard. ⌘Z / ⇧⌘Z undo and redo layout changes.

Navigation (D-101), in every section:

| Keys | Action | | Keys | Action |
|---|---|---|---|---|
| ⌘[ | Back (also the mouse's back button) | | ⌘] | Forward (also the mouse's forward button) |

View › Back and View › Forward carry the keys and are disabled with the toolbar arrows: when there is nothing in that
direction, and while a sheet, a confirmation or the ⌘K palette is up. No trackpad swipe (the canvas and the tables
scroll sideways).

Devices and the device pickers (D-85, D-88, D-89):

- ↩ on the selected table row opens the device page; ⎋ on the page returns to the table as it was left.
- ⇧⌘[ / ⇧⌘] on the page: previous / next device in the table's order (D-99; moved from ⌘[ / ⌘] by D-101).
- In a picker: ↑ ↓ move through the choosable rows (headings and dimmed rows are skipped), ↩ chooses and closes, ⎋
  closes. In the device picker, when several devices are allowed, Space ticks or unticks the highlighted device
  without closing and ↩ finishes (ticking the highlighted row first if it is not ticked). Space ticks only when the
  search is empty or the row was reached with ↑ ↓ since the last typed character; otherwise it types a space, and a
  single-device picker always types (`DevicePickerKeys.spaceTicks`).
- The "Other accessories" header is a keyboard stop only while no search holds the group open (↓ reaches it after
  the last room). On it → opens the group, ← closes it, ↩ or Space toggles it without closing the picker. ← on a
  row inside the open group moves to the header only when the arrow keys reached that row since the last typed character
  and no search holds the group open; otherwise ← / → move the caret (`DevicePickerKeys.horizontal`).
- While a search holds the group open, ↑ ↓ and the pointer skip the header, the search's first target is its first
  matching row, and ↩ chooses that row. After the list changes (typing, a Home update, opening or closing the group)
  the highlight follows the pointer only once the pointer has moved, so ↩ after typing takes the first match.

⇧⌘[ and ⇧⌘] stop at the first and last device (no wrap) and are off while a sheet or the exclusion confirmation is
up, as is the page's ⎋, so one ⎋ cancels the confirmation and does not also leave the page. The capability list
takes ↑ ↓ ↩ ⎋ and has no Space tick. Not built: ← / → on the inspector's "Set to" slider.

Inside the inspector: ⇥ moves between fields; on an HTTP Request node ⌘⌥← / ⌘⌥→ move to the previous / next tab
(D-138; wraps; ⌃⇥ is left to the text system); `{{` opens autocomplete (↑↓ → ← ↩ ⇥ ⎋ as in §8); ⎋ returns focus to
the canvas. While a ⌘K palette is up, ⎋ closes the palette and the shell's bare ⎋/↩ commands (Deselect, Focus
Inspector) are absent (`ShellKeyCommands.isPalettePresented`); a second ⎋ then deselects. One ⎋ is enough with
the search field focused because it is an `EscapeAwareTextField` whose own ⎋ key command beats the text system
(a focused SwiftUI `TextField` on Catalyst spends the first ⎋ on ending editing). The same holds for every focused
field: in the sidebar search ⎋ clears the text, then leaves the empty field; in an inline rename it cancels; in a
sheet or picker popover it is the Cancel (`.escapeAction`).
All shortcuts also appear in the menu bar via `UIMenuBuilder`. Browser-swallowed keys in the mockups
(⌘N ⌘W ⌘Q ⌘,) use ⌃ as a stand-in there only.

## 8. Inspector and reference autocomplete (PRD §11.6–11.7)

Validated in `mockups/02-inspector-autocomplete.html`.

The Approval action's form is D-143, the Device Event trigger's "Ignore changes made by Flows" row is D-144 (ADR 0040).
The Webhook trigger's "Test requests" group (Listen, the live list of requests with Sereno's answer and the true
reason, the request detail, "Use as sample event") is D-180 (ADR 0046; Accepted 2026-12-15;
`mockups/13-webhook-listen.html`). Under its Secret field, for a generated secret, the masked `•••••••` with Copy and
Rotate (Touch ID on every press, never a reveal) and the rotate confirm are D-181 (ADR 0047; Accepted 2026-12-17).

- **Where it lives:** the right column of the main window (PRD §11.1), 380 pt by default, resizable, hidden/shown
  with ⌘2. It always shows the current selection: a node (config), several nodes (bulk actions), or nothing
  (Flow settings). Click a node or press ↩ on the selected node to move focus into it; ⎋ returns to the canvas.
- **Flow settings slug (D-128):** the page shows the Flow's slug in monospace under its name. The slug follows the
  name while it is still auto-derived and nothing holds it; when something does, one `textSecondary` line under the
  slug says so: "Slug kept: referenced by <Flow name>" (first referrer) or "Slug kept: a webhook secret is named
  after it". The line is absent when the slug matches the name.
Redesigned 2026-11-16 from `mockups/09-inspector-redesign.html`: the cleaned-up form (B) for every action and Flow
settings (D-137), the request bar and tabs (A) for HTTP Request only (D-138).

- **Layout, top to bottom (D-137):** header (26 pt category-tinted icon tile; the name at 15 pt semibold, editable;
  under it one 11 pt secondary line "<Type> · <slug> auto", "edited" once the slug was changed by hand, the slug
  editable in place; enabled switch at the right), the thin top line (only when needed), a hairline, the form, a
  hairline, SAMPLE EVENT (expanded by default; collapse state remembered), footer. The one-line type description
  is gone (the type name says it; help stays under each field). No capitalised section headings in the form
  ("CONFIGURATION", Flow settings' "SETTINGS"): groups are separated by hairlines.
- **Rows:** label left (11 pt secondary, leading-aligned in a 96 pt column, app-wide: D-60; mockup 09's
  right-aligned labels were not adopted) and control right, 24 pt controls in 28 pt rows, 8 pt between rows, for
  single-line controls. Rules and every template field (single-line or not) use a stacked label: the label
  above, the control full width, so Notify's Title and Body share one left edge (D-48).
- **Key/value sections (D-137):** Query parameters, Headers, Body, Row, Template, Payload. Empty, the section is one
  line "<Label>  none · Add  ⋯"; filled, compact rows key · value · × in monospace (values are template editors),
  a "+ Add key" text button under them; the ⋯ menu holds Raw JSON / Copy JSON / Paste / Clear. A value that is not a
  flat object of plain values (nested objects or lists) keeps the structured JSON editor under the same label line.
- **Problems (D-137):** a field's problem shows once, inline under its field (`danger` for an error, `warning` for a
  warning, `textSecondary` for an off-path note), and the control is outlined; template findings read per field
  ("1 unresolved reference"). There is no banner. The only top line is a thin `warning` / `danger` line for
  problems that have no field ("Not reachable from any trigger." with "Show on canvas ›", which selects and centres
  the node) and "Jump to first ›" only while a field problem exists and its field is scrolled out of view. An
  import's open device is said once, by the Device field's own line.
- **Run Command (D-166, ADR 0042):** the D-137 shell; header "<name>", under it "Run Command · <slug> auto".
  *Command* is a popup (96 pt label column) of Ready commands by header name with the slug after it in monospace
  `textSecondary`, a divider, then "Open Settings › Commands…"; an ⓘ after the label reads "Only scripts you put
  in Sereno's scripts folder can run. Sereno can't add or change them." The header description sits under the
  popup. With no Ready command the popup is disabled and reads "No approved scripts"; a slug that is not Ready
  shows in monospace `warning` with one line per status (missing, needs approval, changed since approval, can't
  run) ending in "Open Settings › Commands ›". *Parameters* is a stacked group, one row per declared parameter in
  header order, the label the id with `_` as spaces: string is a template field, integer and number a number
  field with the `{{ }}` button, boolean an `AccentSwitch` with the `{{ }}` button, enum a popup with the `{{ }}`
  button. Help sits under each, built from the header ("Whole number, 1 or more. Optional.", "One of fast, full.",
  "Passed as --server-id=<value>.") plus the header's `help` line. Errors, in `danger`: "Required by the script.",
  the failed rule ("Must be 1 or more.", "Can't start with “-”.", "Must be one of fast, full."), "A credential
  can't be passed to a script."; a key the header lacks is a `warning` with a "Remove" text button. *Output* is a
  read-only line: "JSON, parsed for the next steps", "Text" or "Nothing (output is ignored)". The Timeout help
  reads "The script allows up to 120 s; the lower limit applies." **Test this action** runs the script for real
  (tooltip "Runs the script now with these values."); while it runs the button reads "Running… 12 s" and a "Stop
  waiting" text button appears (help "Sereno stops waiting; the script may keep running."). The result shows the
  run summary line and the output as the JSON tree, which feeds autocomplete downstream.
- **HTTP Request (D-138, mockup 09 A):** the same header and footer; the problem count is a small pill in the
  header ("2 problems", red with an error) whose list gives "Jump ›" per field problem (switches tab, scrolls and
  focuses) and "Show on canvas ›" for the field-less one; no top line. The body: first the request bar, a Method
  popup (84 pt) joined to the URL template field on one line, the URL's problem once under the bar; then a tab strip
  Params · Headers · Body · Auth · Settings (28 pt), counts in the title ("Headers (2)"), a red dot on a tab with a
  problem, the chosen tab kept per node while the Flow is open, ⌘⌥← / ⌘⌥→ to move between tabs (§7). Params and
  Headers are a dense grid (26 pt rows): tick box · key (at most 150 pt) · value · ×, a ghost "Add a parameter…" /
  "Add a header…" row at the bottom (typing in it starts a row; ↩ in the last row's value does too and focuses the new key), a Table | Raw segment at the right edge (Raw is the
  JSON text), Copy / Paste / Clear in ⋯. An unticked row is dimmed and kept only in the inspector's view state for
  that node while the Flow is open; it is not in `config`, so it is never saved, exported or sent. Body: the
  content type as segments (JSON · Form · Raw text), then its editor. Auth: a credential popup (None, the saved
  names, New credential…) and "Send as" (Bearer header · Basic header · Query parameter, with the parameter's name,
  default `key`; under Basic the help line reads "The credential holds the base64 of user:password; Sereno sends
  it as-is."); it writes `Authorization: Bearer {{ credentials.<name> }}` / `Basic {{ credentials.<name> }}` or
  the query entry `{{ credentials.<name> }}` and reads it back; a header it cannot read reads "Custom". Settings: On
  error and Retry, Timeout, Follow redirects, Fail on status, Allow insecure TLS (with its warning). Which row goes
  where is `FieldSchema.httpPlacement`; the form is still generated from the schema.
- **Slug:** `[a-z][a-z0-9_]*`, unique within the Flow. Auto-derived from the name until edited by hand. Renaming
  shows "N references will be updated" and, on commit, rewrites references in every action config, edges, and the
  Flow-return marker. ⎋ reverts.
- **Footer:** a single primary "Test this action" button (tooltip: uses the last input event from the most
  recent run), then the common fields `on_error` (stop / continue / retry with count + backoff) and
  `timeout_seconds`. These never appear in the generated form. Their rows use `CommonFieldRow`: the label is
  leading-aligned in the shared 96 pt column, like every inline label (D-60). For HTTP Request they move into its
  Settings tab and the footer keeps only Test this action (D-138).
- **Test result:** a "TEST RESULT" section above the common fields: status row (✓/✕, "Succeeded · 212 ms" or
  "Failed · <code>", Copy JSON, close) and the output or error as a JSON tree. While a result shows, the whole
  footer (Test button, result, common fields) is resizable by its top edge, above the Test button (240 pt to 60% of
  the inspector height, default 360 pt, remembered as `ui.inspector.footerHeight`, D-50). Actions whose output is
  fully determined by their configuration and inputs (Transform, Condition) show the real computed output; Store,
  Send to Flow, and Notify additionally show what was written / sent / shown; device and network actions show the
  real response in the app. After a Get state step with no recorded run, Test on the next action uses a live sample
  built from the values the hub already holds, never a read (`AppRuntime.deviceReadSample`): a value never reported is
  null with `error` null, and an unreachable device in the list form carries `error.code` `device_unreachable`. The
  SAMPLE EVENT tree itself still comes from recorded runs and declared shapes.
- **Field kinds → controls:** text → text field; template → template editor; number → numeric field with unit suffix;
  boolean → switch; select → popup button (segments for the HTTP body type); json → the key/value section
  (D-137; the grid in HTTP Request, D-138), the structured editor for nested values, string values are template
  editors; device → searchable picker grouped by room with live readings, shows reachability;
  capability → list of Controls / Readings / Other for the chosen device; flow → picker over Flows; credential → popup
  over credential names plus "New credential…"; list → chips; rules → rule rows (left / operator / right, add, remove,
  reorder) with `match` all/any and a live "Against the sample event" line; duration → text field accepting `30s`,
  `5m`, `2h` or seconds, validated inline.
- **Device configuration in a Flow (D-87 to D-94; mockup 06).** Wherever a Flow names a device it reads type glyph,
  name, then the room in secondary text; the type is added after the name when two devices in one room share it. None
  of these controls writes to a device.
  - **Device field.** One line in the 96 pt label column, 24 pt tall. A line under it appears only when there is
    something to say: "Unreachable · last seen 2 d ago" (`danger`), "No longer in this Home" with the device's last
    known name when the device event log has one (`warning`), or, for a device an import left open, the field reads
    "Choose a device" and the line gives the name the Flow's author used (`warning`). While HomeKit is still connecting
    the field reads "Loading devices…"; the Home counts as loaded once HomeKit has answered (connected, reconnecting,
    access refused or a connect that failed), not before. "Unmapped" and any identifier are never shown. When the step
    allows several devices the field holds removable chips; a Device Event may also choose "Any device".
  - **Device picker.** A 360 pt popover, at most 440 pt tall, search field focused (matches name, room, type and
    capability). Top to bottom: "Any device" where the step allows it, a "Suggested" group for an import's open
    device (devices that have the capability the step uses), rooms as headings, "Other accessories (N)" last and
    closed unless opened or the search matches inside it. A row is two lines: name, then the device's readings
    (whole ones only, then "+N") live; unreachable shows the warning glyph and the word. In a Device Action, Controls
    are in primary text and a device with nothing to set is dimmed, says "Nothing to set" and cannot be chosen. A
    footer strip gives the keys and a count. Keys: §7. Each row is a button to VoiceOver. When the Home has answered
    with no devices the list says "No devices in this Home" and, under it, "Devices are added in the Home app and
    appear here on their own. If Sereno has no access to HomeKit, allow it in System Settings, Privacy & Security,
    HomeKit." (never "Loading devices…", never "No device matches" without a search).
  - **Capability field.** A popover list of 300 pt (at most 400), not a menu: groups Controls, Readings, Other, each row
    tick · glyph · name · live value on the chosen device; a search field appears when the list is long. In a Device
    Action the capabilities that cannot be set stay listed, dimmed, under the heading "Readings" with the help "read
    only, cannot be set" (Other: "cannot be set"), and the arrow keys skip them; in a Device Event trigger all are
    choosable. For several devices the list shows what they all share ("on all N devices") and, under "Not on every
    device", what only some have ("2 of 3"; not choosable); for "Any device" it lists every capability some device
    reports with how many report it. A stored capability the device lacks stays at the top, struck through. Choosing
    devices that do not offer the stored capability picks the first one in this list's order (Controls, then Readings,
    then Other); when the chosen devices share no capability nothing is picked, the stored one stays and its field
    warns. An Other characteristic with no HomeKit name reads "Characteristic 1B1515F2" (first 8 characters of its id).
    The footer gives the highlighted row's identifier and kind of value.
  - **"Now" line.** Under the closed Capability field: "Now *value* · changed *when*", following the device live
    while the inspector is open and re-read every 30 s. "changed *when*" shows only while the device event log records
    that capability. An unreachable device reads "Last known *value*" with no "changed"; several devices give the
    spread ("Now 40% to 75% on 3 devices"), "Any device" the count and spread. No line while HomeKit is connecting,
    before a capability is chosen, or when the device does not report it. The "Now" line, the mark on the "Set to"
    slider and the "now" clause of the "Fires when" sentence read one live feed, so they never disagree.
  - **Set to (Device Action).** Its own stacked row labelled "Set to". The control follows the kind of value (D-47): two
    or three choices are segments in the capability's words (On / Off, Secured / Unsecured, Open / Closed); a number
    with a known range is a slider with a number field and unit, the device's current value marked on the track; colour
    is a swatch, a hue strip and H / S / B fields; a longer list is a popup; anything else a text field. A `{{ }}`
    button at the end of the row swaps the control for the template editor and back without losing the stored value;
    under a template the row says what it must produce and shows what it gives with the last event, shortened in the
    middle at 80 characters when longer (the full text is what VoiceOver reads). The slider edits the Flow's stored
    value and commits on release; it does not write to the device. When the step's devices report their own range
    the slider is the device page's (D-115, 2026-11-09): one device's range or the range several share (narrowest
    bounds, coarsest step), snapping and ticks, a temperature with its number field in the Mac's unit at the display
    step while the Flow stores °C to one decimal; "Any device" or a device without a range keeps the static bounds.
    A temperature always reads in the Mac's unit here, with or without a range (D-111 note 2026-11-09): without
    one it steps in whole display units and its number keeps one decimal; the Flow still stores °C.
  - **Mode (Device Action, D-95).** The first row: "Set state" · "Get state". Set state is the form above and stores
    no `mode` key; Get state stores `"mode": "get"`, has no "Set to", Transition or Verify rows, offers "Any device"
    and several devices in the Device field, and lists every capability the devices report, not only the settable
    ones. A line under the rows states the failure rule: one device, "If the device does not answer within 5 seconds,
    this step fails."; several devices or "Any device", "A device that does not answer within 5 seconds gets an empty
    value and an error; the step still succeeds." (`ActionSchemas.getSingleNote`, `getListNote`). Switching mode is one
    undo step and removes what the other mode cannot use (`CapabilityChoice.edits(choosingMode:in:devices:)`). The
    canvas reads "Get · Humidity · Bathroom Climate", "· 3 devices" or "· Any device", with the device warning first
    ("Missing device · Get · Humidity").
  - **For each (Store).** A template row above Row, "For each", help "Writes one row per item of this list. Inside the
    row, {{ item }} is the current one." (`StoreConfig.each`; insert and upsert). `item` is offered in the Row's
    autocomplete only while "For each" is set (`StoreConfig.hasEach`).
  - **Fires when (Device Event).** The choices are only those that fit the capability's kind of value, in its words
    (Motion / Clear, It becomes Secured, It rises above, Single press, …); on/off and named states fold the value into
    the choice and need no second field; numbers get a Threshold or a Range ("is between") with the unit, in number
    fields 56 pt wide. "Only if changed" does not apply to a button, which fires on every press. One sentence under the
    row says when the Flow starts, with the device's name and, for numbers, where the reading is now ("Starts the Flow
    when Entry Motion reports motion.", "… It is below that now."). Threshold ("rises above", "drops below", "is above",
    "is below") and Value ("becomes exactly") on a number capability have the `{{ }}` button of "Set to" (D-92); "is
    between" and text values have none (the former stores a pair of numbers). A trigger's value is otherwise never a
    template, and a threshold template cannot refer to anything: it is worked out once, when Sereno starts watching
    the device, with no event (`DeviceTriggerRegistration.parse`), so the line under the field says so, the sentence
    under the row has no "now" clause, and validation warns with `trigger_value_reference`. The `{{ }}` state of the
    Threshold / Value, and the number brought back when it is turned off, are kept per capability
    (`ThresholdTemplateMemory`). Whether its
    value row is a text field or number field(s) is decided when the row appears and when the step, the capability or
    the condition changes, never on a keystroke, so a field is not swapped under the cursor (a Flow from before may hold
    text there, and it stays text).
  - **Held for (Device Event, D-136).** A duration row after Debounce ("10m", "1h30m" or seconds; help "Fires once
    the condition has held this long. Leave empty to fire at once."); disabled, with the reason as its help line,
    under Changed, a crossing or a button unless a value is already stored (so it can be cleared). On the canvas the
    trigger's sentence ends "for 10 min" ("Toilet Light · On / off becomes Off for 10 min").
  - **Condition that does not fit.** A saved condition that does not fit the capability is listed marked "(does not
    fit)" and explained under the row ("… does not fit Humidity, which is a number. The Flow still uses it as saved;
    choosing another condition replaces it."). It is never rewritten silently, and no summary sentence is shown for
    it.
  - **What resets when the capability changes.** On a Device Event, if the stored condition no longer fits the new
    capability it resets to "It changes" and its value is cleared; if it still fits it is kept, and so is its value
    when the value still suits the condition. On a Device Action a "Set to" literal the new capability rejects (On to
    Brightness) is removed in the same edit, so "Set to is required." shows; a template is kept. A capability pick and
    a device pick follow this one rule, and either is one undo step.
  - **States.** Loading ("Loading devices…", no capability line); no longer in this Home (the last known name when
    there is one); choose a device (an import's open device: the Device field's line gives the import sentence once
    and "Jump to first ›" goes to it, D-137).
- **Live sliders (D-96).** A control that writes a continuous value to a device (brightness, colour temperature,
  position, hue and saturation on the device page) shows the dragged value at once; while dragging it sends writes
  latest-wins, one in flight and at least 100 ms apart per device and capability, also across separate drags (a newer
  value replaces one not yet sent, never a queue); release always sends the final value, and a value the user released
  (a switch or a choice is its own release) is still sent when Devices is left right after, while the waiting value of a
  drag not yet released is dropped; no control is locked while a write is verified, and after a write the control always
  goes back to following the device; a failed write returns the control to the value the device reports and shows the
  error, but a failure no longer on screen shows nothing and does not hold back a newer value. The inspector's "Set to"
  slider is not one of these: it edits the Flow, not the device.
- **Template editor:** monospace 12 pt. `{{ … }}` renders as a pill: resolved = `accent` on `accentSoft`;
  references a slug that exists but is not upstream on the executed path = `textTertiary` on `surfaceActive`
  with tooltip "branch did not execute, resolves to null"; unknown slug, path, or filter = `warning` on
  `warningSoft`. Hovering a pill shows the resolved sample value and its JSON type. Phase 1 pills are atomic:
  one caret position per pill, ⌫ removes the whole pill, and pills wrap as a unit. (The mockup renders pills
  through a textarea overlay, which can break a long pill across lines; that is a mockup limitation.)
- **Validation (D-137, replaces the banner):** see "Problems" above. Rules: `is_null` / `is_not_null` hide the
  right-hand side.
- **Autocomplete (§11.7):** opens when `{{` is typed, anchored at the caret. Roots in order: `trigger`, upstream
  slugs nearest first, `flow`, `now`, `env`, `credentials`. Each row shows path, sample value (truncated), and a
  type badge. Keys: ↑↓ move · → or `.` drill in · ← back · ↩ or ⇥ accept (inserts `{{ path }}`, adding the closing
  braces if missing) · ⎋ close. Typing `|` after a path lists the PRD §8 filters with signatures. With no run
  data, items come from the type's declared output shape and are labeled "declared shape"; a shape of `any`
  admits any sub-path.
- **Sample event:** JSON tree of the last input context with search; clicking a key inserts `{{ path }}` into the
  focused template field (or copies it when no field is focused).
- **Test this action:** uses the last input; 400 ms simulated run in the mockup; result panel shows output or the
  error event. Downstream actions fall back to declared shapes after a failed test.
- **Multi-select** (mockup 01): "N actions selected" summary with bulk Enable / Disable / Delete.
- **Template-language semantics surfaced by the mockup, to lock in the Phase 1 spec:** bare rule sides are typed
  literals per PRD §8 (`true`, `false`, `null`, numbers; quoted text is a string); `==` / `!=` are loose across
  number and numeric-string (`60 == "60"` passes) because HTTP and HomeKit values arrive as either; ordering
  comparisons are numeric when both sides parse as numbers, otherwise string comparison (so `18:51 >= 18:49`
  works). Rule verdicts re-evaluate on every edit.

## 9. Runs and events drawer (PRD §11.8)

Validated in `mockups/03-run-and-events.html`.

- **Drawer:** bottom, default 260 pt, resizable by dragging its top edge, ⌘3 toggles, height remembered. Three
  panes: Runs (300 pt) · Steps (260 pt) · Event (flexible). Shown only in the Flows section (D-76): other sections
  hide it and keep its remembered open state and height; ⌘3 and the toolbar toggle are unavailable there.
- **Run row:** status glyph (✓ success `success`, ✕ error `danger`, spinner running `accent`, ⚠ aborted
  `warning`), primary line = start time ("7:42 PM", "Yesterday 10:10 PM", "Sep 15, 10:03 PM"), secondary line =
  trigger name · duration. The running run's duration ticks live. Filters: status chips (multi), date (Today / 7
  days / All, default All), action type (types that executed in the run).
- **Selecting a run** drives the canvas: executed nodes `.is-on-path`, others dimmed to 35%; edges on the path
  `accent`; the edge into a failed node `danger`; an aborted step's incoming edge dashed `warning`; the live run's
  active edge animated. Each node shows its execution status in the badge and its duration in a small label. A
  failed node shows the error message in its footer; hovering the badge shows `code: message`.
- **Steps pane:** the run's executions in graph order with status dot, name, duration. On run selection the
  most relevant step is auto-selected: the failed step (Error tab), the aborted step, the running step, else the
  last executed step (Output tab).
- **Event pane:** Input / Output / Error tabs. JSON viewer: `json.*` colors, per-node collapse, expand/collapse
  all, search that filters and highlights, click a value to copy it, click a key to copy `{{ slug.path }}`,
  Tree/Raw toggle, payloads over 256 KB truncated with a "Show more" marker (PRD §9.1).
- **Run Command in the Event pane (D-167).** Input tab: the rendered params as the JSON tree, then "Ran:
  ookla_speedtest --server-id=1234" in monospace (argv joined by spaces, an entry with a space in single quotes).
  Output tab: one summary line above the tree, "ookla_speedtest · exit 0 · 31.2 s", or "ookla_speedtest · failed ·
  exit 2 · 0.4 s" (or "exit status unknown"); the stderr tail sits in an "Error output" disclosure, marked "(last
  8 KB)" when cut. Error messages follow the `command_*` codes in D-167. Automation health (D-124) lists a Flow
  whose command is not Ready as "Script needs approval", "Script changed" or "Script missing".
- **Test this action:** from the toolbar, node menu, or Event pane; a sheet states which run's input is used;
  the node badge pulses while running; the result (output or error event) replaces the Event pane. Test results
  are not stored as executions of the run (Test ≠ Run) and clear when another run is selected.
- **Re-run with this event** clones the run's trigger event into a new run, which animates through the path and
  is selected. The toolbar Run button does the same with a synthetic trigger event.

## 10. Sidebar, devices, data, settings (PRD §11.1, §11.9, §9.3, §12)

Validated in `mockups/04-flows-list-and-devices.html`. This section supersedes the inline-sections sidebar
stub in mockup 01.

**Section list-page header (D-78).** Dashboards, Devices, Data and Credentials share one header row (`SectionListHeader`), left to
right: title · search field (fixed width, magnifier, "Search <plural>") · the Filter button (D-103), then filter
popups at natural width, if any · flexible space · count ("No <plural>", "1 <singular>", "N <plural>", "M of N
<plural>" only while narrowed) · secondary actions · the primary "Add <noun>" button.

**Table filters (D-103).** Every section table filters the way an open Data table does, with the same controls
(`Controls/TableFilter/`): "Filter" opens the editor (Column, an operator from the column's type, a value, two for
"between"; ⎋ closes it, ↩ applies), each filter is a chip in a "Where" row under the header, shown only while one is
set (click to edit, × to remove, "Clear" for all), and filters AND with each other, the search and a table's own
controls. Section tables hold their rows in memory and match with the Data table's SQL rules (`TableFilterMatcher`:
text "is" exact and case-sensitive, "contains" / "starts with" case-insensitive for ASCII, empty = none or "", a
missing number, date or boolean matches no comparison, between inclusive, "last 24 h" counts back from now); a value
the column cannot read is refused in the editor with FlowStore's message ("“abc” is not a number (filter on Rows).").
A cell that lists several items matches when any item does ("Capability contains Humidity"), and "is not" / "is
empty" when none does. Filterable columns, titled as the headers read:
- Devices: Name, Room ("Unassigned" for none), Type, Capability (each capability's name), Controls and Readings (each
  reading as written, "Brightness 75%"), all text; Reachable (boolean); Last seen (date). The bar has no Room, Type
  or Capability menus (D-104): Room and Type are filtered from their column headers (D-106, below) or from Filter;
  Capability, which has no column, only from Filter. The unreachable chip stays and is independent of the chips.
  A Capability filter that names exactly one capability leads the Controls / Readings cells (below).
- Credentials: Name, Kind (by its label), Created, Last used (never used is empty), Referenced by (number). No column
  or search ever sees a secret (ADR 0019).
- Data overview: Name (as shown), Rows, Size (number, in bytes; the value field says so), Last write, Retention
  (text as shown; a built-in table's "—" is empty), Created, Written by (the slugs as shown), Built-in (boolean).
- Dashboards list: Name, Panels (number), Last updated (date), Description (a blank one is empty).
Filters stay where the search stays (Devices and Data for the window, D-101; Credentials and Dashboards with their
models), are not persisted and are not part of a Back / Forward place. An empty result shows the table's "No
matches" state, naming the search, the filters or both.

**Header menus (D-106).** Every column that can be filtered has an Excel-style menu in its header; the Filter button
and its editor stay on every table, and the editor offers the same conditions and the same checklist
(`Controls/TableFilter/`). The Data table's headers (an open table, not a query result) and the four section tables
use one implementation (`TableHeaderMenuButton`, `TableHeaderMenu`, `TableHeaderMenuState`).
- *Button.* A filter glyph at the header's trailing edge. It shows while the pointer is over the header, while the
  header has keyboard focus, while its menu is open, and always while the column is filtered (accent-filled glyph).
  The rest of the header still sorts on a click (ascending first, a second click reverses, D-102).
- *Placement.* The menu opens below the header cell with its trailing edge on the button's trailing edge and
  extends to the left. Only when that would cross the table's leading edge does it align to the column's leading
  edge instead (`\.tableLeadingEdge`); it is then clamped to the window. The sort rows and every label are flush
  left inside it. It is drawn by `.tableHeaderMenuHost(_:)` in an overlay outside the table's scroll view, not by
  the system popover (on Catalyst that has an arrow and centres on its anchor).
- *Anatomy, top to bottom.* Two sort rows (the active one in accent with a trailing checkmark; text columns "Sort
  A → Z" / "Sort Z → A", numbers "Sort smallest first" / "Sort largest first", dates "Sort oldest first" / "Sort
  newest first", booleans "Sort false first" / "Sort true first"); the
  condition; "Search values"; "Select all" with the count of rows it covers; the checklist, one line per distinct
  value with its row count and an empty value as "(Empty)"; Clear, Cancel (⎋) and Apply (↩). A JSON column has
  "Has key" and no sort or checklist. A list capped at 200 values says "Showing 200 of N values. Search to find
  others." Ticked values beyond the cap are not listed as "0 rows", and "Select all" shows mixed unless the state
  of the unseen values is known.
- *Conditions.* Text: Condition ("None", then the operators of the type) with a value field. Numbers: the
  condition comes first and the value field has focus when the menu opens. Dates: Today, Last 24 hours, Last 7
  days, Last 30 days, then From / To (whole days, both ends included, either end may stay empty). "is any of" and "is
  none of" come from the checklist and sit beside "is" and "is not" in the Filter editor.
- *Ticks.* Nothing applies until Apply (the menu is staged, `TableHeaderMenuState`). Starting from all ticked and
  unticking some saves "is none of" those; clearing all and ticking some saves "is any of" those. "is none of" keeps
  the rows with an empty value unless "(Empty)" is in its list (Excel's blanks rule); empty means NULL or "". A
  list of more than 1 000 values is refused (`RowQueryError.tooManyValues`). A search whose results are capped
  (more than 200 values match) refuses Apply and says "Showing 200 of N matching values. Type more to narrow them
  before you apply." (unseen matches have no defined tick state, so the menu does not fetch more). Apply (or ↩)
  pressed while a search is still loading waits for that search's answer, then applies; the hint reads
  "Searching…" and typing again withdraws the waiting Apply.
- *What the list shows.* Only the values still present under the filters of the other columns and the quick search,
  each with its row count; the column's own filter does not hide its own values. A list cell (Controls, Readings,
  Written by) ticks by item and a row matches when any item does.
- *Matching details.* "Search values" and the quick search fold case with Unicode rules, in SQL and in memory
  (`sereno_lower`); the list's own order stays ASCII. A JSON object or array value in Device events' Value /
  Previous menu is listed by its stored text and ticks exactly its rows. Number lists keep integers beyond 2^53
  exact, and a number search matches the label shown. Text in a date column that is not a date is listed as
  written and can be ticked (compared as written). Changing a condition in the Filter editor drops what the new
  condition does not take.
- *Days* (D-108, proposed). Every day is the user's local day, in the
  checklist (one line per day, written as the locale does), in
  "Today", in From / To and in "before" / "after" / "between" with a bare date (before D = earlier than that local
  day, after D = later than that local day, between A and B = the start of A to the end of B). A full timestamp with
  a zone is an instant; one without a zone is refused. Typed days accept `2026-11-6`, `2026/11/6` and the locale's
  numeric order (`TableDayInput`); an unreadable day shows a message under the field, and From after To is refused.
  Last 24 hours, 7 days and 30 days are rolling windows from now. "between" with one bare day and one timestamp
  keeps the order typed and swaps its ends only when the first end lies wholly after the second.
- *More than the menu shows.* The menu edits one condition and one checklist per column. Other filters on the same
  column survive Apply and are named under the list ("2 more conditions on this column, edit them in Filter.").
  Clear removes every filter on the column.
- *Chips.* A filter made in a menu is an ordinary chip in the "Where" row: "Room is any of Kitchen, Den +2", "Type is
  none of command", "Time today", "1 Nov – 6 Nov", "Time before 6 Nov". Clicking a chip reopens its column's header
  menu; for a column with no header menu (Devices Capability, Reachable; the Data overview's Built-in) or a hidden
  one (Type in a narrow window) it opens the Filter editor.
- *Keys.* ↑ ↓ move through the menu's rows, Space ticks the highlighted value, typing goes to "Search values", ↩
  applies, ⎋ cancels. While the menu is open the Data table's key commands are off whatever had focus before
  (they read the menu, never a text-editing flag), and the section tables handle keys only while their grid has
  focus. The bare "?" (help) also stands down while the menu is open or a section / Data search field has focus;
  other text fields (the Filter editor, the device and capability pickers, Settings) do not report yet (PLAN open
  item). Closing the menu returns focus to the
  header button if it was opened from the keyboard, else to the table. An open menu does not block Back / Forward;
  leaving the place, opening a row or presenting a sheet closes it. No shortcut opens a column's menu, and the
  header buttons are probably reachable by keyboard only with macOS Keyboard navigation on (PLAN open item).
- *Loading.* The menu draws at once ("Loading values…"); the checklist loads off the main actor and an answer is
  used only if it answers the menu's current question. A read that fails says "Could not list this column's
  values." (never the raw error); a read cancelled by more typing or a closed menu is quiet.
- *Position.* The menu's top is always under its header; the value list shrinks to the room left, never below three
  rows (`Metrics.HeaderMenu.minListHeight`). It closes on a window resize, when its button moves (sideways scroll,
  column resize) and when its column leaves the table. Each opening has its own identity: a menu opened over
  another starts from its own column's state.
- *Per table.* Devices: Name, Room, Type, Controls, Readings and Last seen have menus; an unreachable device is
  listed under the day it was last seen, a never-seen one under "(Empty)". A menu "is any of" that names exactly one
  capability leads the Controls / Readings cells (the leading-capability rule below); the sort never changes.
  Credentials: all five columns; the lists hold names, kinds, dates and counts only, never a secret (ADR 0019). Data
  overview: all seven columns except Built-in (Filter only; it is the pill after the name). Dashboards list: all four
  columns. An open Data table: every column; a query result, which has no filter row, has the sort rows only.
- *How a row opens.* Devices, the Data overview and the Dashboards list open a row on one click; Credentials opens
  its Edit sheet on a double click (one click selects). ↩ opens the selected row in all four. (D-107, proposed; see
  PLAN "Awaiting the owner".)

**Quick filter (D-141, proposed).** Right-clicking a cell of a filterable column (every table above, Settings ›
Custom capabilities and an open Data table; not a query result) puts two lines at the top of the row's context menu,
above a divider: "Filter for “Hallway”" adds *Room is Hallway* as the Filter button would (an ordinary chip), and
"Exclude “Hallway”" adds *Room is not Hallway*. Numbers use = / ≠, booleans is true / is false (Exclude the
opposite), a date its local day ("on"; no Exclude), an empty cell is empty / is not empty ("Filter for empty cells";
the checklist's "(Empty)" on a column without "is empty"). A cell that lists several values (Controls, Readings)
offers one "Filter for" submenu, a line per value by its checklist key, and no Exclude. A column with a checklist
filter (is any of / is none of) has that list edited instead: Filter for narrows it to the value, Exclude unticks the
value. A line that would change nothing is left out. The quoted value reads as the checklist shows it,
middle-truncated to 40 characters (`QuickFilter.titleLimit`). The rest of the row menu stays as it was, below the
divider; a column that cannot filter shows no lines and no divider (`Controls/TableFilter/QuickFilter.swift`).

- **Sidebar (240 pt, source list):** navigation rows at the top — Dashboards, Flows, Devices, Data, Credentials
  (`AppSection` order) and Runs — then the Flows list, which is always present because Flows are the primary
  object. Dashboards / Flows / Devices / Data / Credentials switch the main area; Runs is not a section: it switches
  to Flows and opens the runs drawer (§9) in all-Flows mode (D-26, D-76). Pinned to the bottom: a
  Settings row (highlights like any other row and shows Settings in the main area; ⌘, does the same; there is
  no gear in the toolbar) above the HomeKit health pill (green "Connected · N devices", amber "Reconnecting…",
  red "Not authorized"), which opens Settings › HomeKit. Selection is the filled accent row when the list has
  focus and `surfaceActive` when it does not.
- **Home picker (D-157, D-158, D-162; ADR 0041 §2).** With more than one home, a popup button sits above the
  navigation rows: `house` glyph, the selected home's name (semibold, middle truncation), a "Shared" or "Missing"
  `BadgePill`, and a `chevron.up.chevron.down`. Its menu lists HomeKit's homes by name (the selected one checked,
  "— Shared" after a shared one), then a "Missing homes" section. ⌘⌃1…⌘⌃9 pick the first nine; ⌘K offers "Switch to
  <home>". The choice is stored (`homes.selected`) and scopes Devices, the Flows list, the Runs drawer ("All Flows in
  <home>"), the Dashboards list and the palette's Flow and device results; it never changes what runs. Opening
  anything of another home (a run, a notification, Back / Forward, a device page) switches first; a Flow or device
  page of the other home closes when the picker moves. With one home or none the picker is absent. The one-time
  homes notice (D-161) is a bordered banner between the Flows header and the list, with a close button and
  "Review". The inspector's Flow settings show "Home · <home>" under the slug line.
- **Flows list:** search field (⌘F when the sidebar has focus), sort menu (name · updated · last run; default name),
  "+" (⌘N). Row: status dot (last run: ok / error / running / never), name (dimmed when disabled), relative time
  or "Running…" on the right, tag chips below. Double-click renames inline. Context menu per §6. A disabled Flow
  (D-179) shows a "Disabled" pill right after its name (`fsXS`, `textSecondary`, no fill, `borderStrong` hairline,
  `r.pill`: the outlined `BadgePill`, so it never reads as a tag chip); an enabled Flow shows no pill. Its name and
  relative time are dimmed to `FlowRow.disabledTextOpacity`, and its dot is the grey `borderStrong` ring alone
  whatever the last run was, so a green dot never reads as "on". Every dot has a tooltip and spoken label: "Last run
  succeeded 9 min ago", "Last run failed …", "Last run was stopped …", "Running now" or "Never run"; the row's
  VoiceOver label is "<name>[, disabled][, home missing], <that text>".
- **Devices view (§11.9; D-80 to D-86, D-104, mockup 05).** A readings table that opens a device as a full page.
  - *Header* (D-78, D-104): title "Devices", search, Filter (D-103) with its "Where" chips under the bar, then
    the "N unreachable" chip (a `danger` toggle that filters to the unreachable devices; shown only while N is above
    zero), the count and the primary "Add device" button. Devices are never added here: pairing happens in Apple Home
    (PRD §3 C3) and new accessories appear automatically when HomeKit syncs. "Add device" opens a short sheet that
    says so, with "Open Home app" and "Re-sync now" buttons, so nobody hunts for a "+" that cannot exist. (If the
    Phase 1 spike on `HMAccessorySetupManager` succeeds, this sheet becomes the pairing entry point.)
  - *Columns:* Name (type glyph, then name) · Room · Type · Controls · Readings · Last seen; sortable, values live.
    This table sets the look for every section table (§12, D-102, D-106).
    Every capability is a reading: its glyph and its value as written everywhere else ("72%", "Secured"), with the
    capability's name in the tooltip and the spoken label. Controls holds the twenty writable capabilities (D-109;
    the table is ADR 0034 §2), Readings the other standard ones with Battery last and Low battery beside it, in
    `Capability.standard` order (ADR 0034 §3). Names and state words are Apple Home's (D-110). Temperatures read in
    the Mac's locale unit with the unit printed, "70.3 °F" or "21.3 °C", while the value underneath stays °C
    (D-111).
    A cell shows whole readings only, as many as fit, then "+N"; hovering "+N" lists every reading with its name.
    Characteristics with no standard capability are neutral text, never a warning chip: HomeKit's own name when it
    gives one ("Rotation Speed 40%"), the rest counted ("+2 other"). Clicking a reading opens the device's page on
    that capability; clicking the row opens it at the top. The table never writes to a device.
  - *Reachability* is never a bare dot. A reachable row shows its last-seen time; an unreachable row shows a warning
    glyph and "Unreachable · 2 d ago" in `danger` in Last seen, with its last known values dimmed.
  - *Other accessories.* Accessories of unknown type with nothing standard to show (hubs, unrecognised accessories)
    close the table under a group "Other accessories (N)", collapsed by default. Search and filters include it and
    open it on a match. Whether the user opened or closed it is remembered across launches
    (`ui.devices.otherAccessoriesExpanded`, D-100).
  - *Leading capability* (D-104, replaces the Capability menu of D-86). While the Filter chips include a Capability
    filter that names exactly one capability of the table (operator "is", or "contains" matching exactly one
    capability name), that capability's reading leads its Controls or Readings cell, and when the user sorts that
    column it orders by that capability's value. Zero or several named capabilities, or "is not", lead nothing. A
    filter never changes the sort column or direction; only a header click does (D-102).
  - *Narrow rule.* Below 1100 pt of table width the Type column leaves (the glyph before the name stays, and Type
    stays filterable through Filter) and the unreachable chip shortens to the glyph and N; the same width tightens
    the device page (below).
- **Device page (D-85, mockup 05 "Chosen design").** A device opened from the table takes over the Devices section
  in place of the table, not beside it; there is no sliding panel.
  - *Header:* the breadcrumb "Devices › name" (the first crumb returns to the table; tooltip "Back to the table
    (Esc)"), "N of M" with previous and next buttons (⇧⌘[ and ⇧⌘], D-101; tooltips name them), and the primary
    "Create Flow from this device". N of M is the device's place in the table as it is shown: searched, filtered and
    sorted, the "Other accessories" group last. Previous and next stop at either end, and are off while the device is
    not in the current filter (the page stays open). Opening another device with them replaces the page (and its
    Back / Forward entry, D-101); the table keeps its state.
  - *Identity line:* the type glyph in a tile, then "Light in Dining Room · Reachable, last seen just now", or the
    unreachable state in `danger` with its warning glyph. Banners above the card say why controls are off for an
    unreachable device ("Sereno cannot reach this device …") or while HomeKit is not connected, and, for an other
    accessory, that its characteristics are shown as HomeKit sends them and cannot be set.
  - *Capability card.* Columns Capability · Now · Changed · Used in · menu, in three sections, each a band with its
    name, a count and one line saying what a Flow can do with them (empty sections are left out):
    Controls ("A Flow can set these, and can start when they change."), Readings ("A Flow can start when these
    change."), Other characteristics ("Not standard capabilities, shown as HomeKit sends them. A Flow can start when
    one changes."). Now is the value, and for the writable capabilities (D-109) the manual control, rendered by type
    (switch for boolean, slider with unit for numbers, segmented for enums of two or three words, popup for longer
    ones, HSB swatch) with a "Verifying…" state until read-back confirms (PRD §7.2 A2). Sliders follow the drag
    (D-96) and write the device's step (D-113); a temperature slider shows the locale unit and writes °C (D-111). A
    slider runs over the device's own min and max (HomeKit's characteristic metadata), never past the capability's
    bounds, and snaps to the device's step counted from the minimum, the last half step reaching the maximum; with
    at most 20 steps a tick marks each (D-115). A temperature steps in a display step from the device's °C step
    (0.1 °C → 0.5 °F, 0.5 °C → 1 °F, in °C the step itself) and its number rounds to it ("69.5 °F" for 20.8 °C);
    a device that reports no step keeps whole-number steps and one decimal. A
    control the device's HomeKit implementation marks read-only reads "Read only" (D-113); a state the device
    reports but cannot take (a lock's Jammed, a security system's Triggered, Off on a heater-cooler's mode) is not
    offered. Controls are off, at 50% opacity, with the reason in the tooltip, while the device is unreachable or
    HomeKit is not connected.
  - *Changed column:* "Changed 2 min ago" from the device event log, "No change recorded" when the log records the
    capability but holds none, nothing while the log is off or leaves that capability out; a manual write's
    "Writing…", "Verifying…" or outcome replaces it until done. The outcome is checked against the value the write
    returned (snapped to the device's step), not the slider's number: "Verified · 25%" in `success`; a read-back that
    is another number, and not the value before the write, means the device rounded it (the value moved): "Rounded
    to 25% by the device" in tertiary text, the control moves to it (D-114). "Not verified · read back 20%"
    (`warning`) is for a read-back equal to the value before the write (the device ignored it), a failed read-back
    or a mismatch that is not a number. *Used in column:*
    "1 Flow", "2 Flows" or "—".
  - *Row menu* (a button at the end of each row; items that do not apply are hidden, not disabled): "Create Flow when
    *Capability* changes…"; then "View history in Data" (while the log is on or holds rows of the capability on this
    device); then "Leave out of the device event log…" (while the log is on; once left out it reads "Record
    *Capability* in the device event log" and applies at once, and leaving the page does not undo it); then "Copy slug"
    ("Copy characteristic ID" on an other characteristic). The three kinds are Flow, device event log and copy.
  - *Leaving a capability out* (D-97) asks first, because the exclusion is one setting for the capability on every device
    and the menu sits on one device's row: "Leave *Capability* out of the device event log?" / "This applies to
    *Capability* on every device, not only *device*. Sereno stops recording its changes at once. History already
    recorded stays until retention removes it. You can record it again from this menu or in Settings › Advanced." with
    Cancel and "Leave out". ⎋ cancels once.
  - *View history in Data* (D-98) switches to Data › Device events with the grid reset, newest first, filtered to this
    device (matched by device id, so two devices with one name are not mixed) and this capability. The filters are
    ordinary filter chips, removable, and read in product words ("device is Dining Lights", "Brightness"), never the
    device id. A filter on a real capability also carries a bound `kind = state` condition (state rows are the only ones
    that name a capability), so the query seeks the device-log index on the capability too; there is no third chip.
  - *Used in Flows* (beside the card, below it under 1100 pt, next to Details): the Flows that use this device as a
    Device Event trigger or a Device Action target, each opening that Flow, with "starts on Motion", "sets On / off
    and Brightness", "· Flow is off"; "Not used in any Flow yet." with Create Flow when none do. A Device Event on "Any
    device" does not count. *Details:* Room, Type, Last seen, then Manufacturer, Model and Firmware where
    HomeKit reports them (a row is absent otherwise; `Device.Hardware`; no serial number), then the device ID in
    monospace with copy; an other accessory adds "Copy accessory details" (types and names only, never values).
  - *Narrow rule:* below 1100 pt the card's columns tighten and Used in Flows and Details sit side by side under the
    card instead of beside it.
  - *States:* a device that leaves the Home while its page is open returns to the table with a notice ("*Name* is no
    longer in this Home."); a reading clicked in the table scrolls to its row and highlights it for 2 s.
  - *Return:* ⎋ or the first crumb returns to the table exactly as it was left (search, filters, sort, scroll), with
    the last device's row still selected (D-99).
  Manual control also lives only on the page (PRD §11.9), with "Create Flow from this device" (sheet: capability +
  condition → new Flow with a Device Event trigger). Pairing is never offered here.
- **Credentials view (§5.5):** a top-level section, not a Settings pane, because every HTTP action depends on it.
  Table: a section table (§12, D-102): Name (mono) · Kind (API key / Bearer token / Basic auth / Custom, where Custom is any secret value; OAuth 2.0 · <provider>, D-117) · Created · Last used · Referenced by (N
  actions, click to list them). Every header sorts: Name ascending by default; Kind by its label; Created and Last
  used treat "—" / "never" as the oldest (first when ascending); Referenced by by count. A row opens its Edit sheet
  on a double click (one click selects; ↩ opens the selected row). Every column has a header menu (§10 "Header menus"). Header row per D-78 (title, search, count, then "Add credential" (D-73); sheet: name with slug validation, kind, secret field
  that is write-only and never shown again, optional note); row menu: Edit · Reveal usage · Delete… (blocked
  with an explanation while referenced). Secrets live in Keychain and never appear in exports, logs, or the UI.
  - *OAuth 2.0 kind (ADR 0035; D-116 to D-118, Proposed).* A fifth kind for APIs that hand out expiring tokens
    (Gmail first). The sheet shows, for this kind only: Provider popup (Google, Custom), Client ID, Client
    secret (write-only; optional under Custom), Scopes (filled from the provider, editable) and, under Custom,
    Authorization URL and Token URL (https only). Saving stores the credential as needing a sign-in. **Sign in**
    (primary button) opens the provider's page in the default browser; the sheet's status line reads "Waiting
    for the browser…" with Cancel (5 minutes at most), then "Signed in · the token refreshes automatically", or
    a plain-words failure ("Sign-in cancelled", "Sign-in timed out after 5 minutes", "The provider refused the
    sign-in", "Port 8644 is in use by another app; quit it and try again"). Never a code, token or account.
    In the table the kind reads "OAuth 2.0 · Google"; a row that needs a sign-in carries a "Sign in again"
    `BadgePill` after its name in the warning colours (the D-75 pill pattern), and its row menu starts with
    "Sign in…" / "Sign in again…". Flows use it as `Authorization: Bearer {{ credentials.<name> }}`; the Webhook
    trigger's Secret popup does not list it. A token that cannot be refreshed fails the action with
    `credential_needs_sign_in` ("<name> needs you to sign in again. Open Credentials and choose Sign in.") or
    `credential_refresh_failed` ("Could not refresh the sign-in for <name>; the action will try again on its
    next run."), shown in the Runs drawer like any other error. How-to: `docs/guides/google-oauth.md`.
- **Data tab, Built-in tables (D-57, D-75, ADR 0030, shipped 2026-10-30):** the overview is one flat table (D-75): built-in
  and user tables are sorted together by the active column (name ascending by default; the Name column orders by the
  shown title), under one pinned column header with no section headers. A built-in row carries a small "Built-in"
  pill (`BadgePill`: `surfaceRaised` fill, `textSecondary` text, `r.pill`) after its name. The first built-in is
  "Device events" (`builtin_device_events`; columns: observed at, device, room, capability, value, previous, kind).
  Its table view header carries a read-only chip. Grid, filters, sort, CSV/JSON
  export and query mode work on it; New table, Import, Rename, Delete, row edits and "promote to column" are hidden.
  Query mode also reads `builtin_device_events`. Two more built-ins follow the same rules (D-57 note 2026-11-15,
  ADR 0031 §3 note): "Flow runs" (`builtin_flow_runs`, newest first; columns: started at, Flow, status, duration
  (ms), trigger, trigger type, steps, retries, failed step, error code, error message, error action, finished at,
  Flow enabled, Flow slug, trigger slug, with `flow_id` and `id` hidden) and "Flows" (`builtin_flows`, by name;
  name, slug, enabled, trigger type, last run at, last run status, runs and failures in the last 24 h, version,
  created, updated, with `id` hidden). Timestamps are date columns, counts and the duration numbers, `enabled` and
  `flow_enabled` booleans. Their overview rows show the row count, the oldest and newest timestamp and no size;
  opening a row opens the grid only (a run's steps stay in the Runs drawer). While the tab is open, row counts, size and an open
  built-in page (outside query mode) reload when the recorder flushes a batch or a prune deletes rows (bursts
  within 250 ms coalesce, so a new event shows within about 1 s), with a 30 s safety reload.
  Settings › Advanced has a "Device event log" group: a switch, retention in days, a size cap in MB and the
  excluded capabilities. Exclusions are picked, never typed (D-62), and the settings row shows state while a
  picker shows options (D-71): the "Excluded capabilities" row lists only what is excluded, as removable chips
  labelled with display names ("None" in `textTertiary` when empty), followed by an "Add exclusion…" secondary
  button. It opens a popover with a search field (matching label, device name, room and slug) over collapsible
  sections, each header carrying its row count: Standard (the twenty standard capabilities, two columns, expanded),
  one section per device that carries other characteristics ("Eve Energy · Living room", sorted by name,
  collapsed), and "Seen in the device log" for non-standard slugs no live device carries (collapsed). Rows are
  checklist rows; checking one excludes it at once, and the group's Save persists as before. A non-standard
  characteristic is labelled with HomeKit's own characteristic name when the accessory provides one ("Elevation",
  the short type beside it in `textTertiary`, and in the chip tooltip), else "Characteristic 1B1515F2" (the first 8
  characters of its id, no vendor or Apple special case, D-83, D-89); the group is called "Other" ("Other
  characteristics" in the hint under the row); names are never invented. Settings › Advanced saves only the
  exclusions changed in that pane, applied to the current list, so a capability left out from a device page in
  another window is not undone. The log's kind markers (`reachable`,
  `device`) are not capabilities and never appear.
- **Data tab (§9.3, expanded 2026-09-27 — see D-33):** built for people who work with data.
  *Overview* is a section table (§12, D-102): Name · Rows · Size · Last write · Retention · Created · Written by
  (Flow/action slugs); every header sorts (Name ascending by default), a row opens its table on one click, as a Devices row opens its page (↩ also opens); every column but
  Built-in (a pill, not a column) has a header menu (§10 "Header menus"); searchable, with the header row of D-78 ("Import…" (CSV/JSON with preview and inferred types) as the secondary action, then the primary "Add table" (D-73)), and a row
  context menu (Open · Export… · Rename · Delete…).
  *Add table*: name plus optional typed columns (text / number / boolean / datetime / json). A user table is
  `user_<name>(id, data JSON, created_at, updated_at)`; each declared column becomes a generated column extracted
  from `data` (`json_extract`) with that type affinity and an index, so filters and sorts on it are fast and it
  shows as a first-class grid column. Undeclared keys still live in `data` and are inferred from the first row
  written (PRD §9.3); rows missing a declared key read NULL. `json` type means "keep nested, no generated column".
  *From CSV file…* (D-74), a secondary button under the name, opens a CSV or plain-text file and fills the sheet from it: the name from the file name, one column per header cell (snake_case,
  repeats `_2`, reserved names `_value`) with its type inferred from the first 1 000 non-empty cells (all
  true/false/yes/no/0/1 → boolean, all numbers → number, all ISO 8601 → datetime, else text; leading-zero codes
  stay text), editable like any column, plus "N rows · M columns" and a 20-row preview. Reading runs off the main
  actor with a spinner and Cancel. Ragged rows and cells that fail an overridden type are listed with row numbers
  and disable Create; Create makes the table and inserts every row in one transaction (at most 50 MB and 200 000
  rows), opens it and toasts "Added <table> with N rows".
  "Promote to column" on any key inside a JSON cell (or in the Columns popover) performs the same operation after
  the fact: declare type, add the generated column and index, keep the data in place.
  *Table view*: breadcrumb `Data › <table> ▾` (the name is a popup to switch tables) with row count, size and last
  write; toolbar with Filter chips (`column · operator · value`, operators per column type), quick search across
  columns, Columns popover (show/hide, reorder, pin id), Density (Compact/Comfortable), Query toggle, Export
  (CSV/JSON, filtered or all). Grid: sticky header, click to sort and ⇧-click for secondary sort with order
  numbers, resizable columns, frozen `id`, JSON cells collapsed to one line
  with in-place expand and Copy JSON, multi-row selection with ⌘C as CSV, ↩ opens a row-detail sheet, Delete
  rows… behind a confirm sheet; footer with range, filtered count, page size (25/50/100/500) and paging.
  The Data grid and the dashboard table panel draw the section tables' look (D-102, tokens `Metrics.TableLook`): a
  40 pt header with no fill and no rule, titles in 11 pt semibold accent with a 9 pt chevron after the sorted
  column's title (a secondary key's order number in tertiary); the header shows the column name only, no type tag
  (D-170, 2026-12-06; it was drawn in tertiary beside the title until then): the type is the header menu's first
  line, in tertiary ("Number column"), and the Columns popover's tag; 28 pt rows (Comfortable 36) of
  body text, first column primary, others secondary, NULL tertiary; tabular digits for id, numbers and
  timestamps, monospace only for JSON (12 pt); 1 pt `border` separators starting under the first column's text
  (34 pt in), no column lines, no hover fill; selection is an accent fill with rounded ends from 16 pt in, text
  on accent. A query result and a table panel sort on a header click in memory (one key; ascending, then
  descending; numbers numerically, text case-insensitively, NULL last; `DataGridResultSort`); a table page sorts
  in SQL and takes ⇧-click secondary keys. An open table's headers carry the D-106 menus (§10 "Header
  menus"); a query result's headers only sort.
  *Query mode*: a monospace SQL editor (read-only `SELECT` against `user_*` tables, ⌘↩ runs) whose results fill
  the same grid; errors inline. Schema-aware autocomplete uses the same popover and keys as the `{{` reference
  autocomplete (§8): after `FROM` it offers tables, after `SELECT` / `WHERE` / `ORDER BY` / a comma it offers
  the columns of the tables in `FROM` with type badges, after a column in `WHERE` it offers operators, otherwise
  keywords and SQLite functions; ⌃Space opens it on demand. Schema comes from `PRAGMA table_info`. Saved queries
  and Grafana-style dashboards over these tables are Phase 2 and build on this grid and query surface; the
  first dashboards (§14) already read the same tables and `builtin_device_events`.
  *Retention (D-68):* the table view header has "Retention…" and the overview row context menu has the same item.
  It opens a sheet titled `Retention for “<table>”` with Keep forever (default), 30, 90, 365 days or a custom
  number of days; Save applies it (`UserTables.setRetentionDays`). Help text: "Rows older than this are deleted
  when retention runs, including Prune now. Keep forever never deletes." The overview has a Retention column
  ("Forever" or "N days", "—" for built-in tables). Retention runs at launch and from Prune now
  (`UserTables.applyRetention`). Settings › Advanced "Prune now" has the help text "Prunes runs, the device log and
  user tables by their retention settings."; its result line counts all three.
- **Settings (⌘,):** left tab list (190 pt) — General (Startup: "Launch at login" with an approval note and "Open Login Items…",
  "Menu-bar mode", "Show in Dock", enabled only while menu-bar mode is on (D-40); Power: "Keep awake", off by
  default (D-42); default theme system/light/dark; location; with more than one home "Sunrise and sunset per home",
  D-162), HomeKit (connection state, home name — or, with more than one home, a "Homes" group with per-home device
  and Flow counts and Primary / Shared / Missing pills, D-162 — last event time, subscription count,
  reachable/unreachable counts, "Re-subscribe all", "Open System Settings › Privacy & Security › HomeKit"),
  Custom capabilities (below, D-130), Approval channels (D-146 to D-148; its setup guides are `docs/guides/approvals-setup.md`), Notifications (permission state, test notification), Webhook server (enabled, bind 127.0.0.1 or 0.0.0.0 with an
  inline warning for LAN, port default 8642, base URL with copy), Advanced (retention days, size cap, prune now; "Export diagnostics…" saves a redacted
  `sereno.diagnostics` file, "Export everything…" saves a `sereno.backup` file without credential values; since
  D-127 it also holds every dashboard, `format_version` 2).
  Credentials moved out of Settings to their own section (see above). Connection state (HomeKit link) and per-device
  reachability are independent signals.
- **Security: Touch ID (D-133, ADR 0038; both Proposed until the owner has seen it).** Settings › General ends with a
  "Security" group holding one switch, "Confirm sensitive actions with Touch ID", on by default. When the Mac can
  confirm with neither Touch ID nor an account password the switch is hidden and one line of secondary text stands
  in its place: "This Mac cannot confirm with Touch ID or a password. Sensitive actions ask the usual confirmation
  only." Five gestures ask, each once, through the system dialog: turning on (or saving) a Flow that writes to a lock,
  alarm or garage door (a custom characteristic on such a device counts too); opening the webhook server to the network; Export everything and Export diagnostics;
  Delete credential; turning the switch off. Cancel does nothing: the switch stays off, the setting stays as it was,
  no file is written, the credential stays, and there is no toast or error line, since the dialog closing is the
  feedback. Everything else (Run now, Test, device writes, disabling or deleting a Flow, exporting one Flow) never asks.
- **Custom capabilities (D-130 to D-132, ADR 0037; Proposed, built, awaiting the owner's hands-on).** The D-130 to
  D-132 rows stay the full spec; this is the short form. *The pane* (Settings, between HomeKit and Notifications) is
  a `SectionGrid` in the D-102 look with the D-106 header menus, the D-103 Filter and search: one row per
  characteristic type UUID that a device reports or an alias names, unnamed rows first. Columns Name (edited in
  place), Characteristic (a click copies the UUID with the D-129 confirmation), Devices, Last value, Kind, Treat as,
  Writable (read-only here; a click opens the sheet). The ⋯ menu copies and pastes `sereno.capability_aliases`
  documents (⌘C / ⌘V, a keyboard copy toasts as D-129 says; ⌘C with an unnamed row selected copies nothing and
  says so; a paste defaults to Keep mine per row and arrives with Writable off). *The sheet* (440 pt,
  `.presentationSizing(.fitted)`) edits Name, Unit, Kind (Toggle, Number, Text, List), Treat as, Writable (under
  "Writes reach the real accessory.",
  disabled when HomeKit marks the characteristic read only) and Hidden; Treat as lists only matching standard
  capabilities and offers a control only once Writable is on; its help shows one line. A changed Treat as or Kind,
  or Remove name, that Flows rely on first lists those Flows in a D-105 confirm. *Where the name shows (D-132):*
  the device page's Other section with a "Custom" pill, "Name this…" on an unnamed row and "Edit custom
  capability…" on a named one (both open the Settings pane, without selecting the row); the Devices table's
  Readings cell shows a named alias as "<Name> <value> <unit>" and a treated one where the standard capability
  would sit, while unnamed and hidden customs, and the "+N other" count for them, no longer appear there; the
  pickers (last row "Name custom capabilities…"), the canvas subtitle, and the Device events table (slug in the
  tooltip). Nothing stored changes: slugs stay `custom(<UUID>)`. *Rows open to their devices (D-135):* a chevron
  before each Name (or → / ←) opens a nested table under the row, indented one chevron gutter: Device · Room · Value
  (the alias's rendering, else the raw value in monospace, "—" never seen), by device name; its rows are keyboard
  stops, ↩ or a double click opens the device page; with no device, one line "No device reports this
  characteristic now." The sheet's footer puts the Used-by line, one line truncated, above Cancel · Save.
- **MCP (D-139, ADR 0039; Proposed, built, awaiting the owner's hands-on).** Settings › MCP, after Webhook server
  and laid out like it, names no client as the thing being allowed and holds the groups Access ("Allow MCP clients
  on this Mac", Port, Status), Connect (the URL with a plain Copy, "Copy for Claude Code", "Copy JSON for other
  clients"), Token (masked, Reveal, Rotate behind a D-105 red confirm) and Activity, and asks for Touch ID on
  turning access on, Reveal, both connect copies and Rotate, never on turning it off or copying the URL.
- **Commands (D-163 to D-165, ADR 0042).** Settings › Commands (`SettingsPane.commands`, title "Commands", symbol
  `terminal`) sits after Approval channels and before MCP, deep links `commands` and `scripts`, laid out like
  Webhook server. Its intro reads "A Run Command step runs a script you put in Sereno's scripts folder. Sereno can
  list and run those scripts, never add or change them. Each script needs your approval before its first run and
  after every change." and the title row ends with a "How to write a script" text button that opens the
  `run-command` guide. *Scripts folder* is one row: the path in monospace with `~` for the home folder, "Open
  Scripts Folder" and a Copy Path `CopyButton`; with the folder missing the path is `textSecondary` and the button
  is disabled ("The folder doesn't exist yet. Step 2 below creates it."); with the bridge missing the group says
  "Run Command needs Sereno's macOS helper, which didn't load. Reinstall Sereno." in `warning`. The *empty state*
  is "No scripts yet" and four numbered steps (24 pt circles, the D-147 anatomy, no ticks): open the folder,
  create a script by pasting a copyable Terminal block that writes an example and runs `chmod +x`, approve it
  with Touch ID, add a Run Command step; under them "Sereno never runs this for you: you paste it, so you see
  what it does." The pane rescans on appear and on app activation; there is no Refresh button.
  *Scripts* is one 28 pt row per command file, sorted by slug: status dot, header name, slug in monospace
  `textSecondary`, status word, one trailing button and a ⋯ menu. Status words, first failing check wins: Ready
  (`success`, "Test run"), Needs approval (`warning`, "Approve…"), Changed since approval (`warning`, "Review
  changes…"), Not executable (`warning`, "Run chmod +x on it in Terminal." with a copy button), Invalid (`danger`,
  the parser's message with its line), Running… (`accent` spinner) and Still running (`warning`, "Timed out 3 min
  ago. Sereno can't stop it; quit it in Activity Monitor if it's stuck."). The ⋯ menu holds Reveal in Finder, Copy
  name and Revoke approval (no prompt; toast "Approval revoked for “Hello”"). Approve… is disabled when the Mac
  cannot confirm with Touch ID or a password. Selecting a row shows a detail group: Description, File, Parameters
  table, Output, Timeout, Approval (date and the first 12 hex of the SHA-256), Used by (links to Flows), Last run
  and lint Warnings ("Uses eval: arguments could run as code.", "$@ is not quoted: write \"$@\"."). *Test run*
  (Ready only) asks for required parameters in a small sheet, then shows "Exit 0 · 31.2 s", the output and an
  "Error output" disclosure. *Other files* (collapsed, hidden when empty) lists entries that are not commands
  with the reason ("Names can't have an extension. Rename it to speedtest.", "A link. Put a small script here
  instead.", "A folder."); hidden files are not listed.
  *Approve… sheet (D-165):* title "Approve “Ookla speed test”?", the message "Flows will be able to run this
  script whenever they ask. It runs as you, outside Sereno's sandbox, and can do anything you can. Sereno checks
  this file before every run; if it changes, runs stop until you approve it again. Programs it starts, like
  /opt/homebrew/bin/speedtest, are not checked.", the whole file in a read-only monospace view (at most 320 pt
  tall) and the SHA-256 in `textTertiary`. Cancel (⎋) and a primary "Approve…" that asks for owner authentication
  every time, whatever the D-133 switch says; Cancel or a failed prompt changes nothing and shows no toast;
  success turns the row Ready with the toast "Approved “Ookla speed test”". If the file changed while the sheet
  was open it closes and the row shows "The file changed while you were reviewing it. Review it again."
  "Review changes…" opens the same sheet titled "Approve the new “Ookla speed test”?" with a unified line diff
  (removed lines `danger` tint, added lines `success` tint) above the full file.
- **Status item (menu-bar mode, D-41):** the app symbol (warning while reconnecting, danger when not authorized or
  failed) with a menu of a summary line, Open Sereno, Run Flow ▸ (enabled Flows), Settings… and Quit Sereno.
- **First launch (PRD §3 C4, C5):** HomeKit permission sheet with a denied state that shows the recovery path;
  "Your Mac is allowed to sleep" banner with "Open Energy settings" and "Don't show again"; after a real sleep
  it adds an evidence line ("Your Mac slept 02:14 → 07:03", D-42), and it hides while Keep awake is on.
- **Controls:** switches use the accent color (macOS), never green; popups, segmented controls, and sheets
  (440 pt, centered, `scrim` behind) follow macOS System Settings.

## 11. Accessibility (PRD §11.12)

- Every node is an accessibility element: label "<name>, <type>, <status>", value = subtitle, actions = the
  node context-menu items. Ports are elements labeled "<port> output of <name>".
- Focus ring on the canvas follows keyboard selection (⇥/⇧⇥ in graph order).
- Inspector: Dynamic Type; all controls labeled; template pills expose their resolved value as the accessibility value.
- Colors: category stripes are never the only signal (icon + label always present). Contrast ≥ 4.5:1 for text on
  `surface*` in both themes.

## 12. Component list for Phase 1

One GitHub issue per component, labeled `component`; ★ marks `good first issue` candidates (self-contained, SwiftUI,
no canvas or HomeKit dependency). All live in `Packages/FlowUI` unless noted.

| # | Component | Scope | Depends on |
|---|---|---|---|
| 1 | `CanvasView` (UIKit) | `UIView` + `UIViewRepresentable` host; pan/zoom transform; hit-testing; marquee; alignment guides; snap; keyboard nav | ADR 0015 |
| 2 | `NodeLayer` | `CALayer` per node: stripe, icon, name, subtitle, badge, footer, ports, states (§3) | 1 |
| 3 | `EdgeLayer` | cached bezier paths, hit paths, on-path / error / running styles (§4) | 1 |
| 4 | `ConnectionGesture` | port drag, valid-target highlight, drop-on-body, drop-on-empty → palette, ⌥-drag | 1–3 |
| 5 | `SpliceGesture` | drag node onto edge → insert between | 1–3 |
| 6 | `CanvasCommands` | undo/redo stack, coalescing, duplicate, delete-with-reconnect, clipboard JSON | FlowEngine model |
| 7 | `AutoLayout` ★ | layered top-down layout, animated | pure function over the graph |
| 8 | `Minimap` ★ | viewport thumbnail, click/drag | 1 |
| 9 | `CommandPalette` ★ | ⌘K: fuzzy search over actions, Flows, devices, commands; find mode | SwiftUI |
| 10 | `ContextMenus` ★ | node / edge / canvas / port / sidebar Flow menus (§6) via `UIContextMenuInteraction` | 1 |
| 11 | `ActionTray` ★ | left rail of 13 types, drag to canvas | 1 |
| 12 | `Toolbar` ★ | Back / Forward (D-101), Flows popover (if sidebar hidden, D-77), name, enabled, Run/Test/Share, zoom, theme | SwiftUI |
| 13 | `Sidebar` ★ | source list: Flows (search, tags, status), Devices, Data, Credentials, Runs, Settings row, health pill | SwiftUI |
| 14 | `Inspector` | header with the slug line, problems once per field and the thin top line, schema-generated form, footer (§8, D-137); HTTP Request: request bar, tabs, problems pill (D-138) | 15–18 |
| 15 | `FieldControls` ★ | text, number+unit, switch, popup, chips, duration, device/capability/flow/credential pickers | SwiftUI |
| 16 | `TemplateEditor` | monospace field with atomic pills, states, hover popover | FlowEngine template parser |
| 17 | `ReferenceAutocomplete` | caret-anchored popover, tree navigation, filter list, declared-shape fallback | 16, sample events |
| 18 | `JSONEditor` ★ | key/value editor with template string values, Raw JSON toggle; in the inspector, flat objects use `KeyValueEditor` (compact section D-137, grid D-138) and only nested values keep it | 15, 16 |
| 19 | `RulesEditor` ★ | Condition rules rows, match all/any, live evaluation | 16 |
| 20 | `SampleEventTree` ★ | JSON tree, search, copy-path / insert | 16 |
| 21 | `RunsDrawer` | three panes, resize, filters, auto-select (§9) | SwiftUI |
| 22 | `JSONViewer` ★ | tree/raw, search + highlight, collapse, copy, truncation marker | SwiftUI |
| 23 | `RunPathHighlighter` | maps a Run onto node/edge states, live animation | 2, 3 |
| 24 | `TestActionSheet` ★ | which input, run, result | 21 |
| 25 | `HelpOverlay` ★ | keyboard map (§7) | SwiftUI |
| 26 | `Theme` / `DesignTokens` ★ | Asset Catalog colors + `DesignTokens` enum mirroring §2 | — |
| 27 | `DevicesTable` ★ | readings table, search, room/type/capability filters, sort, live values; alias names in the Readings cell, unnamed customs left out (§10, D-132) | DeviceKit |
| 28 | `DevicePageView` | the device page: capability card, write + verify state, row menus, Used in Flows, Details, create-Flow sheet, custom capabilities with "Name this…" (§10, D-132) | 15, DeviceKit |
| 29 | `DataTab` ★ | tables list, grid, paging, export, delete | FlowStore |
| 30 | `SettingsView` ★ | six panes (§10), shown in the main area; sheets listed here: the custom capability sheet and the alias paste sheet (D-131) | SwiftUI |
| 31 | `HomeKitHealth` | health pill + HomeKit settings pane data | DeviceKit |
| 32 | `CredentialsView` | top-level section: Keychain-backed table, new/edit sheet, usage, delete guard | FlowStore, Keychain |
| 33 | `FirstLaunch` ★ | permission sheet with recovery, sleep warning banner | — |
| 34 | `DashboardsView`, `DashboardModel`, `DashboardToolbar` | section shell, breadcrumb, toolbar, undo, empty state (§14) | FlowStore |
| 40 | `DashboardListView`, `DashboardListModel`, `NewDashboardSheet` | list page, sort, Add dashboard, Rename, Duplicate, Delete (§14.1, D-72) | 34 |
| 43 | Section tables | one look and one behaviour for Devices, Credentials, the Data overview and the Dashboards list (D-102, D-106), drawn by `SectionGrid` (`Controls/SectionGrid/`), the app's own table, not a SwiftUI `Table`, so a header can host the D-106 menu: the D-102 look (`Metrics.TableLook`: header, sort chevron, row height, separators, selection); a click on any header sorts by it (ascending first), a second click reverses; the sort lives in the section's model and the chevron follows it; ties fall back to the name, ascending in both directions; columns share the width (ideal widths scaled, never below the minimum, sideways scroll below that), a header's trailing edge drags to resize and double-clicks to reset (widths kept for the window's life, not persisted); single selection; a row opens on `activation` (`.singleClick` for Devices, the Data overview and the Dashboards list; `.doubleClick` for Credentials; ↩ always opens), ↑ ↓ Home End ⌥↑ ⌥↓ → ← Space move and fold; the row menu is a secondary click, which selects first; the Excel-style header menu on every filterable column (§10 "Header menus"), the Filter button and "Where" chips of D-103 (`TableFilterButton`, `TableFilterBar`, `TableFilterMatcher`) beside the search; empty and no-match states sit under the header; the first column in `Typography.body` and `textPrimary`, the rest `body` in `textSecondary`, monospace only for names the user types, counts right-aligned (`.numeric`); widths are min / ideal tokens (`Metrics.DeviceColumns`, `CredentialColumns`, `DataOverviewColumns`, `DashboardListColumns`). Not rebuilt from the system table: type-to-select, multiple selection, column reordering, deselect by clicking empty space, grey selection in an inactive window, a focus ring (owner accepted the risk, PLAN HM). The Data grid (an open table, query results, the table panel) is not one: it needs a frozen first column, type tags (header type tags removed by D-170; the type is in the header menu), ⇧-click secondary sort and expandable cells, and is drawn to the same look; an open table's headers carry the same menu | 27 |
| 42 | `BadgePill` | small non-interactive pill after a name, e.g. "Built-in" on Data overview rows (D-75) | 26 |
| 41 | `PrimaryAddButton` ★ | a section's primary action: accent "Add <noun>" with `plus`, trailing end of the section toolbar (D-73) | SwiftUI |
| 35 | `DashboardGridView`, `GridGeometry`, `GridDragController`, `GridHandles` | 12-column grid, drag, resize, keyboard, float-up preview (§14) | 34 |
| 36 | `PanelCardView`, `PanelRunner`, `PanelData`, `PanelPalette` | card, queries and refresh, data shaping, series colours (§14) | 34 |
| 37 | `StatPanel`, `TablePanel`, `BarChartPanel`, `LineChartPanel`, `ChartBucketer` | the four visualizations; Swift Charts for bar and line | 36 |
| 38 | `PanelEditorSheet`, `PanelEditorModel`, `PanelOptionsForm`, `PanelPreviewPane` | editor sheet, SQL preview, options (§14) | 29, 36 |
| 39 | `DataRetentionSheet` | per-table retention sheet (§10, D-68) | 29 |
| 44 | `DateTimeField`, `CalendarPopover`, `CalendarMonth` | the app's own date-and-time field (`Controls/Fields/`, D-121): the `RoundedTextField` look with the value in the Mac's medium date and short time joined by a comma ("Nov 6, 2026, 11:27 PM") and a calendar `IconButton` inside its trailing edge; typed text the Mac's date formats read becomes the value as it is typed (a date alone keeps the time), ↩ or leaving the field rewrites it, unreadable text puts the last good value back with a `danger` border for `t.errorBeat`, an optional range clamps. The popover under it (`surfaceRaised`, `r.panel`, `border` hairline, `shadow.popover`): month and year (`fs.md` medium) with ‹ › and Today; two-letter weekdays in the locale's order (`fs.sm` `textTertiary`); six weeks of `calendar.cell` cells (`r.control`; other months `textTertiary`, today an `accent` ring, selected `accent` with `textOnAccent`, hover `surfaceHover`, outside the range `textTertiary` and not clickable); a time row of two-digit monospaced hour and minute fields (the app's own `r.control` look with a `border` hairline and `surface` fill, each sized from the font: two digits plus `sp.2` either side, never under `calendar.timeFieldW`, so the digits never truncate), AM/PM only in a 12-hour locale, the zone's abbreviation in `textTertiary`. A day click keeps the time and closes nothing; ↩ or a click outside applies and closes; ⎋ closes without change; ← → day, ↑ ↓ week, ⌥← ⌥→ month, Home / End first / last day; ↑ ↓ in a time field step it (minutes by 1, ⇧ by 5). The grid is one VoiceOver element containing labelled days ("Friday, November 6, 2026"). `CalendarMonth` is the pure month arithmetic (calendar, locale and zone injected) | 15, 26 |
| 45 | `AppMenu` (`appMenuSurface`, `appMenuHost`), `PanelMenu` | the app's own popover menu shell (`Controls/Menu/`), shared by the column header menus (§10 "Header menus", D-106) and the panel card's "…" menu (§14.5, D-123): `surfaceRaised`, `r.panel`, `border` hairline, popover shadow, `TableMenuRow` rows and `TableMenuSeparator` dividers, drawn by a host outside the scroll view and placed by `TableHeaderMenuPlacement` (trailing edge on the button's, flipped only when there is no room), closed by a click outside, ⎋, a resize or a scroll; the panel menu adds one-letter keys shown at each row's trailing edge, live only while it is open | 36, 43 |
| 47 | `CustomCapabilitiesPane`, custom capability sheet, alias paste sheet | Settings › Custom capabilities: the `SectionGrid` of characteristics, the row editor, ⌘C / ⌘V of `sereno.capability_aliases` (§10, D-130, D-131) | 30, 43 |
| 46 | `CopyButton`, `CopyConfirmation` | a copy control that confirms itself: `success` check and "Copied" for 2 s, no toast (`Controls/Buttons.swift`, §2.5, D-129) | 26 |
| 48 | `SectionGridExpansion`, `SectionGridDetail` | per-row expansion of a `SectionGrid`: a chevron before the first cell, a nested plain-text table under an open row whose rows are keyboard stops (`Controls/SectionGrid/`); first user, Custom capabilities rows → their devices (§10, D-135) | 47 |

**Primary Add button (D-73).** Every section's primary action is one `PrimaryAddButton(noun:)`
(`Controls/Buttons.swift`): the accent `PrimaryButton` titled "Add <noun>" (sentence case, no ellipsis, even when it
opens a sheet) with the `plus` symbol, at the trailing end of the section toolbar, and again in that section's empty
state. Its tooltip names the shortcut. The shortcut is ⌘N in that section where ⌘N is free; menu key equivalents
are global, so ⌘N stays Add Flow and Dashboards uses ⌘⇧N (Add dashboard) and ⌘⌥N (Add panel). Applied to Dashboards,
Data (Add table), Credentials (Add credential) and Flows (the Flows empty state, and the sidebar "+" whose help and
label read "Add Flow"); the canvas "Add action…" (⌘K) opens the action palette and is not a section button.

**Import sheet: What it does (D-134).** The Flow import sheet (`Import/ImportSheet.swift`, `sheet.w`) opens its
scroll area with a `SectionHeader` "What it does", above Mapping, Credentials, Conflict and Issues. Its lines come
from `ImportSummary` (`FlowImportPlan.summary`), read from the actions' configs and recomputed as a device is
mapped: "Writes to: Front Door (lock), Garage (target position)", "Calls: api.example.com, 192.168.1.20 (insecure
TLS)", "Sends credentials: slack_token → api.slack.com", "Webhooks: /hooks/movie (no secret: Sereno generates one)"
and "Uses a raw device id, which the mapping cannot change: Lamp", each in `subtitle`, at most six items then "+N",
every quoted string of the file cut to 64 characters with "…". A line holding a lock, security system or garage
door write, an insecure TLS call or a raw device id is `warning` with the `exclamationmark.triangle` before it; the
rest are `textSecondary`. A Flow with none of these has no section. Device rows show the ref's type on one line and
at most eight capability chips, then a "+N" chip.

**Import sheet: Commands (D-168, ADR 0042).** "What it does" gains one line per Run Command step, "Runs the script
ookla_speedtest" (slug in monospace). A "Commands" section, shown only when the Flow has a Run Command step, has
one row per distinct slug: "`ookla_speedtest` · Ready" in `success`, or in `warning` "· Not in the scripts
folder. The step fails until you add the script and approve it.", "· Needs your approval in Settings ›
Commands.", "· Changed since approval." or "· Can't run: <detail>". Under a row, parameter mismatches in
`warning`: "Sets “foo”, which the script doesn't declare. It is ignored." and "Doesn't set “server_id”, which the
script requires." Nothing in this section blocks the import; the Flow arrives disabled as always, and enabling a
Flow with such a step is allowed and asks nothing extra.

**Duplicate to home (D-159, D-162; ADR 0041 §6).** The same sheet with a target home: title "Duplicate to <home>",
the subtitle naming the Flow and "The copy starts disabled.", mapping rows "<room · device> → pick a <type> in
<home>" whose popup lists only that home's devices (pre-picked only when exactly one has the same type, room name and
device name), no Credentials section (credentials are global), a "Webhook path" section when the Flow has a Webhook
trigger (a monospace field after "/hooks/", pre-filled `<path>-<home slug>`, an inline `danger` message while it is
empty, malformed or used by any Flow of any home), a "Send to Flow" section with one warning line per target the home
lacks, the usual Conflict section, and the primary button "Duplicate". The copy is saved disabled into that home
without redaction (nothing leaves the Mac), the selection switches there and the copy opens.

## 13. Deviations from the PRD

The full, dated decision log with owners is `docs/DECISIONS.md`; this table lists only PRD deviations.

| PRD | Decision | Why |
|---|---|---|
| §4.1 `mockups/DESIGN.md` | file lives at `docs/DESIGN.md` | kickoff prompt |
| §7 "error port on every action" | triggers have no error port (and no input port) | a trigger that fails to fire has no Run to route into |
| §11.4 canvas menu | adds "Snap to grid"; input-port menu adds "Disconnect all inputs" | needed to expose §11.3 snap; mockup 01 |
| §11.5 ⌘F | implemented as the ⌘K palette in find mode | one search surface; mockup 01 |
| §11.3 frames / notes | cut from MVP | PRD marks them stretch |
| §7.2 A8 `timeout` | dropped; common `timeout_seconds` bounds wait mode | duplicate field; D-32, PRD edited 2026-09-28 |
| §9.3 Data tab | expanded (overview table, filters, sort, columns, query mode, import, new table) | D-33, PRD edited 2026-09-28 |
| §11.9 Devices columns "name, room, type, capabilities, reachable, last value" | regrouped as Name · Room · Type · Controls · Readings · Last seen; nothing is lost (reachable shows with last seen, the last value is a reading) | D-80 to D-86; approved by the owner 2026-11-05 |
| §11.9 "Click → detail with current characteristic values, a manual control panel …" | the detail is a full page in place of the table ("Devices › name", "N of M", previous / next), not a pane; the table keeps its state | D-85; the owner chose a page over a docked pane 2026-11-05 |
| §11.2 subtitle example "Living Room Motion · changed" | a device node reads "Dining Lights · Brightness → 40%": device, capability, formatted value; truncation is by measured width, in the middle of the device name only (minimum 3 characters), the full line is the tooltip, "Choose a device" / "Missing device" are in `warning` | D-93 |

## 14. Dashboards (ADR 0031; D-63 to D-70, D-72, D-73, D-119, D-120, D-124, D-125, D-127)

A dashboard is a grid of panels; each panel is one read-only SQL query drawn as a stat, table, bar or line chart.
Wave 1 ships multiple dashboards (D-72, task 8.16 brought forward), starting with "Home" (`Dashboard.homeSlug`),
stored in the `dashboards` table (migration v006) and exportable as a `sereno.dashboard` document. Wave 2 items are
marked as such; nothing marked wave 2 is built.

### 14.1 Layout, list page and breadcrumb

Dashboards is the first sidebar row, above Flows (`AppSection.dashboards`, ⌘5, D-72; it supersedes D-63's place
after Data). Flows stays the section shown on first launch. The section has two pages, and `AppModel.dashboardRoute`
remembers which one is showing (and which dashboard) while the user visits other sections; a launch reopens the last
open dashboard (`ui.dashboards.lastOpen`), the list one crumb away, and a deleted or missing dashboard falls back to
the list; clicking the Dashboards row while the section shows returns to the list.

**List page** (`DashboardListView`, a section table of §12 / D-102, drawn by `SectionGrid`): the strip is the header row of D-78: "Dashboards", a search
field (name and description), the count ("3 dashboards", "1 of 3 dashboards" while searching) and, at the trailing end, the primary "Add dashboard" button (⌘⇧N, D-73). Below it the section table (D-102):
Name · Panels · Last updated · Description. Every header sorts (name ascending by default; a second click reverses;
empty descriptions sort last when ascending); a row opens that dashboard on one click, as a Devices row opens its page (↩ also opens). Every column has a header menu (§10 "Header menus"). The row context menu: Open, Rename…, Duplicate, Delete…. Rename changes the name only (the
slug stays); Duplicate saves "<name> copy" under the next free slug with new panel ids; Delete… asks in a sheet
and deletes any dashboard, "Home" included. An empty list shows "No dashboards yet" with "Add dashboard". "Home"
(`home`) is created once, on the first visit (`ensureHomeDashboard()`), so the list is not empty on day one; it is
not recreated after the user deletes it.

**Import and export** (D-127): on the list page, ⌘V with a whole `sereno.dashboard` document on the clipboard opens
the import sheet (only there, with no field typing and no sheet up, as D-122 for Flows); File › Import… (⌘⇧I) and
a drop take a `.dashboard.json` too. The sheet (`sheet.w`, the §10 import sheet's layout): `Import “<name>”`, a
subtitle "5 panels · reads builtin_flow_runs, builtin_flows" and the note "Imported dashboards keep their time
range. Panel queries run only after the import."; then **Tables**, a warning per `user_*` table this database lacks
("There is no table “user_x” here; the panels that read it show an error until it exists."); **Conflict** when a
dashboard has the slug (one line per change: name, description, panel count or "some changed", time range; then
Replace / Import as copy); **Issues**, the validator's errors (a panel naming a table outside the allowlist among
them: Import stays disabled) and warnings. Import saves, opens the dashboard and shows "Imported dashboard '<name>'".
Replace keeps the stored dashboard's identity (an open copy is reloaded, never saved back); Import as copy takes the
next free slug and new panel ids. With a dashboard open, File › Export… (⌘⇧E) saves `<slug>.dashboard.json`.

**A dashboard's home** (D-160, D-162; ADR 0041 §7). With more than one home the list shows the selected home's
dashboards and the All-homes ones, each of the latter with an "All homes" `BadgePill` after the name; the Add sheet
and the import sheet have a Home row (a popup: each home by name, a separator, "All homes"), the Add sheet starting
at the selected home and the import sheet at the selected home for a `home_scope: "home"` document, else at All
homes; the row menu's Home submenu moves a dashboard. Opening a dashboard of another home (Back / Forward, the one
restored at launch, an import into another home) switches the picker first; moving the picker away from an open
dashboard's home returns to the list. With one home none of this shows and every dashboard is listed.

**Add dashboard sheet** (`NewDashboardSheet`, `sheet.w`): Name (required), Description (optional), Slug derived
from the name with the `Slug` rules (`dashboard` when the name has no letter or digit, `_2`, `_3` … when taken)
until the user edits it. A malformed or taken slug shows inline under the field, as does the store's
`slugTaken` error. Create saves an empty dashboard and opens it.

**Open dashboard**: the breadcrumb `Dashboards › <name>`, whose first crumb is a button back to the list, the
toolbar, and the grid. Toolbar, left to right (order 2026-11-13, D-125): Refresh (⌘⌥R, `arrow.clockwise`), the time
range picker (§14.10, D-119), then the primary "Add panel" (⌘⌥N, D-73) at the trailing end; there is no "Edit
layout" button (§14.3). Tooltips read their shortcut from
`MenuCommand` so they cannot drift. Opening another dashboard saves the current one, stops its panels and drops
its undo history; undo is per open dashboard.

Empty state: "Add panel" and, when a `user_humidity` table or humidity events exist, "Add humidity panels", which
adds the three ADR 0032 §4 panels (stat, bar, line) as one undo entry; they follow the time range (§14.10).

"Automation health" dashboard (D-124; `Dashboard.automationHealth`, ADR 0031 §3 note 2026-11-15): it ships with
the app and is seeded once per database beside Home, the first time the list loads, as an ordinary dashboard (slug
`automation_health`, time range Last 7 days). The setting `dashboards.seeded.automation_health` records the seed, so
a deleted or renamed one is never recreated and an existing dashboard with the slug is left alone. Once seeded it
is the user's: rename, duplicate, delete, move, resize and edit panels as any other; no pill, no special row. Its panels,
over the run views: "Failure rate" (stat, `%`, one decimal: failed among finished runs; 4×4, top left) and "Flows
silent for a day" (table: enabled schedule Flows with no run in the last 24 h; relative to now, so its card shows
"No time range"; 8×4, top right); "Runs per day by Flow" (bar, `series_by` `flow`) and "Run duration by Flow" (line,
average `duration_ms` per bucket, `series_by` `flow`), 6×6 each on the second row; "Last failures" (table, newest
20, 12×6) below. All but the silent Flows follow the time range (§14.10). There is no "Add automation health
panels" button: a sample set that works on every install ships as a seeded dashboard, one that depends on the
user's own data stays an empty-state shortcut (D-63).

### 14.2 Grid (D-64)

- 12 columns across the content width, minus the gutter; rows are `Metrics.dashboardRowHeight` (60 pt); the gutter
  between panels and around the grid is `sp.3`.
- A panel frame is `x`, `y`, `w`, `h` in cells (`GridFrame`). Minimum 2×2, default 6×4
  (`GridLayout.minimumWidth`, `minimumHeight`, `defaultWidth`, `defaultHeight`).
- Panels float up: after any change `GridLayout.floatUp` closes gaps, so the layout is always packed.
- Dropping or resizing onto another panel pushes it down; the result is previewed live while dragging.

### 14.3 Moving and resizing (D-125)

There is no layout mode. Clicking anywhere on a panel selects it (2 px `accent` ring); double-click or ↩ opens the
editor. Every panel has two handles, always live: they show while the pointer is over the card and always on the
selected panel, and are otherwise transparent and not hit-testable, so a hidden handle never takes a click
(`GridHandleVisibility`, `GridHoverState`; the reveal fades over `t.fast`). The grip keeps its place in the header
while hidden, so the title does not shift on hover. Nothing else on the card starts a drag: chart hover and the
table panel's scroll behave as before.

- The header grip (`GridDragGrip`) drags the panel. A ghost outline shows the target cell, and the other panels
  float to their previewed positions (`GridDragController`). Dropping commits one undo entry.
- The bottom-right corner (`GridResizeCorner`) resizes in whole-cell steps. The pointer shows the column cursor on
  hover and the dominant axis while dragging, because the macOS bridge has no diagonal resize cursor. One undo entry
  per resize.
- VoiceOver does not see the grip or corner; the cell exposes Move actions instead.
- Reduce Motion: panels jump to their new cells instead of animating.

### 14.4 Keyboard

See the dashboard table in §7. Arrows move the selected panel by one cell and ⇧-arrows resize it by one cell
(`GridLayout.move`, `GridLayout.resize`) at any time (D-125). ↩ opens the editor. ⌫ asks "Delete panel
“Title”?" in a confirm sheet before deleting. ⎋ clears the selection. ⌘D (Edit › Duplicate, the same menu item as on the
canvas) duplicates the selected panel and selects the copy (D-120). ⌘Z / ⇧⌘Z undo and redo.

### 14.5 Panel card and states (D-65)

Card: `surfaceRaised` fill, `r.panel` corners, `border` hairline. Header: title in `fs.md` medium ("Untitled panel" in
`textSecondary` when blank), the drag grip on hover and on the selected panel (§14.3, D-125), and a "…" menu (Edit…,
Duplicate, Delete…). The "…" menu is
the app's own (§12 #45, D-123), not the system menu: the header menus' surface, rows and placement,
`dashboard.panelMenuW` (180 pt) wide, the rows "Edit…" `E`, "Duplicate" `D`, a divider, "Delete…" in `danger` `⌫`, the
keys in `fs.sm` `textTertiary` at each row's trailing edge; while it is open E, D and ⌫ (or ⌦) trigger their row, ↑ ↓
↩ choose one and ⎋ closes, and with it closed no bare letter does anything. Body: the visualization.
Footer: `fs.sm` `textSecondary`, "Updated 12 s ago · 240 rows", the age ticking in place
(`PanelAgeSchedule`); a table panel cut at `dashboard.tableRows` reads "first 200 of 1,000 rows" (§14.7, D-120);
when the result hit the 1000-row cap a `warning` chip reads "Truncated at 1,000 rows"; when
the panel's statement names neither `:from` nor `:to`, a `textTertiary` "No time range" marker sits before it
(§14.10, D-119).

| State | Body shows |
|---|---|
| Not run yet | "Not run yet" (`textTertiary`) |
| Loading | a progress indicator; on a refresh the previous result stays and a mini indicator shows in the header |
| Loaded, no rows | "No rows" |
| SQL error | the error text from `UserTables.query`, with its offset, in `danger` |
| Deadline | "Took longer than 2 s" |

The table visualization is a read-only grid of `DataGridHeaderCell` and `DataGridCell`. `DataGrid` is not reused
because it is bound to the Data tab's `DataModel` (ADR 0031 §4 note). It draws the section tables' look through
`DataGridCellChrome` (§10, D-102) and sorts its shown rows on a header click (`DataGridResultSort`), one key.

### 14.6 Editor sheet (D-66)

A sheet of `Metrics.dashboardEditorWidth` × `dashboardEditorHeight` (960 × 720 pt; taller and wider at the owner's
request, 2026-11-04), centered, `scrim` behind, opened by "Add panel…", by Edit… and by ↩. The height is clamped to
the window height less `sp6` above and below (`PanelEditorSheet.height(for:)`) so the footer never clips; the form
scrolls only on overflow. Rows use `LabeledRow` (D-47, D-60):

1. **Title** and 2. **Visualization** share one row: the text field takes the remaining width, the segmented
   control (stat · table · bar · line) its natural width. Blank title is allowed.
3. **SQL**: `SQLEditor`, ten rows tall, with the Data tab autocomplete (§10); ⌘↩ runs the query into the preview.
   Under it, the **Time range** row (D-119, §14.10): a Column field and "Use dashboard time range", then a help
   line.
4. **Preview**: the chosen visualization over the last result, with the same states as the card (§14.5); at least
   eight rows tall, growing to fill the sheet. It runs with the dashboard's time range and shows the "No time range"
   marker beside the row count when the statement does not use it. 2026-11-14: preview renders the visualization, a
   Chart · Rows control shows the raw result. The preview is the card's own body (`PanelBody`) over the card's own
   state for the draft's options, so changing the visualization or an option redraws without re-running the query.
   Chart · Rows (dense segmented control, the same labels for every visualization) sits after the "N rows · M ms"
   line and the "Truncated" chip; it starts on Chart for each sheet and is not saved. Rows is the plain grid of
   every column, also for a table panel, whose Chart view is the card's table.
5. **Refresh**: popup, Manual · 5 s · 30 s · 1 min · 5 min · 15 min · 1 h (`Panel.refreshPresets`; default
   60 s, minimum 5 s).
6. **Options** per visualization, defaulted from the result's column types:
   stat: Unit, Decimals; bar: X column, Y column, Series by; line: X column, series (Y columns), Series by;
   table: none. Series by (D-120) is a popup, None · each text column of the last preview.

Footer: Cancel (⎋) and Save. Save is also ⌘↩ except while the SQL field has focus, where ⌘↩ previews. Save is
disabled until the panel is valid (`PanelEditorModel.canSave`).

### 14.7 Visualizations and colours (D-67)

- **Stat**: the first column of the first row, `textPrimary`, large; unit suffix and decimals from the options.
- **Table**: see §14.5. It sorts the whole result but draws only the first `dashboard.tableRows` (200) rows; the
  footer then reads "first 200 of N rows". The editor's Rows grid draws the same 200 and says "Showing 200 of N
  rows" beside the row count; the SQL help line ends "capped at 1000 rows; add LIMIT for fewer." (D-120).
- **Bar**: Swift Charts `BarMark`; X is a category column, Y a numeric column. With Series by (`series_by`, D-120)
  each category gets side-by-side bars, one per value of that column; without it, one bar per row.
- **Line**: Swift Charts `LineMark` over a time or numeric X with one line per series column. Series by
  (`series_by`) splits them by a column's values ("<value> · <column>" with two value columns); None keeps the
  inferred split by the first other text column.
- Charts draw at most 500 points (`ChartBucketer.maxPoints`); longer series are averaged into buckets by X.
- Series colours: `accent`, `cat.device`, `cat.trigger`, `cat.logic`, `cat.io`, `cat.data`, then the same six at
  reduced opacity (`PanelPalette`). Axes and grid lines use `border`.
- **Legend** (D-120): with two or more series, under the plot inside the card body (the editor preview too): one
  item per series, a `chart.swatch` dot and the name in `fs.sm` `textSecondary`, wrapping; none with one series.
  A click hides or shows the series for the life of the card (dimmed swatch, `textTertiary` name; not saved);
  colours stay with the legend slot. Order: Series columns in options order; split, the column's values in
  first-seen order in the result.
- **Hover** (D-120): line: a `border` hairline guide at the nearest x of any series, a `chart.dot` dot on each
  series there, and a callout (`surfaceRaised`, `r.control`, `border` hairline, popover shadow) with the x (a
  date-time in the Mac's locale and zone, "Nov 12, 2026, 3:40 PM"; a number like the axis; text as is) and one row
  per series (swatch, name, value like the axis), highest first. Right of the guide in the plot's left half, left
  of it in the right half, kept inside the plot; gone when the pointer leaves the plot. Bar: every bar is at full
  opacity at rest; while the pointer is over a category the other categories drop to 85 %
  (`chartBarDimmedOpacity`) and the hovered one stays full, with the same callout. Stat and table: none. No
  keyboard hover; VoiceOver reads the chart description. The lookup is built once per result
  (`PanelData.Line.hoverIndex`, `Bar.hoverIndex`), so a move never re-runs or re-shapes data.

### 14.8 Refresh and the 2 s deadline

Each panel refreshes: on open and on Save; on its own timer (`PanelRunner`, per the Refresh popup); when the user
presses Refresh (⌘⌥R); and, for a panel whose query reads `device_state_log` or `devices_cache` (via
`QueryResult.tablesRead`), when the device-log recorder flushes (`DashboardRefreshSignal`), coalesced to one
refresh per second (`PanelRunner.signalCoalesceWindow`). A panel that reads only user tables does not refresh on
Flow writes in wave 1 (wave 2: refresh on Store `executionFinished`). Every panel query runs with
`Dashboard.panelDeadline` (2 s); past it the query is interrupted and the card shows "Took longer than 2 s".
Queries are read-only `SELECT`s against the allowlist (`user_*` and `builtin_device_events`); anything else is
refused with the Data tab's messages.

### 14.9 Out of scope for wave 1, and wave 2

Not in wave 1: thresholds and colours on stat values, units beyond a text suffix, a gauge, series by column with a
legend, dashboard import and export from the menu, and "New Flow from sample…". Wave 2 adds, in this order: time
range (built, §14.10, D-119, which supersedes D-70's list), stat thresholds and gauge, series by column with legend and
hover values (built, §14.7, D-120), import and export of `sereno.dashboard`, refresh on Store writes, and sample Flows from the Flows empty
state and ⌘K (D-69). Multiple dashboards arrived in wave 1 (D-72).

### 14.10 Time range (D-119)

**Picker.** A popup button in the toolbar, left of "Add panel", showing the current choice. Rows, in order: Last 15
min · Last 30 min · Last 1h · Last 24h · Last 7d · Last 30d · Last 60d · Last 90d, then Custom… (minutes keep the
space, hours and days lose it; the button shows the same text, 2026-11-14). Custom… opens the "Custom time range"
sheet (`dashboard.customRangeW`, fitted): From and To on labelled rows as the app's own `DateTimeField`s (§12 #44,
D-121), not the system date picker, pre-filled from the range in use; a `textTertiary` line "Times are in the Mac's
time zone"; Cancel / Apply, Apply off unless From is before To, with a `danger` `fs.sm` line "From must be before
To" while it is not. A custom range in use is its own checked row showing both ends. A dashboard without a stored
range shows Last 24h.

**Storage.** Per dashboard, in `time_range` of the `sereno.dashboard` document and the `dashboards.definition` column:
`{"preset": "15m" | "30m" | "1h" | "24h" | "7d" | "30d" | "60d" | "90d"}` or `{"from": "<StoreTimestamp>", "to":
"<StoreTimestamp>"}`. `DashboardTimeRange` (FlowFormat) is the one reading of it; `DashboardValidator` rejects any
other shape (`invalidTimeRange`); the app reads an unreadable one as the default. Picking saves at once: it is state,
not a layout edit, so it adds no undo entry (undo never restores an older range).

**Binding.** Each run binds `:from` and `:to` as `StoreTimestamp` text and `:bucket_seconds` as an integer, each only
when the prepared statement names it (`sqlite3_bind_parameter_index`); any other parameter, `?` included, fails the
panel with "Unknown parameter :x; a panel query can use :from, :to and :bucket_seconds." Values are bound, never
spliced. A preset is computed at each run from the clock (`to` = now, `from` = now less the span), so "Last 24h"
moves with every refresh; Custom is fixed. Changing the range re-runs every panel. `:bucket_seconds` comes from the
span: ≤ 1 h → 60, ≤ 24 h → 300, ≤ 7 d → 1800, ≤ 30 d → 7200, ≤ 90 d → 21600, longer → 86400 (`TimeBucket`), so
every preset draws at most 500 points per series (15, 30, 60, 288, 336, 360, 240 and 360 from Last 15 min to Last
90d).

**Coarser buckets instead of a truncated chart** (D-119 note 2026-11-14). A chart split by a series returns series ×
buckets rows, so several rooms can hit the 1,000-row cap. When a statement names `:bucket_seconds` and its result
comes back truncated, the panel runs again with the next rung of the ladder (60 · 300 · 1800 · 7200 · 21600 · 86400
s), at most three rungs above the span's own, and keeps the first result that is not truncated (else the last that
answered). The re-runs share the refresh's 2 s deadline: each gets what is left, none starts once it is spent. The
rung that worked is remembered per panel, so later refreshes run once; the dashboard's time range, the panel's SQL
or its options changing forgets it. A statement without `:bucket_seconds` is never re-run and keeps its
"Truncated" chip. When the bucket in use is coarser than the span's own, the footer (and the editor preview's
summary line) shows "5-min buckets" in `textTertiary` beside the time-range marker (1-min, 5-min, 30-min, 2-h, 6-h,
1-day). The value is still only bound (`PanelQueryParameters.bucketSeconds`), never written into the SQL.

**Device-log refresh** (D-119 note 2026-11-14). A panel that reads the device log (`builtin_device_events`,
`device_state_log`) re-runs at most once per 10 s on device-log writes (`t.deviceLogRefresh`): the first write
opens the window, the panel runs once when it ends, writes inside it are absorbed. Refresh, a range change, saving
the panel and opening the dashboard run at once and leave a pending window alone.

**Nothing is added to a query.** A panel follows the picker only when its SQL names `:from` or `:to`. One that names
neither shows the `textTertiary` "No time range" marker in its footer (card) and beside the row count (editor
preview); nothing shows when it does. The marker is decided from the last successful run, so a panel that has not
run or failed shows none.

**Editor helper.** Under the SQL field, the **Time range** row: a Column field (free text, monospaced; its menu lists
the last preview's columns, date-time columns and names ending in `_at` first; blank stands for the first of those,
else `created_at`, the time column every user table has) and "Use dashboard time range", which adds `<column>
BETWEEN :from AND :to` where the query needs it (a name that is not a plain identifier is double-quoted). It reads
the main query, ignoring text in quotes, comments and anything in parentheses: with a WHERE, it adds `AND <clause>`
at the end of the WHERE, before GROUP BY, HAVING, WINDOW, ORDER BY or LIMIT (a condition with an OR of its own is put
in parentheses first); without one, it adds `WHERE <clause>` at the same place after the FROM. A query written over
several lines gets the clause on a new line, indented like its WHERE or FROM line; a one-line query gets it inline. A
trailing `;` or newline stays where it was. A query with no FROM, one starting with WITH, or one joining SELECTs with
UNION, INTERSECT or EXCEPT gets the clause at the cursor instead (at the end when the field has had no cursor; a space
is added where it would touch a neighbour). The cursor lands after the clause, and a line under the row says where it
went. The button is off once the SQL contains `:from`. Help line: "`:from` and `:to`
follow the picker; `:bucket_seconds` groups line charts (see DESIGN §14)."

**SQL idioms** (verified against SQLite in `DashboardQueryParameterTests`; `StoreTimestamp` text such as
`2026-09-30T18:04:05.250Z` parses in `strftime` and `unixepoch`, and sorts as text, so `BETWEEN` on the column needs
no conversion):

```sql
-- The window: the device log's column is observed_at; a user table's own time is created_at.
SELECT round(avg(json_extract(value, '$')), 1) FROM builtin_device_events
WHERE capability = 'humidity' AND observed_at BETWEEN :from AND :to;

-- A line chart grouped in SQL: one point per :bucket_seconds, labelled with the bucket's start.
SELECT strftime('%Y-%m-%dT%H:%M:%SZ', (unixepoch(observed_at) / :bucket_seconds) * :bucket_seconds, 'unixepoch')
         AS bucket,
       room, round(avg(json_extract(value, '$')), 1) AS humidity
FROM builtin_device_events
WHERE capability = 'humidity' AND kind = 'state' AND observed_at BETWEEN :from AND :to
GROUP BY (strftime('%s', observed_at) / :bucket_seconds), room
ORDER BY bucket;
```

`strftime('%s', …)` returns text; dividing it by the integer `:bucket_seconds` is integer division, so
`GROUP BY (strftime('%s', observed_at) / :bucket_seconds)` works as written, as does `unixepoch(…) / :bucket_seconds`.
The "Add humidity panels" samples (§14.1) are written this way: all three use `observed_at BETWEEN :from AND :to`,
and the line ("Humidity by room over time", x = `bucket`) groups by `:bucket_seconds`.
The automation health samples use `started_at BETWEEN :from AND :to`; "Runs per day by Flow" groups by
`max(:bucket_seconds, 86400)`, so a day is its finest bucket and a coarser span (or the ladder) coarsens it.

## 15. Docs (ADR 0043; D-171 to D-178)

The in-app Docs section: a page list with search beside a reading column (`Metrics.Docs.readingWidth` 720), callouts,
code with Copy, tables, example cards with Open in Sereno, and Learn more links from the inspector. The rules are the
rows D-171 to D-178 in `docs/DECISIONS.md` (D-177 and D-178 supersede the first drawing of the section and the
example card); the drawing is `mockups/12-docs.html`; tokens are in §2.2 to §2.4; the code map is
`Packages/FlowUI/Sources/FlowUI/Docs/CLAUDE.md`. Opening Docs and ⌘? are in §7.

## Appendix A. Review script for checkpoint (a)

Open the files directly in Safari (no build step). Each has a `?` overlay listing keys; ⌃ substitutes for ⌘ where
the browser swallows a shortcut. Append `?theme=dark` or `?theme=light` to force a theme.

**Exit test 1 — layout without the keyboard** (`mockups/01-canvas.html`)
1. Toolbar zoom menu → reset; ⌘K → "Reset to the sample Flow" if needed, then delete everything with a marquee + ⌫.
2. Drag "Device Event" from the tray onto the canvas. Drag from its output port into empty space → pick
   "Condition" in the palette (auto-connects). Drag from the `true` port twice → "Device Action", "HTTP Request".
3. Drag from HTTP Request's port → "Transform"; from Transform → "Store"; from Store → "Send to Flow".
4. Drag from Device Action → "Notify" and → "Delay"; from Delay → "Device Action".
5. Drag any node onto an edge to splice it; right-click canvas → Auto-layout; right-click a node → Duplicate,
   then ⌫ it and confirm the edges reconnected. Toggle the theme.

**Exit test 2 — configuration without the mouse** (`mockups/01-canvas.html` then `mockups/02-inspector-autocomplete.html`)
1. In 01: ⇥ through the nodes in graph order, ↩ to enter the inspector, rename, ⎋ back, ⌘↑/⌘↓ to jump.
2. In 02: ⇥ to the strip, ↑↓ to "Build reading", ⇥ into `template.temperature_c`, type `{{ fe`, ↩ to accept
   `fetch_weather`, `.` to drill to `body.main.temp`, type ` | round: 1`, watch the pill resolve to `18.4 number`.
3. Move to "Welcome home" and confirm the grey `fetch_weather` pill and the "branch did not execute" banner.
4. Move to "After sunset?", add a rule with the keyboard, then "Test this action" (⇥ to the button, ↩).

**Runs** (`mockups/03-run-and-events.html`): select the error run, the aborted run, the live run; search the JSON
viewer; "Re-run with this event"; "Test this action" with simulate-failure on.

**Everything else** (`mockups/04-flows-list-and-devices.html`): sidebar search + context menu, Devices table and
device page with manual controls, "Create Flow from this device", Data tab export, Settings panes, and the
first-launch states from the `?` overlay.

Record findings as GitHub issues per `CONTRIBUTING.md`, or reply in the orchestration thread with
"go" plus a list.

