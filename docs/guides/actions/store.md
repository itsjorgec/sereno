---
title: Store
description: Writes a row to a local SQLite table.
section: Actions
order: 9
---

# Store

Saves a row to one of your tables in Sereno's local database. It is the only way a Flow writes data, and a Flow never
contains SQL. The rows show in the **Data** section and can be charted on a dashboard; see
[Storing data and dashboards](../getting-started/data-and-dashboards.md).

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Table | `table` | (required) | Lowercase letters, digits and `_`, starting with a letter, such as `humidity`. Created on the first write. |
| Row | `row` | (required) | An object whose values may be templates, or one `"{{ expression }}"` that gives an object. |
| Write mode | `mode` | `insert` | `insert` adds a row. `upsert` replaces the row whose key fields match, or adds one. |
| Key fields | `key_fields` | (required for `upsert`) | The row fields that identify a row, such as `["room"]`. |
| For each | `each` | none | A `"{{ expression }}"` that gives a list: one row per element, with `item` standing for the element inside **Row**. At most 1,000 rows, written together. |

In SQL the table is `user_<table>` (`user_humidity`). Each top-level value of the row becomes a column, typed by the
first value written to it; nested objects and lists stay as JSON.

## What it emits

```json
{ "table": "humidity", "row_id": 418, "inserted_at": "2026-12-06T09:10:01Z" }
```

With **For each**, also `row_ids` (a list) and `count`.

## Example

Keep the latest temperature per room, one row each, updated on every change:

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "latest_temperature_per_room",
    "name": "Latest temperature per room",
    "description": "Keeps one row per room with its newest temperature.",
    "tags": ["climate", "data"]
  },
  "actions": [
    {
      "slug": "temp_changes",
      "type": "device_event",
      "name": "Any temperature change",
      "config": {
        "device_id": "any",
        "capability": "temperature",
        "condition": "changed",
        "debounce_ms": 5000
      },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "save_latest",
      "type": "store",
      "name": "Save latest",
      "config": {
        "table": "room_temperature",
        "mode": "upsert",
        "key_fields": ["room"],
        "row": {
          "room": "{{ trigger.device.room }}",
          "device": "{{ trigger.device.name }}",
          "celsius": "{{ trigger.value | round: 1 }}",
          "at": "{{ trigger.changed_at }}"
        }
      },
      "position": { "x": 550, "y": 200 }
    }
  ],
  "edges": [
    { "from": "temp_changes", "port": "default", "to": "save_latest" }
  ],
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

To store a reading from every sensor at once, use a [Device Action](device-action.md) `get` on Any device and
**For each**:
[Humidity every 10 minutes](../../../.claude/skills/sereno-flows/references/examples/log-humidity-every-10-min.flow.json).

Related: [Transform](transform.md), [Storing data and dashboards](../getting-started/data-and-dashboards.md).
