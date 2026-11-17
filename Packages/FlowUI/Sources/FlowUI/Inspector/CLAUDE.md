# Inspector

The right column: the selected action's generated configuration form, its header, slug row, validation banner and
footer (Test this action, `on_error`, `timeout_seconds`), bulk edits for several actions, the selected edge, and
the Flow's settings when nothing is selected. Package rules: see `Packages/FlowUI/CLAUDE.md`; the device and
capability controls the form uses live in `Controls/Fields/` (`Controls/CLAUDE.md`).

## Rules that bind changes here

- DESIGN §8; ADR 0027 §2 (the document is the only writer), §3 (runtime seam), §5 (generated forms); PRD §7.
- The engine is the only validator: forms edit raw `[String: JSONValue]` config and show `ActionConfigs.issues`;
  never re-validate in a view.
- D-11 footer fields, D-12 slug rename, D-13 sample event, D-15 / D-48 stacked labels for multi-line and template
  fields, D-16 / D-17 rules, D-20 Test, D-45 live sample, D-46 / D-94 unmapped device, D-47 the form checklist
  (sentence-case labels, help line, example placeholders; `FormChecklistTests` enforces it), D-50, D-54 no growth
  past the pane, D-87 to D-95 device fields and the Get state mode (ADR 0033), D-111 temperatures, D-128 a Flow's slug follows its name (`FlowListing.renamed`; `FlowSettingsView` shows `document.slugNote`), D-129 the test result's Copy JSON is a `CopyButton` (no toast), D-136 the trigger's "Held for" row (`FieldSchema.isDisabled` with the reason as its help under Changed, a crossing or a button).
- Every edit is one undoable edit through `EditorDocument+Inspector` (`update(_:_:)`, typing coalesces).

## Where things live

| Path | What |
|---|---|
| `InspectorView` | Chooses action, multi-select, edge or Flow settings; reloads `InspectorData` on `reloadKey` |
| `ActionInspector`, `ActionIconTile`, `InspectorBanner`, `SlugEditing` | One action: header, slug row, banner |
| `ActionSchemas`, `FieldSchema` | The form of each of the 11 types, mirroring FlowEngine `Config/` (`ActionSchemas.table`) |
| `InspectorFieldRow`, `InspectorFieldCoding` | A schema row to its control; raw config read / write |
| `InspectorData` | The Home as the form sees it: devices, live `feed` while a picker is open, `knownNames`, `isHomeLoaded`, last-run samples, credential names |
| `InspectorFooter`, `TestActionSheet`, `TestResultFormatting` | Test this action and its result; footer fields |
| `RulesEditor`, `RulesModel`, `ScheduleSummary`, `DeviceEventValueStyle` | Condition rules; the Schedule summary line; text or number Range |
| `FlowSettingsView`, `MultiSelectionView` | Nothing selected; several selected |

## Invariants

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

**Add a field kind.** A case in `FieldKind` (`Controls/FieldKind.swift`), its control under `Controls/Fields/`, its
mapping in `InspectorFieldRow`, and the stored-value coding in `InspectorFieldCoding` if it is not plain. Follow D-47.

## Tests

```sh
cd Packages/FlowUI && swift test --filter "Inspector|ActionSchemas|FormChecklist|SetTo|DeviceCondition"
cd Packages/FlowUI && swift test --filter "LegacyCapability|Rules|Schedule"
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
