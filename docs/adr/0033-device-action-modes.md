# 0033. Device Action modes: `set` (today) and `get` (read a capability), with Store `each`

- Status: Proposed
- Date: 2026-10-31
- Deciders: Jorge (request, 2026-10-31); orchestrator (Claude Fable 5.1)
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
| `on_error`, `timeout_seconds` | as today | as today; `timeout_seconds` bounds the whole read |

Stray `set` fields in a `get` config are ignored, not reported, so an imported Flow still runs; the inspector
clears them when the mode is switched (§5).

### 2. Read semantics and failure policy

`get` reads live through `DeviceHub.read`, all target devices concurrently (one `withTaskGroup`, as
`HomeKitBridge.perform` already does per characteristic), each bounded by a `readTimeout` executor parameter
of 5 s (the same figure as `verifyTimeout`; PRD §7.2 A2 "within 5s"). `timeout_seconds` (default 30, ADR 0023
§3) stays the outer bound, so a Home of forty sensors samples in one read time, not forty.

**A failed read never fails the action.** A device whose read throws (`DeviceError.unreachable`,
`backendUnavailable`) or exceeds `readTimeout` yields a reading with `stale: true`, `value` = the hub's
`lastKnownValue` (or `null` when it has none) and `error: { code, message }`. The action fails only for
configuration errors: unknown capability (`invalid_config`), `device_not_found`, `unsupported_capability`,
`"any"` in `set` mode. `"any"` with no matching device emits `readings: []`, `count: 0`, not an error. A
sampler over ten sensors must not lose nine readings to one dead battery, and one device follows the same rule
so there is one rule. A Flow that must not act on stale data adds a Condition on `{{ x.stale }}`.

### 3. Output: one event per action, no fan-out

A reading is shaped like the Device Event trigger's event (PRD §7.1 T1, `DeviceTriggerFire`), so the same
`{{ … }}` paths work after a trigger and after a `get`:

```json
{ "device": { "id": "homekit:…", "name": "Bathroom sensor", "room": "Bathroom", "type": "sensor" },
  "capability": "humidity", "capability_name": "Humidity",
  "value": 61.4, "value_text": "61.4 %", "previous_value": 60.9,
  "observed_at": "2026-10-31T14:30:02Z", "stale": false, "error": null }
```

`previous_value` is the hub's `lastKnownValue` captured before the read; `observed_at` is the read instant
(for a stale reading, the sample instant, not when the value was last seen). A single `device_id` emits the
reading itself. `device_ids[]` or `"any"` emits one event
`{ capability, capability_name, readings: [ … ], count, stale_count, observed_at }`, matching the `set` mode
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
           "observed_at": "{{ item.observed_at }}", "stale": "{{ item.stale }}" } }
```

### 5. Inspector, canvas and samples (proposed D row in `docs/PLAN.md` slice 8b)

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
caveat for homes running the sampler. A room whose sensor is offline writes a `stale: true` row, which the
panels can exclude with `WHERE stale = 0` (declared column `stale`, number).

## Consequences

### Positive

Shortcuts parity for the two Home actions with no new node type; the sampler ADR 0032 called impossible needs
a config field, an executor branch and one Store field; `item` reuses a name users already know; every
reading has the trigger's shape, so `{{ trigger.value }}` and `{{ get_humidity.value }}` read alike.

### Negative / risks

A 30-minute `any` read over BLE sensors is a burst of `readValue` calls on the home hub; `readTimeout` and
the stale fallback bound it, and the dogfood measures it (hands-on checklist). Stale readings are data, not
errors, so a silently dead sensor shows up as `stale_count`, not as a failed run; a user who wants failures
uses a Condition. `declaredOutputShape(for config:)` touches the autocomplete seam. Store `each` is the first
action-level iteration; a template that renders to a huge array writes a huge transaction (cap at 1 000
elements, `each_too_long`).

## Alternatives considered

- **A new "Read Device" node type**: clearest in the palette, but a twelfth type (ADR 0005) with its own export,
  schema, inspector and MCP tool; the owner asked for sub-actions of one action.
- **Fan-out (N child executions)**: rejected in §3; the runner, PRD §7 and the run tree assume one event.
- **Fail per `on_error` when a device is unreachable**: matches `set`, loses the other readings; rejected in §2.
- **Store accepts a `row` that renders to an array**: no new field, but a reading cannot be reshaped into flat
  columns without `item`, and the generated columns index top-level scalars only (PRD §9.3).
- **Flat readings (`device_name`, `room` at top level)**: would avoid `each` for one device but breaks the
  shared shape with T1; rejected.

## Proposed PRD edits (for the owner, not applied)

- §7.2 A2 Config: add `mode` (`set` | `get`, default `set`); in `get`, `value`, `verify` and `transition_ms`
  do not apply and `device_id` accepts `"any"`.
- §7.2 A2 Emits: "`set`: `{ device, capability, requested_value, confirmed_value, verified, latency_ms }`;
  `get`: the T1 reading shape plus `observed_at`, `stale`, `error`; several devices: `{ readings[], count,
  stale_count }`."
- §7.2 A2 Reliability: "A `get` read that fails or exceeds 5 s yields the last known value with `stale: true`."
- §7.2 A6 Config: add `each` (optional template rendering to an array; `row` is written once per element with
  `item` bound). Emits: add `row_ids`, `count` when `each` is set.
- §7.1 T1 Config: `device_id` accepts `"any"` (ADR 0032 §2, accepted 2026-10-31; not yet in the PRD text).

## Related

ADR 0005 (fixed actions), 0023 §1, §3 (one event, timeouts), 0025 §4 (the write path this mirrors), 0032 (the
capture Flow this complements); PRD §7.1 T1, §7.2 A2, A6, §12, §16 item 8; `docs/PLAN.md` "Phase 1 — slice
8b"; `docs/TEMPLATE.md` (`item`).
