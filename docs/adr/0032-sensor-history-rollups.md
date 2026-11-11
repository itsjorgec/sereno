# 0032. Sensor history: a capture Flow per capability, per-table retention, rollups in SQL

- Status: Accepted
- Accepted by Jorge 2026-10-31 (PRD edits applied the same day)
- Date: 2026-10-31
- Deciders: Jorge (dogfood goal, 2026-10-31); orchestrator (Claude Fable 5.1)
- PRD: §7.1 T1, §7.2 A6, §9.1, §9.3, §16 Phase 1 item 8, §18 Q6; ADR 0005, 0024, 0030, 0031

## Context

PRD §16 item 8 replaces the owner's existing pipeline (a phone shortcut posting to a cloud function that appends a CSV
in a cloud drive) with a Flow. The goal as stated on 2026-10-31: capture the humidity of every humidity sensor in the
home so a dashboard (ADR 0031) can show averages per room and for the whole home over chosen timeframes. No Drive
export, on-change cadence is fine, no alerting, gaps while the Mac sleeps are accepted (the target is an always-on Mac).
The built-in device log (ADR 0030) already records every humidity change for 30 days; Jorge wants humidity kept longer,
in a user table with its own retention, and asked whether that is "a flow that runs every 30 mins for the specified
sensors > put data to data table".

It is not, and this ADR says so. The eleven action types (ADR 0005) have no action that reads a device or queries
a table: `device_event`, `schedule` and `webhook` start Runs; `device_action` writes; `store` writes a row built
from the incoming event. A Schedule trigger firing every 30 minutes has nothing to store, because no action can
ask a sensor for its value. `{{ history }}` and a query input are Phase 2 (ADR 0030 §6). Today's
`DeviceEventConfig` also takes exactly one `device_id` (`DeviceEventSource` matches
`registration.deviceID == device`), so "all humidity sensors" means one trigger per sensor.

## Decision

1. **Capture by event, not by schedule.** The dogfood Flow is `Device Event (humidity, changed) → Store`. The
   Store row is built from the trigger event (`DeviceTriggerFire` emits `device { id, name, room, type }`,
   `value`, `changed_at`):
   `{ "device_id": "{{ trigger.device.id }}", "device": "{{ trigger.device.name }}",
   "room": "{{ trigger.device.room }}", "value": "{{ trigger.value | round: 1 }}",
   "observed_at": "{{ trigger.changed_at }}" }` into table `humidity` with declared columns `room` (text),
   `value` (number), `observed_at` (datetime), so `user_humidity` has indexed generated columns for the queries
   below. The Flow ships as `Fixtures/samples/humidity-history.flow.json`, which answers PRD §18 Q6 (yes, a
   bundled sample; in-app "New Flow from sample…" is wave 2, D-69).
   > 2026-10-31: correction to the wording above. `StoreConfig` (`FlowEngine/Config/StoreConfig.swift`) has only
   > `table`, `row`, `mode` and `key_fields`; a Flow cannot declare columns. Generated columns come from the first
   > row's top-level scalar keys (PRD §9.3), and declared (typed, indexed) columns are set from the Data tab
   > (`DeclaredColumn` in FlowStore). The merged sample is `Fixtures/samples/humidity-history.flow.json`.
2. **One trigger for every sensor of a capability.** `DeviceEventConfig.deviceID` accepts the sentinel `"any"`
   (a config value, not a new node type, ADR 0005): `DeviceEventSource` keeps such registrations keyed by
   capability and fires for every device that reports it; the inspector device picker gains an "Any device" row
   at the top; `AppRuntime+TriggerSamples` keeps its sample shape. The sample Flow uses it, so import needs no
   mapping and a new sensor is captured the day it is paired. The alternative, `device_ids[]` as on
   `DeviceActionConfig`, is not added: it would make the sample Flow a per-home edit.
3. **Per-table retention.** `meta_user_tables.retention_days INTEGER NULL` (migration `v006_dashboards`, ADR 0031
   §1; NULL = keep forever, the current behaviour). `UserTables.applyRetention(now:)` deletes rows with
   `created_at` before the cutoff for every table with a value and runs from `AppRuntime.pruneAll()` after the
   device log, so "Prune now" and the retention pass cover runs, log and user tables (which also closes the
   "Prune now reports runs only" open item). Set from the Data tab table header menu, "Retention…" (D-68).
   The built-in log stays at 30 days; humidity lives in `user_humidity` for as long as its table says.
4. **Rollups are SQL in dashboard panels**, not stored tables. The three dogfood panels (ADR 0031; wave 1 uses a
   literal window, wave 2 replaces it with `:from`/`:to`):

   ```sql
   -- stat: whole-home average, last 7 days
   SELECT round(avg(value), 1) FROM user_humidity
   WHERE observed_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-7 days');
   -- bar: average per room
   SELECT room, round(avg(value), 1) AS humidity FROM user_humidity
   WHERE observed_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-7 days') GROUP BY room ORDER BY room;
   -- line: hourly average per room
   SELECT strftime('%Y-%m-%dT%H:00:00Z', observed_at) AS hour, room, round(avg(value), 1) AS humidity
   FROM user_humidity WHERE observed_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-7 days')
   GROUP BY hour, room ORDER BY hour;
   ```

   The same questions over the built-in view, for the first 30 days or for homes without the Flow:

   ```sql
   SELECT room, round(avg(json_extract(value, '$')), 1) AS humidity, count(*) AS samples
   FROM builtin_device_events
   WHERE capability = 'humidity' AND kind = 'state'
     AND observed_at >= strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-7 days')
   GROUP BY room ORDER BY room;
   ```

   `value` in the log is JSON text, hence `json_extract`; `StoreTimestamp` strings sort as text, hence the
   `strftime` format with `%f` and `Z`. The sentinel `kind = 'state'` excludes reachability rows.

## Consequences

### Positive

The dogfood exercises the product's core path (trigger → Store → Data → dashboard) with no new node type and no
new network path. Rooms come from the event, not from a join. Retention becomes a per-table property any Store
user can set.

### Negative / risks

`"any"` widens the trigger surface: a Flow with `any` + `on_off` runs on every switch in the home; the inspector
subtitle must say "Any device" so this is visible on the canvas. Sampling is on change, so a room whose humidity
does not move writes nothing; averages weight changes, not time. A time-weighted average needs the Phase 2 query
input. A scheduled snapshot (read every sensor every 30 min) stays out until an action can read a device.

## Alternatives considered

- **Per-capability retention override on the built-in log** (`device_log.retention_overrides`): cheapest, no
  Flow at all, but the dogfood would then exercise nothing of Flows; keep as a later option.
- **A `query` input on Store/Transform for scheduled rollups**: the right Phase 2 shape (ADR 0030 §6), too large
  for this slice and not needed for averages the dashboard can compute.
- **A scheduled Flow that reads sensors**: impossible without a read action; rejected rather than faked.
- **`device_ids[]` on Device Event**: works, but the sample Flow stops being importable without a mapping.

## Notes

2026-10-31: Jorge accepted §2 (the "any" device trigger). Task 8.10 is in progress.

## Related

ADR 0005 (fixed actions), 0024 (schedule semantics), 0030 (the log, §6 Phase 2 history), 0031 (dashboards and the
`v006_dashboards` migration); PRD §16 item 8, §18 Q6; proposed D-68, D-69 (PLAN "Phase 1 — slice 8").
