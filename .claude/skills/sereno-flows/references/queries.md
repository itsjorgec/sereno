# Queries for the Data tab (worked examples)

Ten read-only queries the user pastes into **Data › any table › Query** and runs with ⌘↩. Every query here was run
on a scratch SQLite database built from `schema-v10.sql` with invented rows; the app was not used, so the guard
rules below come from `UserTables+Query.swift`.

The tables and every column are in `dashboards.md` ("SQL: what a panel may read"); not repeated here. The facts
these queries lean on:

- `builtin_device_events.value` and `.previous` are JSON text. `json_extract(value, '$')` gives a number, a text
  (enumerations: `'open'`, `'secured'`) or `1` / `0` for a boolean. `previous` is `NULL` for the first value seen.
- Capability slugs are the Flow-document ones: `on_off`, `power_state` (text `'on'` / `'off'`), `humidity`,
  `temperature`, `motion`, `contact`, `battery`, … Reachability rows have `kind = 'reachability'`, capability
  `'reachable'` and a boolean `value`; `kind = 'state'` is every real reading.
- Times are UTC text with a `Z` and milliseconds. A local day is `date(observed_at, 'localtime')`. Comparing to a
  moment: `observed_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-24 hours')`.
- A `NULL` device name or room means the device left the cache; the row is still in the log.

## What the guard accepts (code, not guesswork)

1. The text must start with `SELECT` or `WITH` after whitespace and `--` / `/* */` comments, else
   `Only SELECT queries can run here; … is not one.`
2. Exactly one statement (`Run one statement at a time.`), and SQLite must report it read-only.
3. Every table it reads must be a `user_*` table or one of the three `builtin_*` views. `runs`, `flows`, `actions`,
   `action_executions`, `settings`, `credentials`, `dashboards`, `sqlite_*`, `pragma_*`, `dbstat`, `homes` are refused; a
   query on the run views that names a base table is refused as well. `json_each` and `json_tree` are allowed.
4. It runs on a read-only connection and returns at most **1,000 rows** (`UserTables.defaultQueryLimit`); more is
   cut off and the status line reads "first N shown". CTEs, window functions (`row_number`, `lead`, `lag`), subqueries and
   `LIMIT` are all fine; there is no extra `LIMIT` the user must add.
5. Query mode binds no parameters at all (nor does MCP `query_table`): `:from`, `:to`, `:bucket_seconds` and `:home` exist only in a dashboard panel.
6. Each built-in view ends with two columns, `home_id` and `home` (the name). The `homes` table is refused; read homes through the views. With more than one home, filter in Query with a literal id (`home_id = '6A1C…'`; find it with `SELECT DISTINCT home_id, home FROM builtin_flows`) or `GROUP BY home` to compare homes. As a panel, replace the literal with `(:home IS NULL OR home_id = :home)`. Filter on the id, not the name.

Each query below says **Query only** or **Also a panel**. To make one a panel, put the SQL in a `table`, `bar` or
`line` panel (`dashboards.md`) and, where the note says so, add the time-range line the note names.

## 1. How many times a light was turned on, per day

Device by name **and** room. A turn-on is a row whose value is on and whose previous value was off, so a repeated
"on" report does not count and neither does the first value ever seen (`previous` is `NULL`).
**Also a panel** (`bar`, `x` `day`, `y` `times_on`): add `AND observed_at BETWEEN :from AND :to`.

```sql
SELECT date(observed_at, 'localtime') AS day, count(*) AS times_on
FROM builtin_device_events
WHERE device_name = 'Desk Lamp' AND room = 'Office'
  AND capability = 'on_off' AND kind = 'state'
  AND json_extract(value, '$') = 1 AND json_extract(previous, '$') = 0
GROUP BY day ORDER BY day DESC;
```

For a device that reports `power_state` (text) instead of `on_off` (boolean), use `capability = 'power_state'` and
`json_extract(value, '$') = 'on' AND json_extract(previous, '$') = 'off'`.

## 2. Hours a switch was on, per day

Each "on" row lasts until the next row of the same device (`lead`); the open last interval runs to now. The whole
interval is credited to the day it began, so an overnight stretch lands on the day it started. **Query only**
(a panel with `:from` would cut an interval's start off).

```sql
WITH changes AS (
  SELECT observed_at AS t, json_extract(value, '$') AS is_on,
         lead(observed_at) OVER (ORDER BY observed_at, id) AS next_t
  FROM builtin_device_events
  WHERE device_name = 'Dehumidifier' AND room = 'Basement'
    AND capability = 'on_off' AND kind = 'state')
SELECT date(t, 'localtime') AS day,
       round(sum((julianday(coalesce(next_t, strftime('%Y-%m-%dT%H:%M:%fZ', 'now'))) - julianday(t)) * 24), 2)
         AS hours_on
FROM changes WHERE is_on = 1
GROUP BY day ORDER BY day DESC;
```

## 3. Latest value per device for one capability

`row_number` keeps the newest row per device. **Also a panel** (`table`), no time range needed.

```sql
SELECT device_name, room, json_extract(value, '$') AS humidity, observed_at
FROM (SELECT *, row_number() OVER (PARTITION BY device_id ORDER BY observed_at DESC, id DESC) AS rn
      FROM builtin_device_events
      WHERE capability = 'humidity' AND kind = 'state')
WHERE rn = 1
ORDER BY room;
```

## 4. Devices that went unreachable in the last 24 hours

Counts the drops (`value` false) per device. **Also a panel** (`table`); it follows "now", not the time range.

```sql
SELECT device_name, room, count(*) AS drops, max(observed_at) AS last_drop
FROM builtin_device_events
WHERE kind = 'reachability' AND json_extract(value, '$') = 0
  AND observed_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-24 hours')
GROUP BY device_id ORDER BY drops DESC;
```

## 5. Humidity: lowest, average and highest per room per day

**Also a panel** (`line` with `x` `day`, `series` `["low","average","high"]`, or a `table`): add
`AND observed_at BETWEEN :from AND :to`.

```sql
SELECT date(observed_at, 'localtime') AS day, room,
       min(json_extract(value, '$')) AS low,
       round(avg(json_extract(value, '$')), 1) AS average,
       max(json_extract(value, '$')) AS high
FROM builtin_device_events
WHERE capability = 'humidity' AND kind = 'state'
GROUP BY day, room ORDER BY day DESC, room;
```

## 6. Runs per Flow per day, with the failures

`sum(status = 'failed')` counts the failed runs (a comparison is 1 or 0). **Also a panel** (`bar`, `x` `day`, `y`
`runs`, `series_by` `flow_name`): add `WHERE started_at BETWEEN :from AND :to` before `GROUP BY`.

```sql
SELECT date(started_at, 'localtime') AS day, flow_name, count(*) AS runs,
       sum(status = 'failed') AS failures
FROM builtin_flow_runs
GROUP BY day, flow_name ORDER BY day DESC, runs DESC;
```

## 7. The longest runs

`duration_ms` is `NULL` while a run is still going, so those are left out. **Also a panel** (`table`): add
`AND started_at BETWEEN :from AND :to`.

```sql
SELECT flow_name, started_at, duration_ms, status, error_code
FROM builtin_flow_runs
WHERE duration_ms IS NOT NULL
ORDER BY duration_ms DESC LIMIT 10;
```

## 8. Enabled Flows that have not run for 24 hours

`runs_24h` is already computed by `builtin_flows`. A Flow that never ran has `NULL` in `last_run_at`. **Also a
panel** (`table`), no time range needed.

```sql
SELECT name, trigger_type, last_run_at, last_run_status
FROM builtin_flows
WHERE enabled = 1 AND runs_24h = 0
ORDER BY name;
```

## 9. Which devices and capabilities are chattiest

Finds the noisy ones worth leaving out of a Device Event trigger or a dashboard. `LIMIT 20` is a choice, not a
requirement. **Also a panel** (`bar`, `x` `device_name`, `y` `events`, `series_by` `capability`): add
`AND observed_at BETWEEN :from AND :to`. The device log is kept 30 days by default, so this counts at most that.

```sql
SELECT device_name, room, capability, count(*) AS events
FROM builtin_device_events
WHERE kind = 'state'
GROUP BY device_id, capability ORDER BY events DESC LIMIT 20;
```

## 10. A user table: average per room per day

A table the user made in Data (or a Store action writes) is `user_<name>`; its declared columns (here `room`,
`value`) are real columns and `data` is the whole row as JSON. `created_at` is the same UTC text as above. Ask the
user for the table and column names; do not guess. **Also a panel**: add `WHERE created_at BETWEEN :from AND :to`
before `GROUP BY`.

```sql
SELECT date(created_at, 'localtime') AS day, room, round(avg(value), 1) AS average, count(*) AS readings
FROM user_readings
GROUP BY day, room ORDER BY day DESC, room;
```

A column that was never declared is still reachable: `json_extract(data, '$.room')`.
