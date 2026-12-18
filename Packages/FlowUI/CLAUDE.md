# FlowUI

Everything the user sees: the app shell, sidebar, inspector, runs drawer, Dashboards, Devices, Data, Credentials,
Settings, the import sheet, command palette, template editor and the UIKit canvas. It reads and commands the runtime
only through `AppRuntime` (FlowServices) and the `HostServices` seam. It must never import HomeKit,
`HomeKitAdapter`, AppKit (outside one guarded clipboard fallback) or ServiceManagement, and views never see GRDB or
`URLSession`. Directory guides (read the one for the folder you work in): see "Sub-maps" below. Repo-wide rules: see
the root `CLAUDE.md`.

## Layering

- Depends on every other package except `HomeKitAdapter`: `FlowEngine`, `FlowFormat`, `FlowStore`, `DeviceKit`,
  `FlowServices`, plus `SimulatedBackend` for previews (`Package.swift`). ADR 0016, ADR 0027 §3.
- UIKit code sits under `#if canImport(UIKit)` so `swift build` on macOS still compiles. SwiftUI-only and logic
  files stay UIKit-free. `scripts/check-imports.sh` allows `SwiftUI`/`UIKit`/`AppKit` only in FlowUI and `App/`.
- macOS-only calls (login item, Dock icon, status item, power assertion, resize cursors, the Touch ID prompt) go
  through `HostServices` (`App/HostServices.swift`); the App implements them (ADR 0028 §1). Previews use
  `NoHostServices`, which keeps `sensitiveConfirmation` `unavailable` and never prompts. FlowUI never imports
  `LocalAuthentication` (`scripts/check-imports.sh` rule vi).

## Map

All under `Sources/FlowUI/`.

| Folder | Responsibility | Key types |
|---|---|---|
| `App/` | Root state, editor document, undo, clipboard, Back / Forward; the scripts-folder catalog (`AppModel+Commands`: `commandCatalog`, read through `commandsService`, any `CommandsService`, after load, on `RuntimeEvent.commandsChanged` and when a Run Command form appears, ADR 0042) | `AppModel`, `AppModel+Navigation`, `AppModel+SensitiveActions` (Touch ID gate), `SensitiveWrites`, `NavigationHistory`, `EditorDocument`, `UndoStack`, `HostServices` |
| `Shell/` | Window layout, toolbar, sidebar, panes | `AppShellView`, `SidebarView`, `ResizeHandle` |
| `Inspector/` | Generated config forms (cleaned-up form D-137; HTTP Request request bar and tabs D-138), problems shown once, footer, test (own guide) | `ActionSchemas`, `FieldSchema`, `InspectorFieldRow`, `InspectorProblems`, `KeyValueEditor`, `HTTPRequestBody`, `InspectorData` |
| `Controls/` | Shared controls, device and capability fields, date-time picker, `SectionGrid/`, `TableFilter/` (own guide) | `FieldKind`, `Buttons`, `Chips`, `Toast`, `SectionGrid`, `DateTimeField` |
| `Template/` | `{{ }}` editor, pills, autocomplete | `TemplateEditor`, `AutocompleteModel`, `PillSegmenter` |
| `Palette/` | Command palette, menu model, keymap | `MenuCommand`, `ShellMenuBindings`, `KeyboardMap` |
| `Runs/` | Runs drawer; waiting runs (D-145: "Waiting for approval", Cancel run…, the question asked; `RunsModel+Approvals`, `ApprovalRunText`); a Run Command step's summary line, "Ran:" line (argv rebuilt from the emitted `params` and the current header) and "Error output" (D-167, `RunCommandRunText`, `RunCommandViews`) | `RunsDrawerView`, `RunsModel`, `RunStepsPane` |
| `Dashboards/` | Dashboards section: list, grid, panels (the only `import Charts`), editor, time range (own guide) | `DashboardModel`, `DashboardDocument`, `PanelRunner` |
| `Devices/` | Devices table and device page (own guide) | `DevicesModel`, `DevicesTable`, `DevicePageView`, `LatestWinsWriter` |
| `Data/` | Data overview, grid, query mode, sheets (own guide) | `DataModel`, `DataGrid`, `BuiltInTable`, `DataOpenRequest` |
| `Docs/` | The Docs section (ADR 0043, D-171 to D-178): bundled `docs/guides` pages read through DocsKit, the page list with search, the reading column, callouts, example cards (Copy, Open in Sereno), Learn more targets (own guide) | `DocsModel`, `DocsSource`, `DocTopic`, `DocsSection`, `DocPageView`, `DocBlockView`, `DocExampleCard` |
| `Credentials/` | Credentials section (names and kinds only, ADR 0019) | `CredentialsModel`, `CredentialsTable` |
| `Import/` | Import plan and mapping sheet for a `sereno.flow` or a `sereno.dashboard` (by `format`, D-127: tables read, missing user tables, refused tables, Replace / Import as copy); ⌘V on the Flows list with no Flow open sends a whole `sereno.flow` document on the clipboard through the same sheet (`AppModel.pasteFlow()` → `pendingPaste`, `ImportPlan.isFlowDocument`, D-122), and ⌘V on the Dashboards list page a `sereno.dashboard` (`AppModel.pasteDashboard()`, `ImportPlan.isDashboardDocument`); both keys live in `ShellKeyCommands`. Dashboard export is `App/AppModel+Export.swift`. ⌘V on Settings › Custom capabilities plans a `sereno.capability_aliases` paste ("3 new, 1 already named here", Replace / Keep mine, Writable arrives off) | `ImportPlan`, `ImportSummary` ("What it does", D-134; `scripts` for "Runs the script …", D-168), `ImportCommandRow` (the Commands section over FlowFormat's `FlowCommands.uses(in:catalog:)`, D-168), `DashboardImportPlan`, `ImportModel`, `ImportSheet`, `CapabilityAliasesPastePlan` + `CapabilityAliasesPasteSheet` |
| `Settings/` | Settings panes; MCP (`MCPPane`, D-139: client-generic words, URL, Claude Code command, JSON for other clients); Custom capabilities (D-130, ADR 0037 §8): `SectionGrid` over one row per characteristic UUID a device reports or an alias names, inline Name, copy cell, ⋯ menu, rows that open to their devices (D-135; a nested row opens the device page through `AppModel.showDevicePage`); the row editor sheet (D-131) with its pure `CustomCapabilityDraft`; the Flow usage for the confirm is computed from the Flows list (`CustomCapabilityFlowUsage`), not by the runtime; ⌘C / ⌘V reach the pane through `AppModel+CapabilityAliases` (`CustomCapabilitiesKeyTarget`) and `ShellKeyCommands`; Approval channels (D-146, ADR 0040 §4 to §6): the channel list with status words, the per-kind editor, the public URL and vendor URLs with copy, Check reachability, the guides' entry points; it reaches the runtime only through `ApprovalChannelsService`; Commands (D-163 to D-165, ADR 0042 §10): the scripts folder, one row per script with its status, Approve… (Touch ID, after the whole file is shown), Test run, Revoke, the Terminal setup guide; it reaches the runtime only through `CommandsService` | `SettingsView`, `SettingsPane`, `SettingsModel` (`DeviceLogForm` = the four `device_log.*` keys), `CustomCapabilitiesModel` (+ `CustomCapabilitiesService`, `CustomCapabilitiesListing`), `CustomCapabilitiesPane`, `CustomCapabilitySheet`, `ApprovalChannelsPane`, `ApprovalChannelsModel`, `ApprovalChannelEditor`, `ApprovalChannelDraft`, `ApprovalChannelStatus`, `ApprovalChannelsService`, `CommandsPane`, `CommandsModel`, `CommandApprovalSheet`, `CommandTestRunSheet` |
| `Guides/` | Numbered setup guides (D-147; ADR 0040 §6): Slack, Discord, Teams, Tailscale Funnel, Cloudflare Tunnel, rendered from data whose text follows `docs/guides/approvals-setup.md`; copy buttons, a credential step that saves to the Keychain (refuses an existing name), progress kept per guide | `ApprovalGuides` (the catalog), `Guide`, `GuideStep`, `GuideView`, `GuideProgressStore` |
| `JSON/` | JSON viewer and editor | `JSONViewer`, `JSONEditor` |
| `Theme/` | Tokens and theme preference | `DesignTokens`, `ThemePreference` |
| `Canvas/` | UIKit canvas, see its own guide | `CanvasView`, `CanvasHost`, `LayerTreeRenderer` |

## Sub-maps

- `Sources/FlowUI/Canvas/CLAUDE.md`: the UIKit canvas, its seam, perf targets.
- `Sources/FlowUI/Dashboards/CLAUDE.md`: panel runs, bucket ladder, refresh window, perf and hover rules.
- `Sources/FlowUI/Controls/CLAUDE.md`: `SectionGrid`, filters and header menus, device fields, `SliderScale`, the
  date-time picker, the hosted-test rules.
- `Sources/FlowUI/Data/CLAUDE.md`: the Data grid's perf rule, Built-in tables, opening Data from elsewhere.
- `Sources/FlowUI/Devices/CLAUDE.md`: the device page, live writes and verification, the device log.
- `Sources/FlowUI/Inspector/CLAUDE.md`: generated forms, legacy capabilities, live "Now", field recipes.
- `Sources/FlowUI/Docs/CLAUDE.md`: the Docs section, Learn more topics, example cards, link handling.

## Invariants

- UI state is `@MainActor`; `AppModel` is `@MainActor @Observable`. `EditorDocument` owns one `Flow` value and is
  the only writer: undo, validation, 1 s autosave and trigger re-registration all hang off it (ADR 0027 §2).
  Add edits there, never in a view. No `@unchecked Sendable` or `nonisolated(unsafe)` (none exist today).
- The engine is the only validator: forms edit raw `[String: JSONValue]` config and show `ActionConfigs.issues`.
- Tokens only: colours, sizes, radii, motion come from `DesignTokens` (`Typography`, `Spacing`, `Radius`, `Metrics`,
  `Motion`, `Colors`, `Shadows`; `Theme/DesignTokens.swift`). Colours are colorsets in `Resources/Colors.xcassets`
  with light and dark values, mirrored in DESIGN §2. No literal `Color(...)`, hex or magic point sizes in views.
- Every view has a `#Preview` that compiles; use `ControlPreviewPair` for light and dark side by side.
- Secrets: credential values are write-only in the UI, never rendered, logged, copied or exported (ADR 0019); the
  one copy is a generated webhook secret's Copy / Rotate (ADR 0047, `WebhookSecretModel`), never drawn.
  Exports show names only; the redactor runs before `AppModel.pendingExport` is set (in FlowServices for backup and
  diagnostics, in `AppModel+Flows` / `AppModel+Export` for a Flow and a dashboard). The canvas ⌘C copy is redacted too
  (`EditorDocument.credentialNames`), so a literal secret typed into a config does not survive a copy.
- Files move only through `.fileExporter` / `.fileImporter` / drop with security scope (ADR 0018, ADR 0029 §4).
- Touch ID (ADR 0038, D-133): every sensitive gesture goes through `AppModel.confirmSensitive(_:)`
  (`App/AppModel+SensitiveActions.swift`), the one call site; it is `true` at once unless the host's setting is
  `on`, allows one prompt at a time (the prompt holds a token in `navigationBlocker`, so Back / Forward stand
  down) and the reason is product words (`SensitiveWrites`, `SensitiveReason`). The gates: `setEnabled(true, for:)`,
  `EditorDocument.performSave()` through `EditorCommandHandling.confirmSave(of:replacing:)` (a refusal reverts to
  `lastSaved` as one undo entry), `SettingsModel.applyWebhook()`, the four Settings › MCP gestures
  (`applyMCP()` turning access on, `revealMCPToken()`, `copyMCPConnectLine()` and `copyMCPConnectJSON()` under one
  reason, `rotateMCPToken()`; `copyMCPURL()` never asks) and
  `CredentialsModel.delete(name:)` through their `confirmSensitive` closure (`AppModel.sensitiveConfirmer`),
  `ExportModel.run`, and the setting's own off (`StartupModel`). Cancel changes nothing and shows nothing. Two
  gestures ask **every time**, whatever the setting says, through `HostServices.authenticateOwner`: approving a Run
  Command script (`CommandsModel`) and Copy / Rotate of a generated webhook secret
  (`AppModel.authenticateOwnerEveryTime`, ADR 0047; the value goes to the clipboard through `Controls/SecretClipboard`,
  local only, two minutes, never drawn). A new sensitive gesture needs an ADR change first.
- UI rules live in `docs/DECISIONS.md` as `D-NN` rows (spec in `docs/DESIGN.md`). Check the table before changing
  layout, labels or shortcuts; tests such as `FormChecklistTests` enforce some of them.

## How to extend

**Add a Settings pane.** Add a case, `title` and `symbol` to `SettingsPane` (`Settings/SettingsPane.swift`), a pane
view `Settings/<Name>Pane.swift`, and a `case` in `SettingsView.paneBody`. Put state in `SettingsModel`. Deep links
use `model.settingsPane` (`SettingsPane.init(deepLink:)`).

**Add an inspector field kind or config field.** See `Sources/FlowUI/Inspector/CLAUDE.md`.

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
A wall-clock performance budget uses `PerfBudget.scaled(<local budget>)` (`Tests/FlowUITests/App/PerfBudget.swift`):
unchanged locally, times 3 when `CI=true`; the rule is in `Packages/FlowEngine/CLAUDE.md` "Testing".

Hosted tests (an offscreen window counting view bodies through a DEBUG probe) all live inside the one
`.serialized` suite `SectionGridInvalidationTests`, because probes are global and views are shared across sections;
the rules are in `Sources/FlowUI/Controls/CLAUDE.md`. A new local-day or calendar test belongs in `DATE_SUITES`
(`.github/workflows/ci.yml`), which CI runs again under `TZ=America/Chicago` and `TZ=Pacific/Auckland`.

## Gotchas

- A `.sheet` on Catalyst opens page-sized unless its content sets `.presentationSizing(.fitted)` (or an explicit
  frame); every sheet does.
- Back / Forward (D-101): `AppModel+Navigation` derives `currentPlace` from the sections' own state and one
  `withObservationTracking` loop records it a turn later, so navigation code never touches `NavigationHistory`
  (pure, `App/NavigationHistory.swift`; the model side is
  `App/AppModel+Navigation.swift`). A new place type or a new way to open one only has to show up in
  `currentPlace` and `restore(_:)` (the Docs page is `NavigationPlace.docs(pageID)`, opened only through
  `AppModel.showDocs(...)`); anything that sets a place across two turns records a stray entry, which is why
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
- UIKit files compile to nothing under `swift test`; a green test run does not prove the Catalyst build. Run
  `scripts/build-app.sh --no-sign` before claiming UI work done.
- `NavigationSplitView` is not used: D-19/D-28 need the hand-made 6 pt `ResizeHandle` (ADR 0027 §1).
- Resize cursors on Catalyst need the bridge; UIKit resets them on pointer move, so the handle re-sends on hover.
- ⌘F needs an open Flow and yields to the sidebar search when focused (D-05); ⌘K and ⌘⇧F work without one.
- Template fields always use the stacked label (D-48); rules rows too (D-15). A JSON object field is a key/value
  section that draws its own label line (D-137).
- HomeKit connects ~8 s after launch, so any view that snapshots `hub.devices()` must key its reload on the
  device count (`status.deviceCount`), as `InspectorView.reloadKey` does; otherwise a restored Flow shows every
  device as a raw id "not in this Home" (7c.7).
- Undo is snapshot-based and coalesces typing within 500 ms; do not add per-edit inverse commands.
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
- Homes (ADR 0041, D-157 to D-162): `App/AppModel+Homes.swift` holds the selection (`homeSelection`, else the
  runtime's `isSelected` home in `status.homes`) and `homeScope` (`nil` with one home or none, so nothing filters);
  the rules are pure in `App/HomeScope.swift`. Anything that lists Flows for the user reads `homeFlows` /
  `visibleFlows`, devices `DevicesModel.homeDevices`; slugs and Send to Flow targets are per home
  (`sameHomeFlows(as:)`, `otherFlows(than:)`). `open(_:)` calls `reveal(home:)`, so every way to open a Flow of
  another home switches the picker first; `trackHomeScope()` closes what the new home does not own. "Duplicate to
  home…" is `Import/DuplicatePlan.swift` on the import sheet (`pendingDuplicate`, step 1 `DuplicateHomeSheet`).
  The runs drawer's all-Flows scope of one home is filtered in the store (`RunRepository.runs(home:)`: the home's
  Flows and unassigned ones), never page by page in memory; `reconcileHomeScope()` also reloads the Dashboards list.
- Gotchas that belong to one folder (Dashboards, Data, Devices, Inspector, Controls, Canvas) are in its sub-map.

## Read next

ADR 0027 (shell, state, canvas seam), 0015 (canvas), 0016, 0028 §1, 0029 §1; `docs/DESIGN.md` §2 tokens, §7
keyboard map, §8 inspector, §12 components; `docs/DECISIONS.md`; PLAN "Open items surfaced in slice 6".
