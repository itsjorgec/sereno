# Inspector

The right column: the selected action's generated configuration form, its header (name, then "<Type> · <slug>
auto"), its problems (each once, D-137) and footer (Test this action, `on_error`, `timeout_seconds`; for HTTP
Request these two are in its Settings tab, D-138), bulk edits for several actions, the selected edge, and
the Flow's settings when nothing is selected. Package rules: see `Packages/FlowUI/CLAUDE.md`; the device and
capability controls the form uses live in `Controls/Fields/` (`Controls/CLAUDE.md`).

## Rules that bind changes here

- DESIGN §8; ADR 0027 §2 (the document is the only writer), §3 (runtime seam), §5 (generated forms); PRD §7.
- The engine is the only validator: forms edit raw `[String: JSONValue]` config and show `ActionConfigs.issues`;
  never re-validate in a view.
- D-11 footer fields, D-12 slug rename, D-13 sample event, D-15 / D-48 stacked labels for multi-line and template
  fields, D-16 / D-17 rules, D-20 Test, D-45 live sample, D-46 / D-94 unmapped device, D-47 the form checklist
  (sentence-case labels, help line, example placeholders; `FormChecklistTests` enforces it), D-50, D-54 no growth
  past the pane, D-87 to D-95 device fields and the Get state mode (ADR 0033), D-111 temperatures, D-128 a Flow's slug follows its name (`FlowListing.renamed`; `FlowSettingsView` shows `document.slugNote`), D-129 the test result's Copy JSON is a `CopyButton` (no toast), D-136 the trigger's "Held for" row (`FieldSchema.isDisabled` with the reason as its help under Changed, a crossing or a button), D-137 the cleaned-up form (problems once, hairlines, key/value sections, labels stay leading per D-60), D-138 the HTTP Request body (request bar, tabs, grid, Auth, pill).
- Every edit is one undoable edit through `EditorDocument+Inspector` (`update(_:_:)`, typing coalesces).

## Where things live

| Path | What |
|---|---|
| `InspectorView` | Chooses action, multi-select, edge or Flow settings; reloads `InspectorData` on `reloadKey` |
| `ActionInspector`, `ActionIconTile`, `SlugEditing` | One action: header with the slug line, top line, form, sample |
| `InspectorProblems`, `InspectorProblemViews` | Every problem of one action and where it is drawn: under its field, by its control (open device), the thin top line, or the HTTP pill; `InspectorProblemProbe` (DEBUG) counts what is on screen |
| `KeyValueEditor`, `KeyValueRows` | A JSON object field as rows: `.compact` section (D-137) or `.grid` with tick boxes (D-138); nested values keep `JSONEditor` |
| `HTTPRequestBody`, `HTTPRequestLayout`, `HTTPAuth` | HTTP Request: request bar, tab strip and tabs from `FieldSchema.httpPlacement`; the Auth helper over Headers / Params |
| `InspectorViewState` | Per open Flow, never saved: the HTTP tab per node, key/value rows (unticked ones) and Raw mode |
| `RunCommandForm`, `RunCommandInspectorForm` | Run Command (D-166): popup of Ready commands from `AppModel.commandCatalog`, the status lines, one row per header parameter with its help and rule problems (literals checked with `CommandArguments.check`, templates when the step runs), keys the header lacks with Remove, Output; also the node line (D-169) and its warning (D-168). The footer's Test reads "Running… N s" with Stop waiting (`AppModel.stopWaitingForTest()` drops the late result) |
| `WebhookListenModel`, `WebhookListenSection`, `WebhookCaptureDetail`, `WebhookListenText`, `WebhookListenService` | The Webhook trigger's "Test requests" group (D-180, ADR 0046): one model per open Flow (`EditorDocument.webhookListen`, closed by `AppModel.open`), fed by `AppRuntime`'s session and capture stream through `WebhookListenService`; edits re-arm through `EditorDocument.didChangeFlow`; the list survives a stop; "Use as sample event" sets `chosenSample`, which `InspectorView` lays over `InspectorData.samples` (`setTestSample`) and `AppModel.testSampleInput` gives the step after the trigger; the node footer travels in `CanvasDeviceNames.listenFooters`. Captures are memory only: never log, store or export them |
| `WebhookSecretRow`, `WebhookSecretModel` | Under the Webhook trigger's empty Secret field (D-181, ADR 0047): the mask `•••••••`, Copy and Rotate. Touch ID on every press (`AppModel.authenticateOwnerEveryTime`), the value from `AppRuntime.copyWebhookSecret` / `rotateWebhookSecret` straight to `SecretClipboard`, never drawn or kept; Rotate confirms first and re-arms the listener (`WebhookListenModel.rearm`). Not offered for a user's credential |
| `ActionSchemas`, `FieldSchema` | The form of each of the 13 types, mirroring FlowEngine `Config/` (`ActionSchemas.table`) |
| `InspectorFieldRow`, `InspectorFieldCoding` | A schema row to its control; raw config read / write |
| `InspectorData` | The Home as the form sees it: devices, live `feed` while a picker is open, `knownNames`, `isHomeLoaded`, last-run samples, credential names |
| `InspectorFooter`, `TestActionSheet`, `TestResultFormatting` | Test this action and its result; footer fields |
| `RulesEditor`, `RulesModel`, `ScheduleSummary`, `DeviceEventValueStyle` | Condition rules; the Schedule summary line; text or number Range |
| `FlowSettingsView`, `MultiSelectionView` | Nothing selected; several selected |

## Invariants

- Every problem is drawn once (D-137): `InspectorProblems` is built from `EditorDocument.issues` only, and each
  problem has one placement (`inline`, `byControl`, `fieldless`). A new place that shows a problem must take it from
  there and draw it with `InspectorProblemText`; `InspectorProblemsHostedTests` fails on a repeat.
- An unticked key/value row lives only in `InspectorViewState`; `KeyValueRows.object` (ticked rows with a key) is
  all that reaches `config`. Write through `InspectorViewState.edit(_:field:in:_:)`. `JSONValue` is
  `ExpressibleByNilLiteral`: to remove a key write `JSONValue?.none`, never a bare `nil` in a ternary (it becomes
  `.null`).
- Legacy `custom(<UUID>)` capabilities (ADR 0034 §7): `InspectorFieldCoding.resolvedLegacyCapability` /
  `resolvingLegacyCapability` / `storingResolvedCapability` show the capability the characteristic became and store
  the user's edit back; `InspectorFieldRow` keeps `storedConfig` (saved) apart from the resolved `config` (shown).
  `EditorDocument.adoptRewrittenCapabilities(from:)` takes the store's one-time rename into the open Flow with no
  undo entry (undo and redo snapshots are updated too), fed by `AppModel.reloadChanged(_:)` from
  `RuntimeEvent.flowsChangedInStore` (`RunsModel` ignores that event).
- `InspectorNowFeed` is the one live feed for "Now", the "Set to" mark and the "now" clause.
- `InspectorData.isHomeLoaded` (the hub has answered: connected, reconnecting, access refused or a failed connect; a
  refused connect reads `notAuthorized`, `DeviceHub.state(afterFailedConnect:reported:)`, so the permission sheet
  shows) gives the device picker its empty state; the rule is `Controls/Fields/HomeAnswer`, shared with the canvas.
- `DeviceEventValueStyle` decides text or number for the trigger's value per step, capability and condition, never
  per keystroke.
- HomeKit answers about 8 s after launch, so `InspectorView.reloadKey` includes the device count
  (`status.deviceCount`); otherwise a restored Flow shows every device as a raw id "not in this Home" (7c.7).

## How to extend

**Add a config field.** FlowEngine `Config/` first (parse, `issues(in:)`, output shape;
`Packages/FlowEngine/CLAUDE.md`), then the row in `ActionSchemas.table`, then the skill reference
(`.claude/skills/sereno-flows/references/actions.md`, ADR 0036). A type missing from the table fails
`ActionSchemasTests`.

**Add an HTTP Request field.** Give its `FieldSchema` an `http:` placement (the bar or a tab); `HTTPTabMapTests`
fails on a field with none.

**Add a field kind.** A case in `FieldKind` (`Controls/FieldKind.swift`), its control under `Controls/Fields/`, its
mapping in `InspectorFieldRow`, and the stored-value coding in `InspectorFieldCoding` if it is not plain. Follow D-47.

## Tests

```sh
cd Packages/FlowUI && swift test --filter "Inspector|ActionSchemas|FormChecklist|SetTo|DeviceCondition"
cd Packages/FlowUI && swift test --filter "LegacyCapability|Rules|Schedule"
cd Packages/FlowUI && swift test --filter "HTTPTabMap|KeyValueRows|HTTPAuth|InspectorProblems|inspectorProblemsShowOnce"
```

`SchemaFixtures` builds the Flows the schema tests read; `InspectorIntegrationTests` drives the document through an
in-memory `AppRuntime` on `SimulatedBackend`.

## Gotchas

- `ModifierKeys` reads ⌥ through `NSClassFromString("NSEvent")` because SwiftUI's modifier-key APIs are unavailable
  on Catalyst; it is not an AppKit import and must stay that way.
- A trigger's threshold value is rendered once at registration with an empty context (DeviceKit), so the threshold
  `{{ }}` button is of little use; keep, remove or ADR is an open owner question (PLAN "Follow-ups from
  2026-11-05").
- `InspectorEditingProbe` makes the shell's editing shortcuts stand down while an inspector text input has the
  keyboard (`AppModel.isEditingText`); a new text input inside the inspector must be seen by it.
