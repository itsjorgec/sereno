# FlowStore

SQLite persistence for Sereno: the single app database, numbered migrations, repositories for Flows, run history,
settings and credential metadata, the Store action's user tables, and the Store executor. It is the only place
that knows SQL. It must never import a UI framework or HomeKit, never store a secret, and never let user input
reach SQL except through `SQLIdentifier` or bound parameters. Repo-wide rules are in the root `CLAUDE.md`.

## Layering

- Imports: FlowEngine and GRDB 7 (ADR 0014); Foundation and `SQLite3` for the read-only query guard.
- Imported by: FlowServices and FlowUI. `scripts/check-imports.sh` forbids `import GRDB` in FlowServices, so
  higher layers go through the types here; keep that surface complete rather than leaking GRDB.
- `FlowStore` implements the `RunStore` protocol that FlowEngine defines (`RunRepository`), and the Store executor
  implements FlowEngine's `ActionExecutor` (ADR 0023 §5).
- Why GRDB and SQLite only: [ADR 0002](../../docs/adr/0002-embedded-sqlite-only-datastore.md),
  [ADR 0014](../../docs/adr/0014-sqlite-library.md).

## Map

| Path (`Sources/FlowStore/`) | Responsibility | Key types |
|---|---|---|
| `AppDatabase.swift`, `FlowStore.swift` | Open (WAL pool) or in-memory, migrate to head | `AppDatabase`, `FlowStore` |
| `Migrations/` | Append-only schema steps `V0NN...` and the registry | `SchemaMigrator`, `V015DashboardAssistantSaves` (latest: `dashboards.mcp_saved_at`, which dashboards an assistant saved over MCP and nobody saved since, ADR 0044 §4), `V014CommandApprovals` (`command_approvals`, one row per Run Command slug, ADR 0042 §8), `V013Homes` (`homes`, the `flows` rebuild with `home_id` and `idx_flows_home_slug`, `devices_cache.home_id`, `dashboards.home_id`, the three built-in views recreated with `home_id` / `home`; ADR 0041), `V012Approvals` (`approval_channels` with the seeded `mac` row, `pending_approvals`, ADR 0040 §3, §4), `V011CustomCapabilityAliases` (the `capability_aliases` table, ADR 0037 §5), `V010FlowRunsViews` (the run views `builtin_flow_runs` / `builtin_flows`, ADR 0031 §3 note 2026-11-15), `V009CapabilityAliases` (data only: rewrites moved `custom(<UUID>)` references, ADR 0034 §7; v008 added an index on the device event log for "Changed … ago", v006 `dashboards`, v007 `capability_names`) |
| `Records/` | GRDB records for the fixed engine tables | `FlowRecord`, `RunRecord`, `CredentialRecord`, `DeviceLogEntry` |
| `DeviceLogRepository*.swift` | Device event log, `devices_cache`, its retention (ADR 0030); `+LastChange` is the newest `state` row per capability for one or several devices in one read; `lastKnownName(of:)` is the name `devices_cache` last saw | `DeviceLogRepository`, `DeviceLogQuery` |
| `FlowRepository.swift` | Save, load, version Flows (50 versions kept, plus any version a `waiting` run references, ADR 0040 §3); `flow(id:version:)` is what a resumed run loads (the row's current home replaces the snapshot's); per home (ADR 0041 §3): `flow(slug:in:)`, `flows(in:)`, `assignHomes` (unassigned only, no version bump; a slug already taken in the target home leaves that Flow unassigned); `flow(slug:)` is any home, unassigned first; `save` keeps a stored home | `FlowRepository` |
| `RunRepository*.swift` | Run history, paging cursor, retention; `waiting` runs (ADR 0040 §3): `recordRunWaiting` / `recordRunResumed`, `loadRunTree` (one read), `waitingRuns` / `waitingRunCount` | `RunRepository`, `RunCursor`, `PruneResult` |
| `ApprovalRepository.swift`, `Records/ApprovalRecords.swift` | `pending_approvals` (ADR 0040 §3): insert with the per-Flow / per-Mac bounds checked in the same transaction (`tooManyPending`); lookup by token hash (32-byte SHA-256, never the token; constant-time compare is FlowServices'); every resolution is one `UPDATE … WHERE state = 'pending'` (`answer` also requires `expires_at > at`), returning `ApprovalResolution` (`resolved` / `alreadyResolved` / `expired` / `unknown`); `expire` / `expireDue` stamp `decided_at = expires_at`; cancel by id, run, Flow; `refused_responders` counter; `counts(since:)` numbers only. Runtime state: never in an export, backup, diagnostics or query | `ApprovalRepository`, `PendingApproval`, `ApprovalResolution`, `ApprovalCounts` |
| `ApprovalChannelRepository.swift` | `approval_channels` (ADR 0040 §4): CRUD by id, slugs `^[a-z0-9][a-z0-9_-]*$` unique, `config` a JSON object of ids and credential **names**; the built-in `mac` row (fixed id `ApprovalChannelRecord.macChannelID`) cannot be deleted, re-slugged or re-kinded, and there is no second `mac`; `replaceAll` is the backup restore path (keeps the `mac` row, never touches `pending_approvals`) | `ApprovalChannelRepository`, `ApprovalChannelRecord` |
| `CommandApprovalRepository.swift` | `command_approvals` (ADR 0042 §7, §8): `extension AppDatabase: CommandApprovalStore` (FlowEngine's protocol): `commandApprovals()` (by slug), `commandApproval(slug:)`, `saveCommandApproval(_:)` (upsert by slug: one approval per command), `revokeCommandApproval(slug:)`, plus `commandApprovalCount()`. `approved_at` is stored as `CommandApprovalRecord.timestampText` (whole seconds, UTC), the exact text the MAC covers; a row whose `approved_at` does not parse is skipped, never thrown. `content` ≤ 256 KiB (`CommandApprovalStoreError.contentTooLarge`, and a CHECK). The store never sees the HMAC key and never verifies: FlowServices does. Per Mac: never in an export, backup, diagnostics (a count at most) or query | `CommandApprovalStoreError` |
| `CredentialRepository.swift` | Credential names and metadata only | `CredentialRepository` |
| `HomeRepository.swift` | The `homes` cache (ADR 0041 §1): `upsert` (clears `removed_at`, one primary, never the location), `markRemoved` / `markRemoved(allExcept:)` (open question 5), `homes`, `home`, `primaryHome` (marked, else first by name), a home's own location and `effectiveLocation(of:)` (else Settings › General; open question 1) | `HomeRepository`, `HomeRecord`, `HomeUpsert` |
| `SettingsKeys.swift` | Settings keys, defaults, typed accessors | `SettingsKey`, `SettingsDefault` |
| `CapabilityAliasRepository.swift` | Custom capability aliases, one row per characteristic UUID (upper-cased), plain-string `kind` / `treat_as` because FlowStore cannot import DeviceKit; `list_values` is JSON text kept in display order; Writable defaults to 0; names unique ignoring case (`nameTaken`); `replaceAll` is the restore path and stores `writable` as given, so the caller turns it off (ADR 0037 §3, §6) | `CapabilityAliasRepository`, `CapabilityAliasRecord` |
| `DashboardRepository.swift` | Dashboards, one row per dashboard, panels as JSON (ADR 0031 §1); `home_id` (`nil` = All homes) and `list(home:)` (that home's plus All homes, ADR 0041 §7); `saveFromAssistant(_:replacing:at:)` is MCP's save (ADR 0044 §4): one transaction that checks and writes, a create needs a free id and slug, a replace only an assistant draft (`DashboardRecord.isAssistantDraft`: `mcp_saved_at` set and equal to `updated_at`); `save` (every other path) clears `mcp_saved_at` | `DashboardRepository`, `DashboardRecord`, `AssistantDashboardSaveError` |
| `UserTables*.swift`, `SQLIdentifier` | `user_*` tables, Data tab and panel queries; `UserTables+Query` (query mode, capped at `defaultQueryLimit` = 1,000 rows; panel SQL binds only `:from`, `:to`, `:bucket_seconds` and `:home` by name, `PanelQueryParameters`, D-119, ADR 0041 §7; `:home` is the id or a bound NULL for All homes); `UserTables+Upsert`; `UserTables+Retention` (per-table retention), `UserTables+QueryDeadline` (panel query deadline, `tablesRead`, the run views' view-only check `checkViewOnlyColumns` / `checkViewOnlyTables` / `ViewOnlyCheck`); `UserTables+RowFilter` (`RowFilter`, its `Operator`s and `values`); `UserTables+ValueList` (`RowListSQL`: filter conditions, `dateCondition`, local-day keys; `distinctValues`) | `UserTables`, `ColumnType`, `QueryResult` |
| `CSVColumnInference.swift`, `CSVFormat.decode` | Add table from CSV (D-74): RFC 4180 decode to `CSVTable` (ragged rows, 50 MB and 200 000-row caps), column names and types inferred, cells converted; `UserTables.insert(rows:into:)` and `createTable(_:columns:rows:)` write in one transaction | `CSVTable`, `InferredColumn`, `CSVColumnInference`, `BulkInsertError` |
| `Executors/StoreExecutor.swift` | The Store action; with `each` (ADR 0033 §4) one row per element in one transaction, codes `each_not_array` / `each_too_long` | `StoreExecutor` |
| `PayloadTruncation`, `StoreTimestamp` | 256 KB payload cap; UTC timestamps | `PayloadTruncation`, `StoreTimestamp` |

## Invariants

- Swift 6 mode. `AppDatabase` and repositories are `Sendable` structs over a GRDB `DatabaseWriter`; no
  `@unchecked Sendable`. Each `RunStore` call is one short write transaction.
- Secrets never enter SQLite (ADR 0019). `credentials` holds the name, kind, note and timestamps; the value lives
  only in the Keychain, handled in FlowServices (`KeychainSecretStore`). `StoreExecutor` refuses any row that
  contains a `$credential:` placeholder (`credential_in_row`).
- Migrations are append-only and frozen once shipped; `eraseDatabaseOnSchemaChange` stays `false`. Identifiers look
  like `v004_user_table_metadata`. The latest is `v015_dashboard_assistant_saves`; the setting
  `device_log.excluded_capabilities` is one list for every device (`setCapabilityExcluded` in FlowServices writes it).
- `v009_capability_aliases` changes no schema (`schema-v9.sql` equals `schema-v8.sql`); it runs
  `LegacyCapabilityRewrite.apply(db:)` in the migration's transaction. It rewrites `custom(<UUID>)` capabilities of
  characteristics ADR 0034 mapped to a standard slug in `actions.config` (Device Event and Device Action), the same
  actions in `flow_versions.snapshot`, `device_state_log.capability` (by `devices_cache.type`) and the
  `device_log.excluded_capabilities` setting (unrestricted entries only). A type-restricted entry (Active, the
  covering positions, the security system) is rewritten only where `devices_cache.type` says so; `"any"` never.
  The pass is idempotent. It reads `config` and `snapshot` as text and decodes with `try?`: a row that does not
  decode (or is nested too deep) is left as it is and counted in `LegacyCapabilityRewrite.Result.skipped`, which is
  not part of `total`. The result carries counts, not Flow ids. The migration test's `v8Database` pins the
  type-restricted aliases (window_covering, valves, an unknown TV).
  Heater-Cooler, Air Purifier, Valve and Security System devices are cached as `unknown`
  until the first enumeration on this build, so `DeviceEventRecorder` calls `AppDatabase.rewriteLegacyCapabilities(
  deviceID:type:)` for one device when its type changes from `unknown` (one transaction each). Logs carry counts
  only, never ids, slugs or values. The alias table is a plain-string copy of DeviceKit's `Capability.legacyCustom`
  (FlowStore cannot import DeviceKit); change neither without the other. SQL in dashboards and saved queries is not
  rewritten, and a downgrade is not supported.
- Timestamps are ISO-8601 UTC with milliseconds and a `Z` suffix, via `StoreTimestamp`, so they sort as text.
- User tables are named `user_<slug>`; metadata tables are `meta_user_tables` and `meta_user_table_columns`, which
  sit outside the `user_` prefix so the SQL query guard refuses them. Identifiers are validated by `SQLIdentifier`.
- Query mode (`UserTables.query`) runs one read-only `SELECT`/`WITH`, checked with `sqlite3_stmt_readonly` and the
  SQLite authorizer, on a read-only connection. Do not relax it. Built-in views (`UserTables.builtinViews`):
  `builtin_device_events` (its tables `device_state_log` and `devices_cache` may also be named directly, as
  before), `builtin_flow_runs` and `builtin_flows` (v010); since v013 all three end in `home_id`, `home`. The
  view-only tables (`runs`, `action_executions`, `flows`, `actions`, and `homes` behind all three views;
  `UserTables.viewOnlyTables`) are admitted only through the views (`homes` is also left out of
  `QueryResult.tablesRead`, `UserTables.unreportedTables`, so panel refresh rules are unchanged): `checkViewOnlyColumns` (in
  `checkTables`, so every path) refuses a column outside `viewFootprint`, and `checkViewOnlyTables` (query mode)
  compiles the statement again, never run, on a private in-memory connection holding the schema with those four
  tables renamed (`ViewOnlyCheck.renamed`) and the three views rebuilt over the new names from
  `V013Homes.views(reading:)` (v010's text stays frozen in its migration), with stubs for the connection's own
  functions and collations. A statement that compiles there names none of them. A later migration that changes a
  view must move `views(reading:)` to its own file and keep it, `viewFootprint` and the migration in step
  (`FlowRunsViewTests` compares the stored text).
  `UserTables.queryPlan` (`UserTables+QueryPlan.swift`) is `@_spi(Testing)`: tests only (`@_spi(Testing) import
  FlowStore`), to pin which index a Data query seeks; it applies the same guards as query mode except the run views'
  second compile (it calls `checkTables` only; the column footprint still applies) and never executes the statement.
- User-table hardening (review 2026-11-15): `SQLIdentifier` refuses `__`, which joins the parts of generated index
  names (`idx_user_<table>__<column>`, `user_<table>__<field>__key`; older single-underscore indexes keep their names
  and are still recognised). A table grows at most `maxGeneratedColumns` (128) generated columns on its own, from
  the first row or later keys; the rest stay in `data` (use `json_extract`), with one count-only log line. Query mode
  refuses every `pragma_*` function (the names come from `pragma_pragma_list`). `CSVFormat.cell` prefixes formula-like
  text with `'`. Import is capped: `ImportPreview.maxFileBytes` (10 MB) and `bulkInsertRowLimit` rows, in the
  preview and again in `importRows`.
- Size caps: event payloads over 256 KB (`PayloadTruncation.limitBytes`) become a `{ "$truncated": true, "bytes": n }`
  marker. Retention defaults are 30 days and 500 MB (`SettingsDefault`); `RunRepository.prune(olderThan:maxBytes:)`
  never deletes `running` or `waiting` runs. `markInterruptedRuns` aborts `running` runs only; a `waiting` run and
  its tree survive a relaunch (ADR 0040 §3). Settings `approvals.public_url` (stored normalised to
  `https://host[:port]`) and `approvals.port` (8645) are this Mac's and never exported.
- Header-menu filters (D-106). `RowFilter.Operator` has `isAnyOf` / `isNoneOf` (`RowFilter.values: [String?]`, `nil` =
  an empty cell, NULL or ''), `today`, `last30Days` and `onDays` (whole days, both ends included, either end open).
  "is none of" keeps empty rows unless `nil` is in `values`; a list over `RowListSQL.maxValues` is
  `RowQueryError.tooManyValues`. `UserTables.distinctValues` answers a checklist (value, row count, under the other
  columns' filters and the search, capped); Device events reach it through `BuiltInTable` in FlowUI.
- A day is the user's local day. `RowListSQL.dateCondition` is the one builder for user tables, Device events and
  value lists: SQL compares `date(x, 'localtime')` plus a raw-text range of about 4 days either side so an index
  stays usable; memory (`TableFilterMatcher`, `RowListSQL.dayKey(of:timeZone:)`) uses an injected `TimeZone`, default
  `.current`. "before" / "after" / "between" with a bare date mean that local day; a full timestamp with a zone is an
  instant; one without a zone is refused. Changing the Mac's time zone while the app runs can leave Swift on the old
  zone until relaunch while SQLite follows the new one. A bare-date VALUE in a cell is read as midnight UTC (open).
- SQL functions: `RowListSQL.Functions` (`UserTables+ValueList.swift`) defines `sereno_number_key` and
  `sereno_lower`; `AppDatabase.makeConfiguration` registers them on every connection (writer and pool readers) in
  `prepareDatabase`, so any new connection path must go through it. Number list keys come from `numberKey`, and
  integers beyond 2^53 stay exact (`RowListSQL.integerKey`, `QueryArgument.integer`). A JSON value's list key is its
  stored text (`JSONValue.description`), so ticking one selects exactly its rows. The quick search and "Search
  values" fold case with Unicode rules (`sereno_lower` is Swift's `lowercased()`, matching the in-memory tables);
  list ORDER still uses ASCII `lower`. Text in a date column that is not a date is listed as written
  (`dayListKeySQL`), so a day key on a date column may be such text. `RowListSQL.dateBounds` orders "between" ends:
  a bare day is its whole local day, a timestamp one instant, the order typed is kept and the ends swap only when the
  first lies wholly after the second; `TableFilterMatcher` shares it. A cancelled read is interrupted by GRDB and
  surfaces as `CancellationError` (`ValueListCancelTests`).
- Value-list timing: on an invented 40 000-row table; no index or migration was added.
  Measured 2026-11-06, warm: unsearched lists 10 to 52 ms (the slow ones are columns where every value is distinct,
  about 37 to 52 ms; a 2 000-value number list about 5 ms), searched lists 16 to 50 ms, the day-label search about
  19 ms (about 150 ms before the list query grouped first). The list query (`RowListSQL.distinctSQL`) groups in a
  subquery ending in `LIMIT -1`, so SQLite does not push the search into the row scan, and searches the grouped keys
  in the outer query, so `sereno_lower`, `sereno_number_key` and the day label run once per distinct value; never
  write a search as a `HAVING` on the grouped column. `ValueListCallCountTests` pins the call counts.
  `VALUE_LIST_PROBE_PRINT=1 swift test --filter ValueListTiming` prints every measurement (`ValueListTimingTests`).
- Run views (2026-11-15): `AutomationHealthQueryTests` runs the five "Automation health" samples and plain view
  reads on 12 Flows and 50,000 runs × 5 executions over 90 days: 1.5 to 57 ms (the windowed ones seek
  `idx_runs_started_at` / `idx_runs_status_started_at`; the per-run subqueries seek
  `idx_action_executions_run_id_started_at`, `builtin_flows`' seek `idx_runs_flow_id_started_at`); no index was added.
  `DASH_PERF_PRINT=1` prints plans and times.
- Dashboard sample queries (dash-perf, 2026-11-14): `DashboardQueryPlanTests` plans and times the six humidity
  sample panels on 100,000 device-log and 50,000 `user_humidity` rows over 90 days. The user table seeks its
  generated `observed_at` index; the device log uses `idx_device_state_log_device_kind_capability_observed_at` as a
  skip scan; 1 to 38 ms at 90 days, so no index was added. `DASH_PERF_PRINT=1` prints plans and times.
- Errors: `FlowStoreError` for repositories, `UserTableError` and `RowQueryError` for user tables.

## How to extend

**Add a migration** (schema change):
1. Create `Migrations/V011<Name>.swift` (the numbers here show the pattern; take the next after v015) with an `enum` holding `statements: [String]` (and a backfill if needed).
   Prefer additive `ALTER TABLE ... ADD COLUMN` so existing rows survive.
2. Register it in `SchemaMigrator.migrator` (`Migrations/Migrator.swift`) as `v011_<snake_name>` and bump
   `SchemaMigrator.latestVersion`; `FlowStore.schemaVersion` follows it.
3. Add `Tests/FlowStoreTests/Fixtures/schema-v11.sql` (the output of `SchemaMigrator.canonicalSchemaDump`) and update
   the head assertions in `SchemaFixtureTests.swift` and `AppDatabaseTests.swift`. Never edit an older fixture.
4. Add an upgrade test in `MigrationTests.swift` that migrates up to the previous step, inserts rows, then to head.
5. Naming: engine tables are plain names; Store-action tables are `user_*`; internal metadata about them is `meta_*`.
   Do not create tables in the `user_` namespace from a migration.

**Add a setting** (`homes.selected` is the latest, ADR 0041 §2): add the key and default in `SettingsKeys.swift` and a typed accessor; document it in PRD §9.1.
**Add a repository query**: put SQL here, return value types from FlowEngine or this package, and test with
`AppDatabase.inMemory()`. **Change retention**: `RunRepository+Retention.swift`, with a test in `RunRepositoryTests`; the device log's is
`DeviceLogRepository.prune(olderThan:maxBytes:)`, tested in `DeviceLogRepositoryTests`.

## Testing

```bash
cd Packages/FlowStore && swift test --parallel   # first resolve needs network for GRDB
```

- Tests use `AppDatabase.inMemory()` or a temporary file database (`Tests/FlowStoreTests/TestSupport.swift`).
  No coverage gate applies.
- Wall-clock performance budgets use `PerfBudget.scaled(<local budget>)` (`Tests/FlowStoreTests/PerfBudget.swift`):
  unchanged locally, times 3 when `CI=true`; the rule is in `Packages/FlowEngine/CLAUDE.md` "Testing".
- `Fixtures/schema-v<N>.sql` are frozen schema dumps; `SchemaFixtureTests` re-derives them. Any drift is a
  reviewed diff.
- Nothing here needs the app or HomeKit; everything runs on plain macOS.

## Gotchas

- `RunRepository.runs(...)` pages with a `RunCursor(startedAt, id)`; ordering is `started_at DESC, id DESC`, so
  tests that need distinct order must advance the clock between runs (`docs/PLAN.md`, task 7.5).
- `UserTableSummary.createdAt` still means the oldest row; the table creation time is `UserTableInfo.createdAt`
  (PLAN open item, task 7.7).
- A TEXT generated column is `datetime` only via `meta_user_table_columns`; tables without a row fall back to
  guessing from sampled ISO-8601 values.
- 2026-11-04: generated columns grow as new scalar keys arrive; PRD §9.3 edit proposed to the owner. The Store
  executor calls `UserTables.addMissingScalarColumns` before each insert/upsert, in the same transaction, so a key
  null in (or absent from) the first row becomes an indexed column the first time a scalar arrives. The type is
  fixed by that first scalar; existing (declared) columns are never altered. Its `ColumnCache` is keyed by
  `PRAGMA schema_version`, so any DDL invalidates it. Data-tab `insert` and import do not grow tables.
- GRDB's schema introspection (`db.tableExists`, `db.indexes(on:)`) is cached per connection and cleared on DDL,
  never on rollback. Run every user-table write through `AppDatabase.writeUserTables` (`UserTables.swift`), which
  clears that cache when the transaction fails; a plain `database.write` that runs DDL and then throws poisons it.
- `AppDatabase(writer:)` does not migrate; use `open(at:)` or `inMemory()`.
- SQLite does not shrink the file after pruning without a `VACUUM`; the byte count is a payload proxy.
- No binary `app-v<N>.sqlite` fixture exists yet because no release has shipped (`Migrator.swift` comment).
- A removed device keeps its `devices_cache` row with `removed_at` set (history keeps its name); an upsert clears it.
  An upsert without a home keeps the stored `home_id` (a device never changes home, ADR 0041 §7).
- v013 rebuilt `flows` (create, copy, drop, rename), so the dump shows `CREATE TABLE "flows"` (SQLite quotes a
  renamed table). Saving a Flow with a `homeID` needs that home in `homes` first (`REFERENCES homes(id)`), and a
  slug free in that home (`idx_flows_home_slug`); both surface as GRDB errors. Home ids and names are user data:
  never logged (ADR 0041 §11).
  Device-log bytes are the summed byte lengths of a row's text columns, not `dbstat` (ADR 0030; 30 days, 512 MiB).

## Read next

- [ADR 0002](../../docs/adr/0002-embedded-sqlite-only-datastore.md),
  [0014](../../docs/adr/0014-sqlite-library.md),
  [0019](../../docs/adr/0019-keychain-only-secrets.md),
  [0023 §6](../../docs/adr/0023-runner-execution-model.md)
- `docs/PRD.md` §9 (schema, user tables, retention), `docs/DESIGN.md` §10 (Data tab).
