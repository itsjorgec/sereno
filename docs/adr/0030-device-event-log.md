# 0030. Device event log: a built-in table of every HomeKit event

- Status: Accepted (Jorge, 2026-10-30; defaults on / 30 days / 512 MB)
- Date: 2026-10-30
- Deciders: Jorge (idea); orchestrator (Claude Fable 5.1)
- PRD: §9.1, §12, §16 item 8; ADR 0014, 0016, 0017, 0023, 0029; D-33, D-57

## Context

Jorge wants Sereno to store every event from every device by default, so history exists before any Flow is
authored. PRD §9.1 already specifies `device_state_log(id, device_id, capability, value JSON, observed_at)` (ring
buffer, default 30 days) and `devices_cache`. Both tables exist since migration v001
(`Packages/FlowStore/Sources/FlowStore/Migrations/V001EngineTables.swift`, `deviceStateLog`, index
`idx_device_state_log_device_id_observed_at`) and nothing reads or writes them (PLAN, "Open items surfaced in
slice 7c"). The log is also the backbone of the dogfood (PRD §16 item 8, sensor readings) and closes two gaps:
`DeviceEventSource` seeds `previous` from the in-memory hub cache, so `previous_value` is lost across restarts,
and the inspector and device list have no names before HomeKit connects (the slice 7c.7 root cause) because
`devices_cache` is never written.

Events already exist: `DeviceEvent` (`stateChanged(device:capability:value:previous:at:)`, `reachabilityChanged`,
`deviceAdded`, `deviceRemoved`, `backendStateChanged`) is published by `DeviceHub.events()` and consumed by
`DeviceEventSource` and `DeviceActionExecutor`.

## Decision

Keep the engine table `device_state_log` and record every device event into it from a `FlowServices` actor.

1. **Schema.** Not a `user_*` table: users cannot drop, rename or write an engine table. One row per
   `stateChanged`. Migration v005 adds `previous TEXT CHECK (json_valid(previous) OR previous IS NULL)` and
   `kind TEXT NOT NULL DEFAULT 'state'`, where kind is `state | reachability | added | removed`. Reachability rows
   have capability `reachable` and value true/false; added/removed rows store the device name snapshot in `value`.
   `backendStateChanged` is runtime status, already in diagnostics, and is not stored.
2. **Recorder.** A `DeviceEventRecorder` actor (ADR 0017) subscribes to `DeviceHub.events()` at `AppRuntime.start`,
   buffers rows and writes them through a new FlowStore `DeviceLogRepository` (ADR 0016: no GRDB in FlowServices)
   in one transaction per flush, every 1 s or 200 rows, so recording never sits on the trigger path (ADR 0023).
   Values equal to `previous` are still recorded; deduplication is the reader's job. A failed write increments a
   drop counter that diagnostics (ADR 0029) report as a number only.
3. **`devices_cache`.** The same recorder writes it on `deviceAdded`/`deviceRemoved` and on every hub device-list
   refresh, so names and rooms exist offline. The log joins to it for display; history of a removed device stays.
4. **Retention.** Separate from runs, same pattern as `RunRepository.prune(olderThan:maxBytes:)`
   (`RunRepository+Retention.swift`). Keys: `device_log.enabled` (default true), `device_log.retention_days`
   (30, PRD §9.1), `device_log.max_bytes` (512 MB), next to `retention.days` / `retention.max_bytes` in
   `SettingsKeys.swift`. Pruning runs with the run retention pass. `device_log.excluded_capabilities` (default
   empty) opts chatty meters out; there is no per-device opt-out in v1.
5. **Data tab (D-57).** A read-only "Built-in" group above the user tables shows "Device events". Grid, filters,
   export and query mode work on it; the query allowlist, which today admits only `user_*` (`tableNamePrefix` and
   the `forbiddenTable` check in `UserTables+Query.swift`), also admits the fixed view `builtin_device_events`
   (a SQL VIEW joining the log to `devices_cache` for `device_name` and `room`). Writes, rename, delete and
   "promote to column" are hidden for built-ins. Diagnostics export carries row count and byte size, never rows.
   `sereno.backup` does not include the log in Phase 1; export from the Data tab instead.
6. **Templates.** No new filter. A `{{ history }}` surface is Phase 2, alongside saved queries.

Note, 2026-11-05: DeviceKit treats a device's first reading after a launch as a silent baseline (no
`stateChanged`), so a value changed while Sereno was not running left no row and "Changed … ago" (D-85) dated the old
value. The recorder now compares, once per device and run, each capability's current value with its newest logged
`state` row (`DeviceLogCatchUp`, `DeviceLogRepository.latestStates`): a value that differs gets one ordinary `state`
row at first sight, `previous` being the logged value; no logged row means no row (the baseline stays silent). Never
for button presses. The row is log-only: it does not go to the hub, so no Device Event trigger fires from it. It
respects the log switch and the exclusions of item 4.

Note, 2026-11-06 (corrects the note above): only a device first seen reachable in this run is compared, because its
values were read at enumeration; a device first seen unreachable is never compared in that run (HomeKit's cached
value is not a reading), so its "Changed" time moves with its first live change. Turning the log on, or including a
capability again, compares once more, on fresh values, against the newest row actually logged. A live event the
catch-up already logged is not logged twice. Recorder error log lines carry an error type and code only
(`DeviceEventRecorder.logSummary(of:)`).

## Consequences

### Positive

History exists from first launch; the dogfood Flow shrinks to a Transform plus an HTTP Request or Store for
derived values; device names survive a cold start; `DeviceEventSource` can later seed `previous` from the log
(follow-up, not in this ADR).

### Negative / risks

The database grows. Estimate for 67 devices with change-based events: hundreds to a few thousand rows a day. A
1 Hz power meter is about 86 000 rows and 5 MB a day, hence the per-capability exclusion and the byte cap. The
Data tab needs a second allowlist. Values are stored in clear text in the local database, like Store tables;
nothing is logged or exported by default.

## Alternatives considered

- A `user_device_events` table: users could break it, and Store-action semantics would leak into it.
- A Flow template that Stores everything: the user must author it, and one Flow per device type.
- Logging only devices referenced by Flows: defeats "history before you need it".
- Writing rows synchronously from the trigger path: adds latency to every Flow.

## Related

PRD §9.1, §12, §16 item 8; ADR 0014, 0016, 0017, 0023, 0029; D-33, D-57.

## Implementation notes (2026-10-30)

Shipped in slice 8a with these deviations from the Decision section. `DeviceEventRecorder` writes `added` rows only for
devices not already in `devices_cache`, so a restart does not re-log the whole Home. Devices missing from the backend
after `connectAll` are marked removed (`devices_cache.removed_at`) without a log row. Reachability changes update
`devices_cache.reachable` as well as the log. `builtin_device_events` is reachable in query mode through its two backing
tables, because GRDB's `DatabaseRegion` reports tables, not views, so the allowlist admits the view and both tables.
Query mode binds arguments through `QueryArgument` (`UserTables.query(sql:arguments:)`), which the built-in grid uses
for its filters instead of interpolating values.
