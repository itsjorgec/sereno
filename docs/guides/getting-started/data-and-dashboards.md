---
title: Storing data and dashboards
description: Save rows from a Flow, browse and query them in Data, and chart them on a dashboard.
section: Getting started
order: 4
---

# Storing data and dashboards

Sereno keeps everything in one SQLite database on your Mac. Flows add rows to your own tables with the
[Store](../actions/store.md) action; the **Data** section shows them; **Dashboards** chart them.

## Save rows from a Flow

A Store step writes one row (or one row per list item) to a table you name, such as `humidity`. The table is created
on the first write. Each top-level value of the row becomes a column, typed by the first value written.

A Flow never contains SQL: Store is the only way a Flow writes data.

Example:
[Humidity every 10 minutes](../../../.claude/skills/sereno-flows/references/examples/log-humidity-every-10-min.flow.json)
reads every humidity sensor every ten minutes and stores one row per sensor in a table named `humidity`, with
the columns `device_id`, `device`, `room`, `value` and `observed_at`.

## The Data section

Open **Data** in the sidebar. The overview lists every table with its rows, size, last write, retention and the
Flow steps that write it. Three **Built-in** tables are always there and are read-only:

| Table | What it holds | Name in SQL |
|---|---|---|
| Device events | Every change your devices reported (the device log; on by default, set in Settings › Advanced) | `builtin_device_events` |
| Flow runs | One row per run: Flow, status, duration, trigger, the error if any | `builtin_flow_runs` |
| Flows | One row per Flow: enabled, trigger type, last run, runs and failures in the last 24 hours | `builtin_flows` |

Click a table to open it. The table view has search, **Filter** and a menu in every column header, sorting (⇧-click
for a second sort key), a **Columns** popover, and Export as CSV or JSON. **Add table** and **Import…** (CSV or JSON)
create tables by hand; **Retention…** sets how many days of rows to keep.

**Query** mode takes one read-only `SELECT` and shows its result in the same grid; ⌘↩ runs it. Your tables are named
`user_<name>` in SQL:

```sql
SELECT device, round(avg(value), 1) AS avg_humidity
FROM user_humidity
WHERE observed_at > strftime('%Y-%m-%dT%H:%M:%SZ', 'now', '-1 day')
GROUP BY device
```

Queries can read your `user_*` tables and the three built-in tables, nothing else, and can never change data.

## Dashboards

Open **Dashboards** in the sidebar (⌘5). A dashboard is a grid of panels; each panel runs one read-only query and
shows it as a **stat** (one big number), a **table**, a **bar** chart or a **line** chart.

- **Add dashboard** (⌘⇧N) on the list page; a dashboard named "Home" is there on your first visit.
- **Add Panel…** (⌘⌥N) in an open dashboard: write the query, pick the visualization, preview, save.
- Drag a panel by the grip in its header to move it, and by its bottom-right corner to resize it.
- **Refresh Dashboard** (⌘⌥R) runs every query again; each panel also refreshes on its own timer.
- Dashboards are documents too: ⌘V a `sereno.dashboard` document on the list page to import it, and File › Export…
  (⌘⇧E) to save one.

Examples you can open:

- [Humidity](../../../.claude/skills/sereno-flows/references/examples/humidity.dashboard.json)
- [Automation health](../../../.claude/skills/sereno-flows/references/examples/automation-health.dashboard.json),
  built on the Flow runs and Flows tables.

Data never leaves the Mac from here. A Flow can still send values out with an HTTP Request; that is the Flow's
choice, not the dashboard's.
