---
title: Device Event
description: Starts a Run when a device capability changes or meets a condition.
section: Actions
order: 1
---

# Device Event

A trigger. It starts a run when a device reports a change: a door opens, motion stops, the temperature crosses a
line, a light stays off for ten minutes.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Device | `device_id` | (required) | The device to watch, or **Any device**: every device in the Flow's home that reports the capability. |
| Capability | `capability` | (required) | What to watch: `contact`, `motion`, `temperature`, `on_off`… (list below). |
| Fires when | `condition` | `changed` | `changed`, `equals`, `greater_than`, `less_than`, `between`, `crosses_above`, `crosses_below`. |
| Value (Range for `between`) | `value` | | What the condition compares with. A number for the ordering conditions, `[low, high]` for `between`, any value for `equals` (`true`, `"open"`, `21`). Not used with `changed`. |
| Held for | `held_for` | none | Fire only once the condition has stayed true this long: `"30s"`, `"10m"`, `"1h30m"`. |
| Debounce | `debounce_ms` | `0` | Wait for this many milliseconds of quiet before firing. |
| Only if changed | `only_if_changed` | `true` | Ignore a device reporting the same value again. |
| Ignore changes made by Flows | `ignore_flow_writes` | `false` | Skip a change that one of your Flows' Device Actions made in the last 5 seconds. |

Notes:

- `crosses_above` and `crosses_below` fire only when the value passes the line, not on every reading beyond it.
- **Held for** works with `equals`, `greater_than`, `less_than` and `between`. It fires once per stretch: turning
  the light back on cancels the wait, and nothing fires again until the condition has been false and true again. It
  cannot be combined with a debounce, and does not work on buttons. Use it instead of a trigger followed by a Delay
  and a re-check.
- **Ignore changes made by Flows** stops a Flow from reacting to its own writes. A change by a person, a wall switch
  or another app still fires, except one that sets the same value within those 5 seconds.
- A value template here is filled in once, when the Flow is turned on, with no event to read: use constants.

## What it emits

```json
{
  "device": { "id": "…", "name": "Front Door", "room": "Hallway", "type": "sensor" },
  "capability": "contact",
  "capability_name": "Contact",
  "value": "open",
  "value_text": "Open",
  "previous_value": "closed",
  "previous_value_text": "Closed",
  "changed_at": "2026-12-06T18:42:10Z"
}
```

Later steps read it as `trigger`: `{{ trigger.device.name }}`, `{{ trigger.value }}`. With **Held for**, the event
also has `held_since` and `held_for_seconds`, and `changed_at` is when the hold started.

## Capabilities

Values are what `value` holds. ★ marks the ones a [Device Action](device-action.md) can set.

| Capability | Value | | Capability | Value |
|---|---|---|---|---|
| `on_off` ★ | `true` / `false` | | `contact` | `"open"` / `"closed"` |
| `brightness` ★ | 0–100 (%) | | `motion`, `occupancy` | `true` / `false` |
| `color_temperature` ★ | kelvin | | `temperature` | °C |
| `lock` ★ | `"secured"`, `"unsecured"`, `"jammed"`, `"unknown"` | | `humidity` | % |
| `target_position` ★ | `"open"` / `"closed"` | | `battery` | % |
| `current_position` | `"open"`, `"closed"`, `"opening"`, `"closing"`, `"stopped"` | | `light_level` | lux |
| `target_temperature` ★ | 10–38 °C | | `co2` | ppm |
| `thermostat_mode` ★ | `"off"`, `"heat"`, `"cool"`, `"auto"` | | `leak`, `smoke` | `true` / `false` |
| `fan_speed` ★ | 0–100 (%) | | `button` | a press |
| `security_system` ★ | `"home"`, `"away"`, `"night"`, `"off"`, `"triggered"` | | `air_quality` | `"excellent"` … `"poor"` |

The full list of more than fifty capabilities is in the
[actions reference](https://github.com/itsjorgec/sereno/blob/main/.claude/skills/sereno-flows/references/actions.md)
(section "Capability slugs").

## Example

Ten minutes after the toilet light goes off and stays off, turn the fan off if it is still on:
[Toilet fan off after the light](../../../.claude/skills/sereno-flows/references/examples/fan-off-after-light.flow.json).

A shorter one, for a temperature that crosses a line:

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "bedroom_too_warm",
    "name": "Bedroom too warm",
    "description": "Notifies once when the bedroom temperature rises past 26 °C.",
    "tags": ["climate"]
  },
  "actions": [
    {
      "slug": "warm",
      "type": "device_event",
      "name": "Bedroom above 26 °C",
      "config": {
        "device_id": "$device.bedroom_sensor",
        "capability": "temperature",
        "condition": "crosses_above",
        "value": 26
      },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "tell_me",
      "type": "notify",
      "name": "Tell me",
      "config": {
        "title": "Bedroom is warm",
        "body": "{{ trigger.device.name }} reads {{ trigger.value_text }}."
      },
      "position": { "x": 550, "y": 200 }
    }
  ],
  "edges": [
    { "from": "warm", "port": "default", "to": "tell_me" }
  ],
  "device_refs": {
    "bedroom_sensor": { "type": "sensor", "capabilities": ["temperature"], "hint": "Bedroom Sensor" }
  },
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

Related: [Schedule](schedule.md), [Webhook](webhook.md), [Templates](../templates.md).
