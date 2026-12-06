---
title: Device Action
description: Writes a value to a device capability and verifies it, or reads devices live.
section: Actions
order: 5
---

# Device Action

Sets a device (turn a light on, dim it, lock a door, change a thermostat) or reads one or more devices live.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Mode | `mode` | `set` | `set` writes a value and checks it took. `get` reads the current value and never writes. |
| Device | `device_id` or `device_ids` | (required) | One device, several devices, or (in `get` only) **Any device**: every device in the Flow's home that has the capability. |
| Capability | `capability` | (required) | What to set or read. In `set`, only capabilities a device can be told to change (★ on the [Device Event](device-event.md#capabilities) page). |
| Set to | `value` | (required in `set`) | The value to write, such as `true`, `40` or `"secured"`. May be a template. |
| Transition | `transition_ms` | none | In `set`, for lights that can fade: the fade time in milliseconds. |
| Verify after write | `verify` | `true` | In `set`, read the device back within 5 seconds and report whether the value took. |

A device that does not answer fails the step with `device_unreachable`. Sereno never fills in a last known value
for a reading it could not get.

## What it emits

`set`:

```json
{ "device": { "id": "…", "name": "Porch Light", "room": "Porch", "type": "light" }, "capability": "on_off",
  "requested_value": true, "confirmed_value": true, "verified": true, "latency_ms": 410 }
```

`get` with one device, a reading:

```json
{ "device": { "id": "…", "name": "Bathroom Sensor", "room": "Bathroom", "type": "sensor" },
  "capability": "humidity", "capability_name": "Humidity", "value": 61, "value_text": "61%",
  "previous_value": 58, "observed_at": "2026-12-06T09:10:00Z", "error": null }
```

`get` with several devices or Any device: `{ "capability", "capability_name", "readings": [ … ], "count",
"failed_count", "observed_at" }`, one reading per device. A device that does not answer gives a reading with
`value: null` and an `error`, and the step still succeeds. Store one row per reading with
[Store](store.md)'s **For each**.

## Locks, alarms and garage doors

A Flow that sets `lock`, `security_system`, or a garage door's `target_position` is a **sensitive** Flow. Turning it
on, or saving a change that adds such a write to an enabled Flow, asks for Touch ID or your password (when that
setting is on in Settings › General). Runs themselves never ask. See
[Security](../security.md#touch-id-for-sensitive-gestures).

## Examples

- [Porch light at sunset](../../../.claude/skills/sereno-flows/references/examples/light-on-at-sunset.flow.json):
  a `set` with retries.
- [Toilet fan off after the light](../../../.claude/skills/sereno-flows/references/examples/fan-off-after-light.flow.json):
  a `get`, then a Condition, then a `set`.
- [Humidity every 10 minutes](../../../.claude/skills/sereno-flows/references/examples/log-humidity-every-10-min.flow.json):
  a `get` on every humidity sensor.

A light that turns on with motion and off five minutes later is on the [Delay](delay.md) page.

Related: [Device Event](device-event.md), [Condition](condition.md), [Approval](approval.md).
