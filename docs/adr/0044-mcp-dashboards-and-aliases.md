# 0044. MCP: dashboards and capability aliases

- Status: Accepted (Jorge, 2026-12-06)
- Date: 2026-12-06
- Deciders: Jorge Castro (owner), Claude Opus 5.5
- PRD: §5.4, §9 (dashboards, settings), §10 (documents), §16; ADR 0019, 0029, 0031, 0036, 0037, 0039 (amends §4),
  0041 §7 and §8, 0043 §8

## Context

ADR 0039 §4 listed dashboards among the things the MCP server does not do ("a second document kind; the paste path
of ADR 0031 serves it until asked for"), and said nothing about capability aliases beyond the names `list_devices`
returns. The owner asked for both on 2026-12-06: an assistant that can already read the Data tab's tables through
`query_table` and write Flows through `create_or_update_flow` should also be able to draft the dashboards that chart
those tables, and name the vendor characteristics (Eve's consumption, Aqara's status light) that `list_devices`
shows as `custom(<UUID>)`.

Both are documents the app already reads and writes: `sereno.dashboard` (ADR 0031 §2, FlowFormat
`DashboardDocument` and `DashboardValidator`, format version 2 with `home_scope` since ADR 0041 §9) and
`sereno.capability_aliases` (ADR 0037 §6, `CapabilityAliasesDocument` and `CapabilityAliasesValidator`). Both have a
runtime seam (`AppRuntime+Dashboards`, `AppRuntime+CapabilityAliases`) that FlowUI already calls, so the tools are
thin. What is new is the ownership question: a Flow saved over MCP lands disabled and an enabled Flow cannot be
replaced (ADR 0039 §4 tool 5), which keeps the owner's running automations out of an assistant's reach. A dashboard
has no enabled switch and an alias has none either, so each needs its own rule.

Facts checked in the code on 2026-12-06:

- Dashboards are home-scoped (ADR 0041 §7): `dashboards.home_id` is one home or `NULL` (All homes), and the list
  shows the selected home's plus the All-homes ones (`DashboardRepository.list(home:)`). Slugs are unique across
  every home (`dashboards.slug UNIQUE`), unlike Flow slugs.
- A Flow saved over MCP carries **no marker**: `importFlow(_:replacing:)` stores it like a pasted Flow, and nothing in
  `flows`, `FlowRecord` or the UI says an assistant wrote it.
- Aliases are global (not per home), keyed by the characteristic type UUID, one row each (`capability_aliases`).
  Writable is never read from a document (ADR 0037 §3, pin 15).
- The 1 MB request body cap (ADR 0039 §1) is the only size limit on `create_or_update_flow`.

## Decision

The MCP server gains six tools, four for dashboards and two for capability aliases, after the thirteen of ADR 0039
§4, ADR 0042 §10 and ADR 0043 §8. They keep every rule of ADR 0039: loopback, the bearer token, the request checks,
the one console line per call (`mcp: <tool> ok|error <ms>`, never an argument, a result or a row), no device write,
no credential value, no enable, run or delete. **Nothing is deleted over MCP**: there is no `delete_dashboard` and no
`delete_capability_alias`.

### 1. Dashboards: `list_dashboards`

Input: `home` (optional, ADR 0041 §8: an id or a name matching one home; default the app's selected home).
Result: `dashboards: [{ slug, name, description (or null), panel_count, home ({ id, name } or null for All homes),
home_scope ("home" | "all"), updated_at, replaceable (bool) }]`, sorted as the Dashboards list sorts them (name, then
slug), and `home`. The list is the home's and the All-homes dashboards, as the app shows them. `replaceable` is §4's
rule, so the assistant knows before it tries. Seam: `AppRuntime.dashboards(home:)`.

### 2. Dashboards: `get_dashboard`

Input: `slug` (string, required), `home` (optional). Result: `document` (a `sereno.dashboard` document made exactly
as File › Export… makes it: `DashboardDocument.make`, then `SecretRedactor().redact(_:)`; `home_scope` says whether
it is bound to one home, never which), `home` ({ id, name } or null), `replaceable`. A slug that names no dashboard,
or a dashboard of another home when `home` was passed, is `isError`. Seam: `AppRuntime.loadDashboard(slug:)`.

### 3. Dashboards: `validate_dashboard`

Input: `document` (object), `home` (optional). Saves nothing. Result: `ok` (no error), `issues: [{ severity, path,
message }]`, `notice` (`DashboardValidator.sqlGuardNotice`), `home`. The checks, in order:

1. `DashboardValidator.validate(data:)`, the paste path's own checks: envelope, strict keys (unknown keys are
   warnings), slug grammar, visualizations, frames and overlaps, `refresh_seconds`, `time_range`, `home_scope`, a
   panel whose SQL does not start with `SELECT` or `WITH`, a table outside the allowlist, a parameter other than
   `:from`, `:to`, `:bucket_seconds`, `:home`. `path` is `dashboard.panels[<index>]` for a panel finding, else
   `document`.
2. More than **100 panels** is an error (`too_many_panels`). The request cap of 1 MB already bounds the document; this
   bounds the dry runs below.
3. When nothing failed, a **dry run of every panel's SQL through the real panel path**
   (`UserTables.query(sql:parameters:limit:deadline:)`: one statement, `sqlite3_stmt_readonly`, the authorizer's
   table allowlist, `query_only` on a read-only connection), with `limit` 1, a 2 s deadline, the last 24 hours as
   `:from` / `:to`, a one-hour `:bucket_seconds` and the home the document would be saved into as `:home`. A refused
   or failing statement (a write, a second statement, an engine table, a SQLite error) is an `error` with the
   guard's own message; a timeout is a `warning` (the panel would show "took longer than 2 s"). The rows are thrown
   away; nothing is returned from them. This is the same read-only path a panel runs on every refresh, so it adds no
   capability, and it catches what the text check cannot (a column that does not exist, a `WITH … INSERT`).

A bad document is never `isError`: the findings are the result, as for `validate_flow`.

### 4. Dashboards: `create_or_update_dashboard`, and who may replace what

Input: `document` (object), `replace_slug` (string, optional), `home` (optional). Result: `slug`, `name`, `home`
({ id, name } or null), `home_scope`, `panel_count`, `replaced` (bool), `warnings` (strings).

- The document goes through §3 first; any error is `isError` listing the issues, and nothing is saved.
- **Create.** Without `replace_slug`, the document's slug must be free across every home; a taken slug is `isError`
  that says which case it is (below). The dashboard gets a **fresh id** (the document's `dashboard.id` is never used
  as a key, so a document copied from another dashboard can never overwrite it), keeps its panel ids, and is saved
  into the resolved home when `home_scope` is `"home"` (All homes when Sereno knows no home) or into All homes for
  `"all"` (`DashboardDocument.dashboard(selectedHome:)`, the paste path's rule).
- **Replace.** `replace_slug` names the stored dashboard to replace. It is allowed **only when an assistant created
  that dashboard through MCP and nobody has saved it in the app since**. Otherwise the call is `isError`: "The
  dashboard "<slug>" was not created by an assistant, or was changed in the app since; ask the user to delete or
  rename it in Sereno, or save under another slug." A user's dashboard is never overwritten, silently or otherwise. A
  replace keeps the stored id and created date; the document may carry a new slug if that slug is free.
- **The marker.** Migration `v015_dashboard_assistant_saves` adds one nullable column, `dashboards.mcp_saved_at`
  (`StoreTimestamp` text). A save through this tool writes `updated_at` and `mcp_saved_at` with the same text in one
  transaction. Every other save (the editor, the time range picker, paste, restore, the Home dashboard) goes through
  `DashboardRepository.save`, which clears the column and moves `updated_at`, so "created by an assistant and
  unchanged since" is `mcp_saved_at IS NOT NULL AND mcp_saved_at = updated_at` (the second half is a second
  guard). The check and the write are one transaction (`DashboardRepository.saveFromAssistant`), so an edit in
  the app between the two cannot be lost. The column is not in any document, export, backup or diagnostics, and a restored dashboard is the user's (`NULL`). It is an engine
  table column the query guard already refuses (`dashboards` is not a `user_*` table).
- The runtime publishes no new event: an open Dashboards list shows the dashboard the next time it loads (opening
  the section, switching homes). A `RuntimeEvent` for it would need FlowUI to listen; left for the marker task
  (question 1).

### 5. Capability aliases: `list_capability_aliases`

Input: none. Result: `aliases: [{ characteristic, slug ("custom(<UUID>)"), name, unit, kind, treat_as, hidden,
writable (the stored value), device_count, used_by_enabled_flows: [{ id, slug, name }] }]`, the entries in the
`sereno.capability_aliases` shape (`AppRuntime.capabilityAliasesDocument()`, which runs `SecretRedactor`) by
characteristic, plus `unnamed: [{ characteristic, slug, homekit_name (or null), device_count }]`: the custom
characteristics the devices report that no alias names, so the assistant can propose names without guessing a UUID.
Aliases are global, so the tool takes no `home`; device counts span every home and no device or home name is
returned (`list_devices` is the tool for those).

### 6. Capability aliases: `create_or_update_capability_alias`

Input: `alias` (object: one entry of a `sereno.capability_aliases` document, `{ characteristic, name, unit?, kind,
treat_as, writable, hidden }`). The per-alias form fits ADR 0037's model (one row per characteristic, the pane's
sheet saves one at a time) and makes the in-use rule below one alias at a time. Result: `characteristic`, `slug`,
`created` (bool), `changed` (bool), `writable: false`, `warnings`.

- The entry is wrapped in a one-alias document and checked by `CapabilityAliasesValidator` (strict keys, UUID
  shape, name and unit rules, kind and Treat-as agreement); then the runtime's own table check (a name another alias
  uses, ignoring case). Any error is `isError` and nothing is stored.
- **Writable is never turned on.** The input's `writable` is read and dropped as the document reader does (ADR 0037
  §3); a new alias is stored with Writable off.
- **New aliases are allowed**, Treat as included.
- **Changing an alias that an enabled Flow uses is refused**: "The alias for <slug> is used by the enabled Flows
  …; ask the user to change it in Settings › Custom capabilities, or to disable those Flows first." An enabled Flow
  uses an alias when any string in any action's config contains `custom(<UUID>)` (any case: a Device Event, a Device
  Action, a Condition's template, a Store row), or, for a treated alias, when a Device Event or Device Action names the
  treated slug on a device (by id, in `device_ids[]`, or `"any"`) that has that capability only through this alias
  (ADR 0037 §2's rule, the one `CustomCapabilityFlowUsage` applies in the pane). Flows of every home count: aliases
  are global.
- **Changing a Writable alias is refused** whatever uses it: a new range, step or list on a writable alias would
  widen what a Flow may write to the real accessory, and only the sheet's switch, in the app, may do that (ADR 0037
  §3). The error says so.
- Saving an entry equal to the stored one changes nothing (`changed: false`).
- Seam: `AppRuntime.saveCapabilityAlias(_:)`, which stores, installs the table in the hub and posts
  `RuntimeEvent.capabilityAliasesChanged`, as the pane's save does.

### 7. Not added

- **Deletes** of dashboards or aliases: refused by the owner's rule. The assistant tells the user to delete in the
  app.
- **`get_settings`**: left out. The settings it would return are not a short, safe list: Settings › General holds the
  home location (latitude and longitude), Approvals holds the user's public tunnel URL, the webhook its bind and
  path rules, and `homes.selected` a home id; every key would need a reviewed allowlist and a redaction rule, and
  nothing an assistant authors today depends on a setting it cannot already see (`runtime_status` has the webhook
  state and the homes). Not trivial, so not in this ADR.
- **A marker in the UI** for what an assistant saved: see question 1.

### 8. The skill and the docs

`SKILL.md` §11 gains two rules: for a dashboard, `query_table` the SQL first, then `validate_dashboard`, then
`create_or_update_dashboard` (never `replace_slug` on a dashboard `list_dashboards` marks not `replaceable`; tell
the user to delete or rename it instead); for an alias, `list_capability_aliases` first, never invent a UUID, and
`create_or_update_capability_alias` saves Writable off. `references/dashboards.md` and
`references/capability-aliases.md` point to the tools. `docs/guides/security.md` says what an assistant may now
save. ADR 0039 gets a dated amendment note; the server's `initialize` instructions name the new kinds.

### 9. Security

| Who | What they could do | What stops it |
|---|---|---|
| A misled client | Overwrite the owner's dashboard | Replace only an assistant's own unedited dashboard (§4), checked in the same transaction as the write; a fresh id on create, so `dashboard.id` in a document is never a key. |
| A misled client | Write through a panel's SQL | The panel path's guard, unchanged: one read-only statement, allowlisted tables, `query_only`. The dry run uses that path, with a row limit of 1 and a 2 s deadline. |
| A misled client | Change what a running automation reads or writes | Aliases used by an enabled Flow are refused; Writable aliases are refused; Writable never turned on. |
| A misled client | Remove anything | No delete tool. |
| A large document | Tie up the runtime | 1 MB body cap, 100 panels, 2 s per panel dry run. |
| Data leaving | A tool result | Dashboards are redacted like exports; `home_scope` never names a home; alias listings carry no device or home names. |

## Consequences

### Positive

- An assistant can chart what it queries and name what it lists, and the user's part is to open the result.
- The ownership rule is a fact the store keeps, not a guess from names or timestamps the assistant reports.
- No new document kind, no new validator: the paste path's checks are the tools' checks.

### Negative / risks

- A schema migration (v015) for one column.
- Opening a dashboard and changing its time range in the app saves it, which makes it the user's; the assistant then
  has to save under a new slug. Deliberately conservative.
- A new alias with Treat as can make a device answer to a standard slug, so an enabled Flow whose Device Event
  watches `"any"` device for that capability starts to see it. Pasting an alias file does the same today; the result
  of `list_capability_aliases` shows the usage, and the user reads the alias in the pane.
- The tool count (nineteen) is now well past ADR 0039's "ten"; the instructions string grows by one sentence.

## Alternatives considered

- **Ownership in a setting** (`mcp.dashboards`: id → saved time): no migration, but the check and the write would be
  two transactions, and a deleted dashboard would leave a stale entry. Rejected for the column.
- **Comparing definitions** instead of timestamps: a user's edit that happens to restore the assistant's text would
  hand the dashboard back. Rejected: "not edited since" is about saves, not content.
- **The document form for aliases** (`create_or_update_capability_aliases` with a whole `sereno.capability_aliases`
  document): one call for a whole plug, but a partial refusal (one alias in use) makes the result hard to read and the
  import's all-or-nothing transaction would refuse the rest. One alias per call.
- **Allowing Writable over MCP**: rejected by ADR 0037 §3 and ADR 0039's "no device write".

## Questions for the owner (recommended answers applied)

1. **Show what an assistant saved?** Flows saved over MCP carry no marker today, so there is nothing to mirror.
   Recommended: a small "Saved by assistant" pill on the Flows and Dashboards lists until the first save in the app,
   in a later UI task with its own D-row (Flows would need the same column). Applied: no UI built; the dashboard
   column exists and `list_dashboards` reports `replaceable`.
2. **Replace a dashboard after a time-range change?** Recommended: no (any save in the app makes it the user's).
   Applied.
3. **Writable aliases over MCP?** Recommended: refuse any change to a Writable alias, not only to its Writable switch.
   Applied.
4. **Panel cap.** Recommended: 100 panels per dashboard over MCP (the paste path has no cap; no real dashboard comes
   near it). Applied.
5. **`get_settings`.** Recommended: leave it out until an authoring task needs a setting (§7). Applied.

## Related

ADR 0019 (secrets), 0029 (documents, redaction), 0031 (dashboards; the paste path), 0036 (the skill), 0037
(aliases; §3 Writable, §2 Treat-as usage), 0039 (the server; §4 amended), 0041 §7 and §8 (home-scoped dashboards,
the `home` argument), 0043 §8 (the previous additions, the pattern followed here).
