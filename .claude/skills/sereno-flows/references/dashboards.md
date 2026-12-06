# Dashboard document reference (`sereno.dashboard`)

Every field of a dashboard document, mirroring FlowEngine `Dashboard/Dashboard.swift`, `Panel.swift`,
`GridLayout.swift`, `Dashboard+Validation.swift`, FlowFormat `DashboardDocument.swift` (`DashboardTimeRange`),
`DashboardValidator.swift` and `DashboardSQL.swift`, and FlowStore's query guard (`UserTables+Query.swift`). When
this file and the code disagree, the code wins; `sereno-validate` runs the app's own checks.

## Envelope

| Key | Type | Required | Notes |
|---|---|---|---|
| `format` | string | yes | Exactly `"sereno.dashboard"`. |
| `format_version` | integer | yes | `2` (version 1 files still import). |
| `exported_at` | string | yes | ISO-8601 instant with a zone, e.g. `"2026-11-15T00:00:00Z"`. |
| `app_version` | string | yes | Free text; write `"0.5.0"`. |
| `home_scope` | string | no | `"home"` or `"all"`, never a home name or id. On import the sheet's Home row starts at the selected home for `"home"`, at All homes for `"all"` or absent; the user may change it. The app writes it on every export. |
| `dashboard` | object | yes | Below. |

Unknown keys at the top, in `dashboard` or in a panel are **warnings** ("will be ignored"), not errors; still do
not add any.

## `dashboard`

| Key | Type | Required | Notes |
|---|---|---|---|
| `id` | UUID string | yes | Any UUID; the app gives an imported dashboard its own. |
| `slug` | string | yes | `[a-z][a-z0-9_]*`. A slug that exists in the app offers Replace / Import as copy (`_2`). |
| `name` | string | yes | Not blank. Shown in the list and the breadcrumb. |
| `description` | string | no | One line, shown in the list. |
| `grid` | object | no | `{ "columns": 12 }`, the default; keep 12. |
| `time_range` | object | no | `{ "preset": "15m" \| "30m" \| "1h" \| "24h" \| "7d" \| "30d" \| "60d" \| "90d" }` or `{ "from": "<ISO-8601>", "to": "<ISO-8601>" }` with `from` before `to`. Absent means Last 24 h. Extra keys or an unknown preset are an error. |
| `panels` | array | no | Panels in any order; the grid places them by frame. Empty is a valid, empty dashboard. |

## Panel

| Key | Type | Required | Notes |
|---|---|---|---|
| `id` | UUID string | yes | Unique within the dashboard. |
| `title` | string | no | The card header; blank shows "Untitled panel". |
| `x`, `y` | integer | yes | Column (0–11) and row (0, 1, …) of the top-left cell. |
| `w`, `h` | integer | yes | Width in columns, height in rows. At least 2 × 2; `x + w ≤ 12`. New panels are 6 × 4. |
| `visualization` | string | yes | `stat`, `table`, `bar` or `line`. `gauge` is reserved (an error). |
| `sql` | string | yes | One read-only statement starting with `SELECT` or `WITH` (comments may come first). |
| `options` | object | no | By visualization, below; absent means the defaults. Write `{}` for a table. |
| `refresh_seconds` | integer or `null` | no | Seconds between refreshes, at least 5; `null` is manual. Absent means 60. |

Panels may not overlap (two frames sharing a cell is an error). Lay them out in rows: a 4-wide stat beside an 8-wide
chart, a 12-wide table below.

### `options` by visualization

| Visualization | Shows | Options |
|---|---|---|
| `stat` | The first column of the first row, as one big number | `unit` (string after the value, e.g. `"%"`), `decimals` (integer) |
| `table` | Every column; the first 200 rows are drawn | none: `{}` |
| `bar` | One bar per row, or side-by-side bars per category | `x` (category column), `y` (value column), `series_by` (text column that splits each category into bars) |
| `line` | One line per value column, or per value of a column | `x` (usually a time column), `series` (array of value columns, legend order), `series_by` (text column: one line per value) |

Every option is optional; without one the panel picks columns from the result's types (the first text or date column
for `x`, the numeric columns for the values). Name columns with `AS` so the options can refer to them. A chart draws
at most 500 points per series.

## SQL: what a panel may read

The app checks the SQL text when the document is pasted and refuses a panel that names any other table:

| Name | What it is |
|---|---|
| `user_<name>` | A table the user made in Data or that a Store action writes. Columns: `id`, `created_at`, `updated_at`, `data` (the row as JSON) and one column per declared column (`value`, `room`, …). A table that does not exist yet is a warning in the sheet; its panels show an error until it does. |
| `builtin_device_events` | The device log: `id`, `observed_at`, `device_id`, `device_name`, `room`, `capability`, `value` (JSON text: use `json_extract(value, '$')`), `previous`, `kind` (`state` or reachability; filter `kind = 'state'`), then `home_id`, `home` (the home's name). Kept 30 days by default. |
| `builtin_flow_runs` | One row per run: `id`, `flow_id`, `flow_slug`, `flow_name`, `flow_enabled`, `trigger_slug`, `trigger_name`, `trigger_type`, `status` (`running`, `succeeded`, `failed`, `aborted`), `started_at`, `finished_at`, `duration_ms` (NULL while running), `error_code`, `error_message`, `error_action`, `steps`, `retries`, `failed_step`, then `home_id`, `home`. |
| `builtin_flows` | One row per Flow: `id`, `slug`, `name`, `enabled`, `version`, `created_at`, `updated_at`, `trigger_type` (`device_event`, `schedule`, `webhook`, `mixed` or NULL), `last_run_at`, `last_run_status`, `runs_24h`, `failures_24h`, then `home_id`, `home`. |
| `json_each(...)`, `json_tree(...)` | SQLite's JSON table functions, e.g. over `data`. |

Never name `homes` (read homes through the views' `home_id` / `home` columns), `runs`, `action_executions`, `flows`, `actions`, `settings`, `credentials`, `dashboards`, `sqlite_*` or
`pragma_*`: the sheet blocks the import (`sereno-validate`: `error: dashboard.panels["…"]: Panel "…" reads "runs"; …`)
and the query guard refuses them at run time anyway. Run history is read only through `builtin_flow_runs` and
`builtin_flows`, which expose no step input or output, no action config, and no Flow description or tags.

The statement runs on a read-only connection, one statement only (no `;`-separated second one), with a 2 s
deadline, and returns at most **1,000 rows** (the rest is cut off; the card says so). Aggregate in SQL instead of
returning raw rows.

### Time range parameters

A panel follows the dashboard's time range by naming these parameters; they are the only ones allowed (any other
`:name` or `?` is an error in `sereno-validate` and fails the panel):

| Parameter | Bound to |
|---|---|
| `:from`, `:to` | The range's ends as UTC text in the stored format (`2026-11-15T09:30:00.000Z`), so `observed_at BETWEEN :from AND :to` or `started_at BETWEEN :from AND :to` compares as text without conversion. |
| `:bucket_seconds` | A bucket width in seconds suited to the range (e.g. 300 for 24 h); a chart that hits the row cap is re-run one bucket size up. |
| `:home` | The dashboard's home id, or SQL `NULL` on an All-homes dashboard. |

A statement that names neither `:from` nor `:to` shows "No time range" on its card (fine for "now"-relative panels).

Every dashboard has a Home setting: one home, or All homes (existing dashboards became All homes; a new one defaults
to the selected home). The Dashboards list shows the selected home's dashboards plus the All-homes ones. One panel
that works on both kinds:

```sql
SELECT room, round(avg(json_extract(value, '$')), 1) AS humidity
FROM builtin_device_events
WHERE capability = 'humidity' AND kind = 'state' AND observed_at BETWEEN :from AND :to
  AND (:home IS NULL OR home_id = :home)
GROUP BY room;
```

Filter on `home_id`, never on `home` (names repeat and change). On an All-homes dashboard `GROUP BY home` splits a
chart by home. User tables have no home column: a Flow that wants per-home rows stores `{{ flow.home_id }}`.

Bucketing idiom (UTC buckets labelled with their start):

```sql
SELECT strftime('%Y-%m-%dT%H:%M:%SZ', (unixepoch(observed_at) / :bucket_seconds) * :bucket_seconds,
  'unixepoch') AS bucket, room, round(avg(json_extract(value, '$')), 1) AS humidity
FROM builtin_device_events
WHERE capability = 'humidity' AND kind = 'state' AND observed_at BETWEEN :from AND :to
GROUP BY bucket, room ORDER BY bucket;
```

## Validation findings (all errors unless marked)

| Finding | Message shape |
|---|---|
| Wrong `format` / `format_version` | `Expected "format": "sereno.dashboard", found "…"` / `Unsupported dashboard format_version …` |
| Bad `exported_at` | `exported_at must be an ISO-8601 date such as 2026-09-30T12:00:00Z.` |
| Bad slug | `The dashboard slug "…" is not valid; use lowercase letters, digits and underscores, starting with a letter.` |
| Unknown or reserved visualization | `Panel "…" uses the unknown visualization "pie"; use one of stat, table, bar, line.` |
| Unknown key (warning) | `Unknown key "dashboard.panels[0].color" will be ignored.` |
| Bad `time_range` | `time_range must be {"preset": "15m"} (…) or {"from": …, "to": …} …` |
| Blank name | `The dashboard needs a name.` |
| Duplicate panel id | `Panel "…" has the same id as an earlier panel.` |
| Frame out of bounds / too small | `Panel "…" at (10, 0, 4×4) does not fit a 12-column grid.` / `… panels are at least 2×2.` |
| Overlap | `Panel "B" overlaps Panel "A".` |
| Refresh below 5 s | `Panel "…" refreshes every 1 s; the minimum is 5 s.` |
| Blank SQL / not a read | `Panel "…" has no query.` / `Panel "…" must start with SELECT or WITH.` |
| A table outside the list above | `Panel "…" reads "runs"; panels read only user tables (user_*) and the built-in views …` |

A missing `user_*` table is not a validator finding (the validator has no database); the import sheet shows it as a
warning.

## Examples

- `examples/automation-health.dashboard.json`: the "Automation health" dashboard the app seeds, exactly as File ›
  Export… writes it (stat, bar with `series_by`, line with `series_by`, two tables; Last 7 days).
- `examples/humidity.dashboard.json`: average humidity, by room, and by room over time from the device log
  (stat with unit and decimals, bar, bucketed line; Last 24 h).

## With the Sereno MCP server

When `validate_dashboard` and `create_or_update_dashboard` are listed (SKILL.md §11 rule 11, ADR 0044), validate
the whole document with `validate_dashboard` instead of `sereno-validate`: it runs the findings above and then a dry
run of every panel's SQL through the app's read-only panel path (one row, 2 s, the last 24 hours), so a missing
column or a write is an error before anything is saved. Then save with `create_or_update_dashboard`. It creates a
new dashboard, or replaces one only when you created it and nobody has saved it in the app since
(`list_dashboards` says `replaceable`). Never send a user's dashboard back with `replace_slug`; save under another
slug. At most 100 panels; nothing is deleted over MCP.
