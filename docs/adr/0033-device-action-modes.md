# 0033. Device Action modes: `set` (today) and `get` (read a capability), with Store `each`

- Status: Accepted
- Accepted by Jorge 2026-11-05 with the failure policy of §2 changed (PRD edits applied the same day)
- Date: 2026-10-31
- Deciders: Jorge (request, 2026-10-31; acceptance and §2, 2026-11-05); orchestrator (Claude Fable 5.1)
- PRD: §7.2 A2, §7.2 A6, §7.1 T1, §12, §16 item 8; ADR 0005, 0023, 0025, 0032

## Context

Jorge, 2026-10-31: "one of them should be a device action. Device action then has a bunch of sub actions
available. Get state, set state, etc. (i guess just two?). We should maybe copy all the functionality in a
shortcut?" Apple Shortcuts' Home actions are two: control an accessory (set) and get its state (read), plus
running a scene. Sereno has the first only: `DeviceActionExecutor` writes and verifies; no action reads a
device, which is why ADR 0032 rejected a scheduled sampler ("impossible without a read action") and chose
event capture, whose averages weight changes, not time.

The read path exists below the action layer. `DeviceHub.read(_:_:)` routes to the backend and updates
`lastKnownValue`; `HomeKitAdapter.read` checks reachability first (`requireReachable`, no round trip for an
unreachable device), then calls `HMCharacteristic.readValue()` per mapped characteristic through
`HomeKitBridge.perform(.read, on:)`, concurrently, with no timeout of its own. Its only callers today are write
verification (`DeviceActionExecutor.confirmation`) and the Devices view read-back (`DevicesModel.confirm`).

## Decision

### 1. A `mode` field, not a new node type

`DeviceActionConfig` gains `mode: "set" | "get"`, read with `ConfigReader.choice(default: .set)`, so every
existing Flow is unchanged. This is a config extension within ADR 0005, like `TransformConfig.mode` and
`StoreConfig.mode`. The export schema needs no change (`config` is free-form in `flow.v1.schema.json`).

| field | `set` (today) | `get` |
|---|---|---|
| `device_id` / `device_ids[]` | one or several, required | one or several, required |
| `device_id: "any"` (ADR 0032 §2) | rejected (only valid in `get`) | every device reporting `capability`, by name |
| `capability` | `Capability.isWritable` only | any capability the device reports |
| `value` | required, templated | ignored |
| `verify`, `transition_ms` | as today | ignored |
| `on_error` | as today | as today; a failed read is an error only in the single form (§2) |
| `timeout_seconds` | as today | bounds the whole read |

Stray `set` fields in a `get` config are ignored, not reported, so an imported Flow still runs; the inspector
clears them when the mode is switched (§5).

### 2. Read semantics: one device asked for fails the action, a list yields `null`

`get` reads live through `DeviceHub.read`, all target devices concurrently (one `withTaskGroup`, as
`HomeKitBridge.perform` already does per characteristic), each bounded by a `readTimeout` executor parameter
of 5 s (the same figure as `verifyTimeout`; PRD §7.2 A2 "within 5s"). The per-read timeout lives in the
executor, which races the read against the clock and stops waiting; `DeviceHub`, `HomeKitAdapter` and
`SimulatedBackend` are not changed for it. `timeout_seconds` (default 30, ADR 0023 §3) stays the outer bound,
so a Home of forty sensors samples in one read time, not forty. A `get` never writes to a device.

The form of the config decides what a failed read does, not the number of devices found at run time:

- **Single form** (`device_id` holding one concrete id): a read that throws (`DeviceError.unreachable`,
  `backendUnavailable`) or exceeds `readTimeout` **fails the action**, with the codes and the `on_error`
  handling a failed `set` has today (`device_unreachable`, `backend_unavailable`; a timeout is `timeout`,
  `ActionError.RunnerCode.timeout`). Nothing is emitted on the success port.
- **List form** (`device_ids[]` of any length, one entry included, or `device_id: "any"`): the action **never
  fails because a device did not answer**. That device's reading has `value: null`, `value_text: null` and
  `error: { code, message }`; if every device fails, the action still succeeds with `failed_count == count`.
  `"any"` with no matching device emits `readings: []`, `count: 0`, `failed_count: 0`.

Both forms fail for configuration errors: unknown capability (`invalid_config`), `device_not_found`,
`unsupported_capability`, `"any"` in `set` mode. The last known value is never substituted for `value` and no
reading carries a `stale` flag. Why (Jorge, 2026-11-05: "if flow is just for one device, fail the step; if
it's for multiple, provide a null? last value is not accurate"): a last known value is not an accurate
reading; one device asked for and not answering is a failure; many devices sampled should not lose the rest
to one dead battery. A Flow that wants only good readings adds a Condition on `{{ x.error }}` or
`{{ x.failed_count }}`.

Note, 2026-11-06: a read that returns no value is a failed reading with code `no_value` ("The device has no value
for this capability."). It fails the single form and counts in `failed_count` in the list form
(`DeviceActionExecutor.Code.noValue`).

### 3. Output: one event per action, no fan-out

A reading is shaped like the Device Event trigger's event (PRD §7.1 T1, `DeviceTriggerFire`), so the same
`{{ … }}` paths work after a trigger and after a `get`:

```json
{ "device": { "id": "homekit:…", "name": "Bathroom sensor", "room": "Bathroom", "type": "sensor" },
  "capability": "humidity", "capability_name": "Humidity",
  "value": 61.4, "value_text": "61.4 %", "previous_value": 60.9,
  "observed_at": "2026-10-31T14:30:02Z", "error": null }
```

`error` is `null` on a successful reading (note, 2026-11-06: a read with no value is never a success; the declared
sample shows `error: null` while the autocomplete still offers `error.code` /
`error.message`). `previous_value` is the hub's `lastKnownValue` captured before the
read (or `null`); it is labelled previous, so it stays, also on a failed reading. `observed_at` is the read
instant. A single `device_id` emits the reading itself. `device_ids[]` or `"any"` emits one event
`{ capability, capability_name, readings: [ … ], count, failed_count, observed_at }`, matching the `set` mode
precedent (`device_ids[]` emits `{ results: [ … ] }` today).

Fan-out (one child execution per device) was rejected after reading the runner: `ExecutionResult` holds one
`output` and one `port`; `RunExecution.route` delivers that single event once per outgoing edge; no executor
emits several events (Send to Flow `fire_and_forget` emits `{ run_id }`, ADR 0023 §4); PRD §7 and ADR 0023 §1
say "every action emits exactly one event". Fan-out would change the runner, the run tree, the runs drawer
and what `{{ slug }}` means downstream; one event changes nothing there.

`ActionConfig.declaredOutputShape` is static per type (`ActionConfigs.declaredOutputShape(for:)` in
`TemplateContext.make` and `AppRuntime.sample(of:marker:)`); it gains a config-aware
`declaredOutputShape(for config:)` with the static value as default, so the autocomplete after a `get` offers
`readings[].value`, not `confirmed_value`.

### 4. Store `each`: one row per element

To write one row per reading, `StoreConfig` gains an optional `each`: a `{{ expression }}` that must render to
an array. When present, `row` is rendered once per element with `item` bound to the element (the name
`map`/`filter` already use, `docs/TEMPLATE.md` "`map` and `filter`"), all rows in one transaction; the output
adds `row_ids` and `count` (`row_id` is the last). The template language stays loop-free: the iteration is
the action's, like `map` is the filter's. The sampler row, into the same `humidity` table as ADR 0032 §1 so
the dashboard panels in ADR 0032 §4 need no change:

```json
{ "table": "humidity", "each": "{{ get_humidity.readings }}",
  "row": { "device_id": "{{ item.device.id }}", "device": "{{ item.device.name }}",
           "room": "{{ item.device.room }}", "value": "{{ item.value | round: 1 }}",
           "observed_at": "{{ item.observed_at }}" } }
```

A failed reading renders `value` to `null` (`round` returns `null` for `null`, `docs/TEMPLATE.md`).

### 5. Inspector, canvas and samples (D-95)

A "Mode" segmented control (`SegmentedControl`, D-29) is the first row of the Device Action form, Set state ·
Get state, stored as `mode`; the other rows use `FieldSchema.visibility` `.when(key: "mode", isOneOf:)` as
Transform and Store do. Switching to Get state removes `value`, `verify` and `transition_ms` from the config.
The device picker offers "Any device" (`allowsAnyDevice`) in `get` mode only; the capability popup drops
`writableOnly` in `get` mode. Canvas: `set` keeps today's `<device> · <capability> → <value>`; `get` reads
`Get · Humidity · Any device` / `Get · Humidity · 3 devices` / `Get · Humidity · <device id>`, built like the
Device Event "Any device" branch in `CanvasSubtitles.deviceEvent`. The SAMPLE EVENT and downstream
autocomplete get a live sample for `get` built from `hub.devices()` current values, the way
`AppRuntime+TriggerSamples.deviceEventSample` does for the trigger.

### 6. Scenes are out of scope

HomeKit action sets (`HMActionSet`) are not modelled in DeviceKit (no scene or action-set symbol in
`Packages/DeviceKit/Sources`); running one needs a `Scene` entity, `DeviceBackend.scenes()` and `run(scene:)`
and a picker. A later `mode: "scene"` on this action or a separate ADR; this ADR takes no position.

### 7. Dogfood consequence

ADR 0032 §1 (capture by event) stays v1. A second bundled sample, `Fixtures/samples/humidity-sampler.flow.json`
(Schedule `interval` `30m` → Device Action `get` humidity `any` → Store `each` into `humidity`), writes a
time-regular row per sensor into the same table, which closes ADR 0032's "averages weight changes, not time"
caveat for homes running the sampler. A sensor that does not answer stores a row whose `value` is NULL; SQL
aggregates (`avg`, `min`, `max`) skip NULL on their own, so the panels need no filter.

Note, 2026-11-06: a `get` on HomeKit can publish a state change when the read reveals a change HomeKit never
notified (`HomeKitAdapter.read` reconciles the tracker). That is a real change and can fire Device Event triggers,
so with both humidity samples enabled the sampler's read can make "Humidity history" write a row too.

## Consequences

### Positive

Shortcuts parity for the two Home actions with no new node type; the sampler ADR 0032 called impossible needs
a config field, an executor branch and one Store field; `item` reuses a name users already know; every
reading has the trigger's shape, so `{{ trigger.value }}` and `{{ get_humidity.value }}` read alike. A `value`
is always a live reading or `null`, never an old value presented as current.

### Negative / risks

A 30-minute `any` read over BLE sensors is a burst of `readValue` calls on the home hub; `readTimeout` bounds
the executor's wait only (§2), and the dogfood measures it (hands-on checklist). The two forms differ on
purpose: `device_id` with one id fails where `device_ids[]` with that same id does not. In the list form a
silently dead sensor shows up as `failed_count` and NULL rows, not as a failed run; a user who wants a failure
uses a Condition. `declaredOutputShape(for config:)` touches the autocomplete seam. Store `each` is the first
action-level iteration; a template that renders to a huge array writes a huge transaction (cap at 1 000
elements, `each_too_long`).

## Alternatives considered

- **A new "Read Device" node type**: clearest in the palette, but a twelfth type (ADR 0005) with its own export,
  schema, inspector and MCP tool; the owner asked for sub-actions of one action.
- **Fan-out (N child executions)**: rejected in §3; the runner, PRD §7 and the run tree assume one event.
- **Last known value with `stale: true`, never failing** (the proposal of 2026-10-31, with `stale_count` and a
  `stale` column in the sampler row): one rule for one device and many; rejected by the owner on 2026-11-05,
  "last value is not accurate".
- **Fail per `on_error` whenever a device does not answer**: matches `set` and is what the single form does
  (§2); for the list form it loses the other readings, so rejected there.
- **Store accepts a `row` that renders to an array**: no new field, but a reading cannot be reshaped into flat
  columns without `item`, and the generated columns index top-level scalars only (PRD §9.3).
- **Flat readings (`device_name`, `room` at top level)**: would avoid `each` for one device but breaks the
  shared shape with T1; rejected.

## PRD edits (applied 2026-11-05)

- §7.2 A2 Config: `mode` (`set` | `get`, default `set`); in `get`, `value`, `verify` and `transition_ms` do
  not apply and `device_id` accepts `"any"`.
- §7.2 A2 Emits: the `set` shape as before; `get` with one device: the reading of §3; `get` with
  `device_ids[]` or `"any"`: `{ capability, capability_name, readings[], count, failed_count, observed_at }`.
- §7.2 A2 Reliability: `get` with one device: a read that fails or exceeds 5 s fails the action; with
  several: that reading's `value` is null with an `error`; the last known value is never substituted.
- §7.2 A6 Config: `each` (optional template rendering to an array, at most 1 000 elements; `row` is written
  once per element with `item` bound, in one transaction). Emits: `row_ids` and `count` when `each` is set.
- §7.1 T1 Config: `device_id` accepts `"any"` (ADR 0032 §2, accepted 2026-10-31).

## Related

ADR 0005 (fixed actions), 0023 §1, §3 (one event, timeouts), 0025 §4 (the write path this mirrors), 0032 (the
capture Flow this complements); PRD §7.1 T1, §7.2 A2, A6, §12, §16 item 8; `docs/PLAN.md` "Phase 1 — slice
8b"; `docs/TEMPLATE.md` (`item`).
