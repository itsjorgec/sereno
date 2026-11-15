# 0029. Import with a mapping sheet; backup and diagnostics documents

- Status: Accepted
- Date: 2026-10-01
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §5.2, §5.4, §5.5, §10; DESIGN §6 (Export… ⌘⇧E), §10 (Advanced: Export diagnostics… / Export everything…);
  ADR 0009, 0018, 0019

## Context

Export shipped in slice 6 (`FlowExporter`, `.fileExporter`, symbolic `$device.<ref>`s). PRD §10 defines import:
validate schema, unknown types, template syntax and cycles; resolve device and credential refs through a mapping
sheet; show a diff when the slug exists. `FlowImporter.flow(from:mapping:)` exists and already leaves imported
Flows disabled. PRD §5.2 asks for a diagnostics export (logs, Flow JSON, device snapshot, secrets redacted) and
DESIGN §10 for "Export everything…"; neither has a format yet. ADR 0018 requires the save and open panels.

## Decision

1. **Import pipeline** (FlowUI `Import/`, UIKit-free core): `FlowFormat.decode` → `FlowValidator.validate`
   (errors block; warnings are listed) → an `ImportPlan` value: one row per `device_refs` entry with candidate
   devices ranked by type and capability superset, one per `credential_refs` name (present / missing), and a
   `FlowDiff` (FlowFormat; actions added / removed / changed by slug, edges, header) when a Flow with the slug
   exists. The sheet (DESIGN §10 sheet metrics) offers **Replace** (same `FlowID`, version bump) or **Import as
   copy** (slug suffix). A device left unmapped keeps its `$device.<ref>` string, so `Flow.validate` flags it on
   the canvas; a missing credential is a warning. The result is saved through `AppRuntime.importFlow(_:replacing:)`,
   stays **disabled**, and opens. Entry points: File › Import… (⌘⇧I, D-39), drop onto the Flows list or canvas,
   "Import…" on the empty state.
2. **Backup document** (`FlowFormat.BackupDocument`): `{ format: "sereno.backup", format_version: 1,
   exported_at, app_version, flows: [FlowDocument], settings: {non-secret keys}, credentials: [{name, kind,
   note}], tables: [{name, columns, rows}] }`. Pure data; Keychain values and run history never appear.
   Restoring a backup is a later slice; Import… recognises one and says so.
3. **Diagnostics document** (`FlowServices.DiagnosticsReport`): `{ format: "sereno.diagnostics",
   format_version: 1, generated_at, app, system, runtime: RuntimeStatus, settings (location reduced to
   "set"/"unset"), flows: [FlowDocument] (unknown devices become `$device.unknown_<n>` instead of failing),
   devices: [{id, name, room, type, capabilities, reachable, last_seen}], runs: last 50 summaries without
   payloads, log: this process's `sereno.*` entries from `OSLogStore(.currentProcessIdentifier)`, capped }`.
   `FlowFormat.SecretRedactor` masks token-shaped strings (`Bearer …`, long hex/base64 runs, `X-Sereno-Secret`
   values) in every string of both documents before encoding.
4. **Files only through panels.** Both exports reuse `AppModel.pendingExport` + `.fileExporter` (JSON, UTF-8,
   sorted keys); import reads through `.fileImporter` / drop with security-scoped access (ADR 0018).

## Consequences

### Positive
- Import, backup and MCP (`create_or_update_flow`, ADR 0008) all consume the one `FlowDocument` contract.
- Diagnostics are a single JSON file a user can read before sending; redaction is a tested pure function.

### Negative / risks
- A backup with large `user_*` tables is built in memory; MVP accepts it and notes the size in the sheet.
- `.currentProcessIdentifier` logs cover only this launch; earlier crashes need Console.app.

## Alternatives considered

- **Directory bundle (`.serenodiagnostics`) with separate log and Flow files** — rejected: needs a declared
  package UTI and multi-file handling for no MVP gain.
- **Zip** — rejected: no shelling out (PRD §5.4) and no compression dependency.
- **Backup restore in MVP** — deferred: a multi-Flow mapping sheet is a second UI; the dogfood decides.

## Notes

2026-11-15 (D-127, PLAN 8.17): §2's backup is now `format_version: 2` and adds `dashboards: [DashboardDocument]`,
each in its own `sereno.dashboard` envelope stamped with the backup's `exported_at` and `app_version`, sorted by slug
and redacted. Readers accept 1 and 2; a version 1 file decodes with no dashboards, and a nested document of another
format or a newer version is refused as malformed. A dashboard row whose definition does not decode fails the
backup rather than being dropped. §1's sheet also takes a `sereno.dashboard` document (ADR 0031 note of the same
date); the File items are "Import…" and "Export…" for both kinds.

## Related

- 0008 (MCP consumes `FlowDocument`), 0009 (export format), 0018 (panels, no `Process`), 0019 (secrets never
  leave Keychain), 0022 §6 (validation), 0028 (host services, same slice)

## Note 2026-11-15 (review fixes)

Data › Import… (CSV and JSON preview) is capped at 10 MB (`ImportPreview.maxFileBytes`, read from the file's size
before loading) and `UserTables.bulkInsertRowLimit` rows; `importRows` enforces the row limit too. CSV export
prefixes text cells that start with `= + - @`, tab or return with `'`; the importer reads cells verbatim, so a round
trip keeps the quote.
