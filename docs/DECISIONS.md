# Design decision log

Product and UI decisions made during Phase 0 that are not architecture (architecture goes in `docs/adr/`).
One row per decision. "Spec" is the section of `docs/DESIGN.md` that states the rule; "Mockup" is where it is
demonstrated; "Phase 1" is the component (DESIGN.md §12 number) that must implement it.

To change a decision: edit the DESIGN.md section, update the mockup if Phase 0 is still open, add a row here
with status `Superseded by D-NN`, and reference the new row from the old one. Never delete rows.

Status: `Accepted` = approved by Jorge · `Proposed` = awaiting Jorge · `Superseded by D-NN`.

| ID | Date | Decision | Spec | Mockup | Phase 1 | Status |
|---|---|---|---|---|---|---|
| D-01 | 2026-09-19 | `DESIGN.md` lives in `docs/`, not `mockups/` (PRD §4.1) | §13 | — | — | Accepted 2026-09-24 |
| D-02 | 2026-09-19 | Triggers have no input port and no error port; PRD §7 "every action" covers the 8 actions | §3, §5, §13 | 01 | 2, 4 | Accepted 2026-09-24 |
| D-03 | 2026-09-19 | Fit to screen caps at 100% | §5 | 01 | 1 | Accepted 2026-09-24 |
| D-04 | 2026-09-19 | ⌫ deletes and reconnects through; ⇧⌫ leaves the gap | §5, §7 | 01 | 6 | Accepted 2026-09-24 |
| D-05 | 2026-09-19 | ⌘F is the ⌘K palette in find mode (no separate find bar) | §5, §13 | 01 | 9 | Accepted 2026-09-24 |
| D-06 | 2026-09-19 | Flow-return marker is a footer line "Flow return" on the node | §5 | 01 | 2 | Accepted 2026-09-24 |
| D-07 | 2026-09-19 | "Snap to grid" in the canvas menu, ⌥ bypasses while dragging; "Disconnect all inputs" in the input-port menu | §5, §6, §13 | 01 | 10 | Accepted 2026-09-24 |
| D-08 | 2026-09-19 | Frames (⌘G) and sticky notes (N) cut from MVP; per-node notes stay | §5, §13 | 01 | — | Accepted 2026-09-24 |
| D-09 | 2026-09-19 | Clipboard JSON is `{ format, format_version, actions, edges }`; paste accepts a full export or a fragment | §5 | 01 | 6 | Accepted 2026-09-24 |
| D-10 | 2026-09-24 | Implicitly placed nodes (rail click, palette with no anchor) cascade to the nearest free spot | §5 | 01 | 6 | Accepted 2026-09-24 |
| D-11 | 2026-09-19 | `on_error` and `timeout_seconds` live in the inspector footer, never in the generated form | §8 | 02 | 14 | Accepted 2026-09-27 |
| D-12 | 2026-09-19 | Slug rename rewrites every reference after showing "N references will be updated" | §8 | 02 | 14 | Accepted 2026-09-27 |
| D-13 | 2026-09-19 | Sample event section is open by default; collapse state remembered | §8 | 02 | 20 | Accepted 2026-09-27 |
| D-14 | 2026-09-19 | Pills are atomic in the app: one caret stop, ⌫ removes the pill, pills wrap as a unit | §8 | 02 (limitation noted) | 16 | Accepted 2026-09-27 |
| D-15 | 2026-09-19 | Multi-line controls (JSON, rules, multi-line templates) stack the label above the control | §8 | 02 | 14, 18, 19 | Accepted 2026-09-27 |
| D-16 | 2026-09-19 | `is_null` / `is_not_null` hide the right-hand side of a rule | §8 | 02 | 19 | Accepted 2026-09-27 |
| D-17 | 2026-09-24 | Template semantics: bare `true`/`false`/`null`/numbers are typed literals; `==`/`!=` loose across number and numeric string; ordering numeric when both sides are numbers, else string | §8 | 02 | FlowEngine template spec | Accepted 2026-09-27 |
| D-18 | 2026-09-24 | Credentials = Keychain-backed store managed in Settings › Credentials, referenced as `{{ credentials.name }}`; rotation / per-Flow scoping / import are Phase 2 | §8, §10 | 02, 04 | 32 | Accepted 2026-09-27 |
| D-19 | 2026-09-24 | Inspector default width 380 pt; pane limits: sidebar 200–360, inspector 300–560, drawer 160 pt–60% of window, device detail 320–520; sizes persist per window | §2.2 | 01, 02 | 1, 12, 13 | Accepted 2026-09-27 |
| D-20 | 2026-09-26 | Inspector footer is a single "Test this action" button; the result is a resizable "TEST RESULT" section with Copy JSON; Transform/Condition tests compute real output, Store/Send/Notify also show what was written/sent/shown | §8 | 02 | 14, 24 | Accepted 2026-09-27 |
| D-21 | 2026-09-19 | Run rows lead with start time; trigger name · duration on the second line | §9 | 03 | 21 | Accepted 2026-09-27 |
| D-22 | 2026-09-19 | Selecting a run auto-selects the most relevant step: failed → aborted → running → last executed | §9 | 03 | 21 | Accepted 2026-09-27 |
| D-23 | 2026-09-19 | Non-executed nodes dim to 35%; error edges `danger`; aborted edges dashed `warning`; live edge animated | §9 | 03 | 23 | Accepted 2026-09-27 |
| D-24 | 2026-09-19 | Test results are not saved as run history (Test ≠ Run) and clear when another run is selected | §9 | 03 | 21, 24 | Accepted 2026-09-27 |
| D-25 | 2026-09-19 | Action-type run filter means "types that executed in the run" | §9 | 03 | 21 | Accepted 2026-09-27 |
| D-26 | 2026-09-19 | The Runs sidebar row opens the runs drawer in all-Flows mode, not a separate screen | §9, §10 | 04 | 13, 21 | Accepted 2026-09-27 |
| D-27 | 2026-09-27 | Every JSON view has a "Copy JSON" text button in its header | §2.5 | 02, 03, 04 | 20, 22, 29 | Accepted 2026-09-27 |
| D-28 | 2026-09-27 | One resize affordance app-wide, modeled on the 03 runs drawer: 6 pt strip, `accentSoft` on hover/drag, double-click reset, arrow nudge | §2.5 | 02, 03 (01, 04 in Phase 1) | 1, 12, 13, 21, 28 | Accepted 2026-09-27 |
| D-29 | 2026-09-27 | Shared controls: no platform default button chrome; primary/secondary/text/icon buttons; segmented controls; underline tabs; accent switches | §2.5, §10 | 02, 03, 04 | 15, 26 | Accepted 2026-09-27 |
| D-30 | 2026-09-19 | Sidebar model: navigation rows (Flows, Devices, Data, Runs) above an always-present Flows list; supersedes the inline-sections sidebar in mockup 01 | §10 | 04 | 13 | Accepted 2026-09-27 |
| D-31 | 2026-09-19 | Writable capabilities: `on_off`, `brightness`, `color_temperature`, `color_hsb`, `lock`, `target_position`; HomeKit connection state and per-device reachability are independent signals | §10 | 04 | 27, 28, 31 | Accepted 2026-09-27 |
| D-33 | 2026-09-27 | Data tab expanded beyond PRD §9.3 ("simple grid"): table overview as a table, filters, multi-sort, column tools, query mode (read-only SQL with schema-aware autocomplete), New table… with declared columns, "Promote to column", Import…; dashboards and saved queries stay Phase 2 | §10 | 04 | 29 (+ FlowStore query API) | Accepted 2026-09-28 (PRD §9.3 edited) |
| D-34 | 2026-09-28 | Settings is a row pinned to the bottom of the sidebar (above the health pill) and opens in the main area; no toolbar gear; ⌘, still works | §10 | 04 | 13, 30 | Accepted 2026-09-28 |
| D-35 | 2026-09-28 | Credentials is a top-level sidebar section below Data, not a Settings pane | §10 | 04 | 13, 32 | Accepted 2026-09-28 |
| D-36 | 2026-09-28 | Devices are never added in-app; "Add device…" opens a sheet explaining Apple Home pairing with Open Home / Re-sync (becomes the pairing entry if the C3 spike succeeds) | §10 | 04 | 27 | Accepted 2026-09-28 |
| D-32 | 2026-09-19 | Send to Flow's own `timeout` is dropped in favor of the common `timeout_seconds` (PRD §7.2 A8) | §13 | 02 | FlowEngine | Accepted 2026-09-28 (PRD §7.2 A8 edited) |
| D-38 | 2026-10-01 | Edge selection: clicking a connector selects it (3 pt `accent`), ⌫ deletes it, right-click keeps Insert action… / Delete edge; the inspector shows nothing for a selected edge (Jorge: "click to select it, that should be it") | §4, §5 | 01 (Phase 1) | 1, 3, 14 | Accepted 2026-10-01 |
| D-37 | 2026-09-30 | App name is **Sereno**; "Flow" stays the unit name; bundle id stem `sereno`, export format `sereno.flow`, webhook header `X-Sereno-Secret` | PRD §18 Q4 | — | App, FlowFormat, all docs | Accepted 2026-09-30 |
| D-39 | 2026-10-01 | Import: File › Import… `⌘⇧I`, dropping a `.flow.json` on the Flows list or the canvas, and "Import…" on the empty state all open the PRD §10 mapping sheet (devices ranked by type + capabilities, credentials present/missing, Replace or Import as copy when the slug exists); imported Flows start disabled and open on the canvas | §6, §7, §10 | — (slice 7) | FlowUI Import | Accepted 2026-10-02 (hands-on pass) |
| D-40 | 2026-10-01 | Settings › General: "Show in Dock" can be turned off only while menu-bar mode is on, so the app is always reachable from one of the two; turning menu-bar mode off restores the Dock icon | §10 | — (slice 7) | 30 | Accepted 2026-10-02 (hands-on pass) |
| D-41 | 2026-10-01 | Status-item menu: a summary line (state · N Flows enabled · last run) · Open Sereno · Run Flow ▸ (enabled Flows) · Settings… — Quit Sereno; the icon is the app symbol, `warning` while reconnecting, `danger` when not authorized or failed | §10 | — (slice 7) | 30, App | Accepted 2026-10-02 (hands-on pass) |
| D-42 | 2026-10-01 | General gains "Keep this Mac awake while Sereno runs" (power assertion, default off, note about battery); the sleep banner shows the last sleep → wake pair when the bridge reports one and stays dismissable | §10 | — (slice 7) | 30, 33 | Accepted 2026-10-02 (hands-on pass) |
| D-43 | 2026-10-02 | Capabilities read as names everywhere (`On / off`, `Brightness`, `Color temperature`, `CO₂`…) with the slug as secondary monospace text in pickers; unmapped vendor characteristics read `Vendor characteristic · <first 8 of the id>` and sit last under a "Vendor" group; the name table lives in DeviceKit (`Capability.displayName`) so every layer agrees | §8, §10 | — | 14, 15, 27 | Proposed |
| D-44 | 2026-10-02 | Device Event payload gains `value_text`, `previous_value_text` (formatted by capability: `On`, `72%`, `21.3 °C`, `Secured`) and `capability_name`; generated Notify templates read "Lamp is now on" and show the time as `{{ trigger.changed_at \| format_date }}`, where `format_date` without a pattern means the local month, day and time ("Oct 2 at 11:31 PM" in US English, no year) | §8 | — | DeviceKit, FlowEngine, 14 | Proposed |
| D-45 | 2026-10-02 | "Test this action" on a trigger with no recorded run uses a live sample instead of the declared shape: Device Event = the device's current value (`previous_value` null, `changed_at` now), Schedule = the next fire time, Webhook = an example request; the sheet says "Input: live sample" | §8, §9 | — | 14, 24 | Proposed |
| D-46 | 2026-10-02 | A device reference an import left unmapped shows in the device picker as a warning chip "Unmapped: <ref>" with the text "Choose one of your devices to finish the import" and the picker opens on click; the Flow's validation banner repeats it | §8, §10 | — | 14, 15 | Proposed |
| D-47 | 2026-10-02 | Every configuration form follows one checklist: sentence-case labels, a one-line help under fields whose meaning is not obvious, placeholders that are examples not names, units on numbers, enum options as names with the raw value as secondary text, a value control chosen by the capability's value kind for Device Action, no raw identifiers or JSON unless the field is JSON | §8 | — | 14, 15 | Proposed |
| D-48 | 2026-10-29 | Template fields always use the stacked label (label above, control full width), single-line or not; chips make a one-line template taller than a text field and an inline label column misaligned Notify's Title against its Body. Only plain single-line controls keep the 96 pt label column | §8 | — | 15 | Proposed |
| D-49 | 2026-10-29 | The toolbar carries pane toggles: a sidebar toggle (`sidebar.leading`) at the far left before the Flows popover and an inspector toggle (`sidebar.trailing`) at the far right; tooltips "Hide Sidebar ⌘1" / "Show Sidebar ⌘1" and the same for the inspector ⌘2; ⌘1/⌘2 and the View menu stay | §2.5, §6 | — | 12 | Proposed |
| D-50 | 2026-10-29 | The inspector footer resizes as one block: the resize handle sits on the footer's top edge, above "Test this action", so the button, the TEST RESULT section and the common fields move together | §8 | — | 15 | Proposed |
| D-51 | 2026-10-29 | Every action in the tray and in the Add Action palette shows a tooltip after the system delay: the type's name on the first line and its one-line description on the second ("Notify — Sends a local macOS notification.") | §4 | — | 10, 14 | Proposed |
| D-52 | 2026-10-29 | Supersedes the tray half of D-51: tray tiles show a hover card instead of the system tooltip — 250 ms after the pointer enters a tile, to the right of the rail (8 pt gap, vertically centred on the tile, kept inside the canvas), 240 pt wide, `surfaceRaised` on a hairline border, `radius.popover`, `shadow.popover`, fading in over `motion.fast`; contents: the 26 pt category-tinted icon tile, the type name (13 pt semibold) with the category as 11 pt secondary text, the one-line description, and a tertiary hint "Click to add · Drag onto the canvas"; moving along the rail while a card shows switches it at once (no new delay); it hides on exit, click, drag start or ⎋; the ⌘K rows keep their subtitle | §5 | — | 11 | Proposed |
| D-53 | 2026-10-29 | Hover help is fast: the tray hover card shows the moment the pointer enters a tile (no delay; amends D-52's 250 ms), and every system tooltip (`.help`) in the app appears after 250 ms instead of the AppKit default, set once at launch through the app's `NSInitialToolTipDelay` default (if Catalyst ignores it, the toolbar toggles and the Add Action rows get the same hover-card treatment) | §2.5, §5 | — | 11, 12 | Proposed |
| D-54 | 2026-10-29 | The inspector never grows past its pane: every row, chip and message truncates in the middle (`lineLimit(1)`, `truncationMode(.middle)`) or wraps inside the pane width, the form content is clamped to the pane width and clipped, and the footer fills the pane width with leading alignment so "Test this action", On error and Timeout line up with the form's label column in every action type | §8 | — | 15 | Proposed |
| D-55 | 2026-10-29 | The three panes toggle on ⌘1 / ⌘2 / ⌘3 (sidebar, inspector, runs drawer); ⌘J is dropped (Jorge: "why not command 3?") | §2.5, §7, §9 | — | 12, 21 | Proposed |

PRD text changes (approved edits to `docs/PRD.md`, not design decisions): §3 C3 note and C4 wording, 2026-09-19.
