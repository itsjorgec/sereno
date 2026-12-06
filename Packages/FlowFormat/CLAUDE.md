# FlowFormat

The `.flow.json` export and import contract (PRD §10, ADR 0009): a hand-written Codable document, a bundled JSON
Schema, a validator, an exporter and importer between `Flow` and the document, a diff, and the backup document
with its secret redactor (ADR 0029). Pure Swift. It must never do UI, touch SQLite, the Keychain or HomeKit, make
network calls, or write files itself (the app writes through save panels). Repo-wide rules are in the root
`CLAUDE.md`.

## Layering

- Imports: FlowEngine and Foundation. `Package.swift` lists FlowEngine as the only dependency.
- Imported by: FlowServices (diagnostics, backup) and FlowUI (import sheet, export), per ADR 0016.
- `scripts/check-imports.sh` fails on `UIKit`, `AppKit`, `SwiftUI`, `HomeKit`, `GRDB` or `Combine` under
  `Packages/FlowFormat/Sources`.
- Why pure: the format is the contract that sharing and the later MCP server build on
  ([ADR 0009](../../docs/adr/0009-flow-export-format-in-mvp-community-sharing-phase-2.md)).

## Map

| File (`Sources/FlowFormat/`) | Responsibility | Key types |
|---|---|---|
| `FlowFormat.swift` | Envelope constants, `decode`, `encode`, schema access | `FlowFormat` |
| `FlowDocument.swift` | The decoded shape, one-to-one with the schema | `FlowDocument` |
| `FlowFormatError.swift` | Codec, importer and exporter failures | `FlowFormatError` |
| `FlowValidator.swift` | Structural validation, reusing `Flow.validate()`; `validate(_:commands:)` adds the catalog findings; a credential in a Run Command parameter carries `credential_misuse: ` (ADR 0042 §10) | `FlowValidator` |
| `FlowCommands.swift` | A Flow's Run Command steps against this Mac's `CommandCatalogSnapshot` (passed in; FlowFormat knows no folder): the import sheet's per-command data (D-168) and the app-side warnings `command_unknown`, `command_not_ready`, `command_param_unknown`, `command_param_missing`, `command_param_invalid` (literals only) | `FlowCommands`, `FlowCommandUse`, `FlowCommandStep` |
| `FlowImporter.swift` | Document to `Flow`, optional device mapping | `FlowImporter`, `DeviceMapping` |
| `FlowExporter.swift` | `Flow` to document, raw device ids to refs | `FlowExporter` |
| `DeviceReference.swift` | The `$device.<ref>` syntax | `DeviceReference` |
| `FlowDiff.swift` | What importing over an existing slug would change | `FlowDiff` |
| `DashboardDocument.swift` | One dashboard as `sereno.dashboard` (ADR 0031 §2); version 2 adds `home_scope` (`"home"` / `"all"`, never which home, ADR 0041 §9); the stored time range (D-119) | `DashboardDocument`, `DashboardTimeRange` |
| `DashboardValidator.swift` | Structural checks of a dashboard document (strict keys, panels, grid, `home_scope`), plus one error per panel whose SQL names a table outside the allowlist or a parameter outside `:from`, `:to`, `:bucket_seconds`, `:home` | `DashboardValidator` |
| `DashboardSQL.swift` | The tables and parameters a panel's SQL names, read from the text (never run), and how the query guard treats each (D-127) | `DashboardSQL` |
| `BackupDocument.swift` | "Export everything" document; version 5 adds `homes` (`ref`, `name`), `flow_homes` and `dashboard_homes` (refs aligned with `flows` / `dashboards`; names only, never a HomeKit id; `homeMapping(to:)` maps by unique exact name, ADR 0041 OQ4), version 4 adds `approval_channels` (ADR 0040; names and ids only, `pending_approvals` never), version 3 adds `capability_aliases` (ADR 0037), version 2 `dashboards` (D-127); older versions still read | `BackupDocument` |
| `CapabilityAliasesDocument.swift` | `sereno.capability_aliases` v1 (ADR 0037 §6): strict keys, `writable` always written false and dropped on read | `CapabilityAliasesDocument` |
| `CapabilityAliasesValidator.swift` | UUID shape, name and unit rules, Kind and Treat-as agreement; a hand-copied table of the 49 standard slugs (mirror of DeviceKit `Capability`) | `CapabilityAliasesValidator` |
| `SecretRedactor.swift` | Masks token-shaped strings | `SecretRedactor` |
| `DocumentReport.swift` | One validation pass as `severity: path: message` lines plus an exit status (ADR 0036) | `DocumentReport` |
| `Schema/flow.v1.schema.json` | The published JSON Schema (a bundled resource) | n/a |

`Sources/sereno-validate/main.swift` is the `executableTarget` behind `swift run --package-path Packages/FlowFormat
sereno-validate <file | ->`: it reads the bytes and prints `DocumentReport.text`, nothing more (ADR 0036). Flows and
dashboards and capability alias documents all go through it; the input's `format` picks the validator.

## Invariants

- Swift 6 mode. All types are `Sendable` values; there is no shared state and no `@unchecked Sendable`.
- Strict decoding: every object in the schema has `additionalProperties: false`, and `FlowDocument` rejects unknown
  keys with `FlowFormatError.unknownKey(path:)`. Do not loosen this to be lenient with newer files; bump the
  version instead.
- `decode` accepts `format_version` in `1...FlowFormat.formatVersion` and the exact `formatIdentifier`
  (`sereno.flow`). `BackupDocument` has its own identifier and version.
- Encoding is deterministic: pretty, sorted keys, trailing newline. The same document encodes to the same bytes.
- Exports never contain secrets, run history or raw device ids. Devices become `$device.<ref>` strings resolved
  through `device_refs`; credentials appear as `{{ credentials.<name> }}` templates plus `credential_refs` names.
  Keychain values never reach this package (ADR 0019).
- `SecretRedactor` masks to `•••` and runs on every string of the backup (approval channels included: name and
  config, keeping a 64-hex `public_key`, ADR 0040 §6) and diagnostics documents, and on every
  exported dashboard (name, description, titles, SQL, options; D-127). It must not touch `$device.` refs, `{{ }}`
  template regions, slugs or timestamps (ADR 0029 §3). It leaves the sample dashboards byte-identical
  (`SkillExamplesTests.dashboardExamplesAreTheAppsOwnExports`).
- `DashboardSQL` mirrors FlowStore's allowlist by name (`user_*`, the three `builtin_*` views, `device_state_log`,
  `devices_cache`, `json_each` / `json_tree`); a change to `UserTables.builtinViews` or its admitted tables changes
  `DashboardSQL` in the same change. It is a lexical reading for the import sheet and `sereno-validate`, not the
  guard: FlowStore still checks the compiled statement at query time.
- Five app versions live in `FlowFormat.swift`: `exportedAppMinVersion` ("0.1.0", the floor of an export),
  `capabilitySetV2AppMinVersion` ("0.2.0"), `approvalsAppMinVersion` ("0.3.0", any `approval` action or a Device
  Event with `ignore_flow_writes: true`, ADR 0040 §9), `multiHomeAppMinVersion` ("0.4.0", a template reading
  `flow.home`, `flow.home_id` or `trigger.device.home`, `readsHome(_:)`, ADR 0041 §9) and `runCommandAppMinVersion`
  ("0.5.0", any `run_command` action, ADR 0042 §10, which wins over all); `FlowExporter` writes
  `appMinVersion(for:)` into `requires.app_min_version` (0.2.0 when a Device Event or Device Action names one of the
  29 ADR 0034 slugs and no approvals feature is used). `currentAppVersion` ("0.5.0") is what the
  running build compares against; raise it with the app's version.
- `FlowImporter.checkAppVersion(_:appVersion:)` throws `FlowFormatError.requiresNewerApp(required:)` ("This Flow
  needs Sereno 0.3.0 or newer." for an approvals Flow) when `requires.app_min_version` is newer; `FlowImporter.flow(from:)` calls it
  first, and the import sheet's `ImportPlan.make` calls it before the mapping. A version that does not parse is
  accepted (`FlowFormat.appVersion(_:satisfies:)`), so an odd string never blocks an import.
- Imported Flows start disabled at version 1 (`FlowImporter`), so nothing fires before the user reviews it.
- Run Command (ADR 0042 §10): the document rules (slug, `params` of scalars or templates, credential → error) come
  from FlowEngine's `RunCommandConfig`; everything that needs the scripts folder is a **warning** and only appears
  when the app passes a catalog (`FlowValidator.validate(_:commands:)`, `FlowCommands.uses(in:catalog:)`).
  `sereno-validate` never passes one. Nothing about a command blocks an import. Approvals are per Mac:
  `BackupDocument` has no field for them and must never gain one; `SecretRedactor` needs nothing new (a config holds
  a slug and parameter values, and a credential cannot be among them).
- Import is validation first: `FlowImporter.flow` throws `FlowFormatError.invalidDocument` on any error-level
  `FlowIssue`; warnings do not block.
- The format is a public contract an assistant writes against (ADR 0036): a change to `FlowDocument`, the schema,
  a config field (FlowEngine `Config/`), a capability slug or a template filter updates
  `.claude/skills/sereno-flows/references/` in the same change, and `SkillExamplesTests` must stay green.

## How to extend

**Add an optional field to the document** (stays at version 1 only if old readers lose nothing; otherwise bump):
1. Add it to the right nested type in `FlowDocument.swift` with its `CodingKeys` entry and decode/encode handling.
2. Add it to `Schema/flow.v1.schema.json`. The Swift decoder is hand-written and does not run the schema, so the
   two must be edited together.
3. Teach `FlowExporter` and `FlowImporter` about it, add a fixture under `Tests/FlowFormatTests/Fixtures/` (and
   `Fixtures/` at the repo root if it is a public sample), and test the round trip.

**Bump `format_version`** (a breaking change):
1. Raise `FlowFormat.formatVersion` in `FlowFormat.swift`. Readers keep accepting the older range.
2. Add `Schema/flow.v2.schema.json`, keep v1 untouched, and update `schemaURL`/`schemaData()`. Note the resource
   name `flow.v1.schema` is hard-coded in `schemaURL`.
3. Keep decode paths for every older version, with tests per version.
4. Record the change in an ADR (supersede or amend 0009) and in `CHANGELOG.md`. Do the same for `BackupDocument`.

**Add a validator rule**: `FlowValidator` delegates to `Flow.validate()`. Add the rule in FlowEngine
(`Model/Flow+Validation.swift`), where the canvas also benefits; only document-level checks that need
`FlowDocument` shape belong here. A new action type is out of scope (ADR 0005 as amended by ADR 0040 and
ADR 0042 fixes 13; see `ActionType` in FlowEngine).

**Extend redaction**: edit `SecretRedactor.swift` and add a positive and a negative case to
`Tests/FlowFormatTests/SecretRedactorTests.swift`. Prefer false positives to leaks. The run threshold is 24 characters; URL userinfo, AWS key ids and `Token <12+ chars>` have their own rules.

## Testing

```bash
cd Packages/FlowFormat && swift test
python3 scripts/flow-fixtures.py check Fixtures/sample-flow.flow.json   # from the repo root
swift run --package-path Packages/FlowFormat sereno-validate Fixtures/sample-flow.flow.json   # exit 0 / 1 / 2
```

- `DocumentReportTests` covers the validator command's library (`DocumentReport`); tests never run the executable.
- `SkillExamplesTests` validates every `.claude/skills/sereno-flows/references/examples/*.flow.json` and
  `*.dashboard.json` clean, and asserts `automation-health.dashboard.json` / `humidity.dashboard.json` equal the
  encoded export of `Dashboard.automationHealth()` / the device-log humidity panels with fixed ids and date. After
  changing a sample in FlowEngine, regenerate the file from that test's `automationHealthExport()`.

- Wall-clock performance budgets use `PerfBudget.scaled(<local budget>)` (`Support/PerfBudget.swift`): unchanged
  locally, times 3 when `CI=true`; the rule is in `Packages/FlowEngine/CLAUDE.md` "Testing".
- Fixtures: `Tests/FlowFormatTests/Fixtures/` is a bundled copy; `Support/Fixtures.swift` loads it and
  `FlowDocumentDecodingTests.bundledFixturesMatchRepoFixtures` fails if it drifts from the root `Fixtures/`.
- `RunnerFixtureConfigTests` runs every `Fixtures/runner/*.flow.json` through typed config validation.
- No coverage gate applies here. Everything runs on plain macOS.

## Gotchas

- Schema and Swift decoder are maintained by hand in parallel; a test only checks the schema loads, not that it
  agrees with the decoder. Review both in the same change.
- Unknown action `type` strings surface as `malformedJSON`, not a dedicated error, because `ActionType` is a closed
  `Decodable` enum.
- `FlowDocument.encode(to:)` writes `device_refs` by hand because synthesis does not produce the object form the
  schema requires. Do not "simplify" it.
- `FlowValidator` converts the document without a device mapping; `$device.` strings cannot change template
  findings, since only config strings containing `{{` are checked.
- Key order differs from the PRD §10 example (sorted keys); the schema does not constrain order.
- `FlowExporter` throws `unmappedDevice` for a raw id it cannot map instead of leaking it.

## Read next

- [ADR 0009](../../docs/adr/0009-flow-export-format-in-mvp-community-sharing-phase-2.md),
  [0029](../../docs/adr/0029-import-backup-and-diagnostics-documents.md),
  [0019](../../docs/adr/0019-keychain-only-secrets.md)
- `docs/PRD.md` §10 (format and example), `Fixtures/README.md`, `docs/guides/templates.md` for template validation rules.
