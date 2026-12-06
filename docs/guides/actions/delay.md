---
title: Delay
description: Waits before continuing. Does not survive an app restart.
section: Actions
order: 8
---

# Delay

Pauses the run for a while, or until a moment, then carries on.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Duration | `duration` | one of the two | How long to wait: `"30s"`, `"5m"`, `"2h"`, `"1h30m"`, a number of seconds, or a template. |
| Until | `until` | one of the two | Wait until this moment: an ISO-8601 time such as `"2026-12-06T18:30:00Z"`, or a template. |

Set one of the two, not both. A Delay ignores the step **Timeout**: its own duration is its limit.

> [!WARNING]
> A Delay does not survive quitting Sereno or restarting the Mac. A run waiting in a Delay at that moment is marked
> aborted and does not continue. For long waits, prefer a [Schedule](schedule.md), or a
> [Device Event](device-event.md) with **Held for**.

## What it emits

```json
{ "delayed_ms": 300000, "resumed_at": "2026-12-06T21:05:00Z" }
```

## When not to use a Delay

"Do something when the light has been off for ten minutes" is a Device Event with **Held for** `10m`, not a trigger
followed by a Delay and a re-check. Held for cancels itself when the light comes back on, and runs once per real
ten-minute stretch.

## Example

Turn the hallway light on with motion, and off again five minutes later:

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "hallway_motion_light",
    "name": "Hallway light on motion",
    "description": "Turns the hallway light on when motion starts and off five minutes later.",
    "tags": ["lights"]
  },
  "actions": [
    {
      "slug": "motion",
      "type": "device_event",
      "name": "Motion in the hallway",
      "config": {
        "device_id": "$device.hallway_motion",
        "capability": "motion",
        "condition": "equals",
        "value": true
      },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "light_on",
      "type": "device_action",
      "name": "Hallway light on",
      "config": {
        "mode": "set",
        "device_id": "$device.hallway_light",
        "capability": "on_off",
        "value": true
      },
      "position": { "x": 550, "y": 200 }
    },
    {
      "slug": "wait",
      "type": "delay",
      "name": "Wait 5 minutes",
      "config": { "duration": "5m" },
      "position": { "x": 550, "y": 340 }
    },
    {
      "slug": "light_off",
      "type": "device_action",
      "name": "Hallway light off",
      "config": {
        "mode": "set",
        "device_id": "$device.hallway_light",
        "capability": "on_off",
        "value": false
      },
      "position": { "x": 550, "y": 480 }
    }
  ],
  "edges": [
    { "from": "motion", "port": "default", "to": "light_on" },
    { "from": "light_on", "port": "default", "to": "wait" },
    { "from": "wait", "port": "default", "to": "light_off" }
  ],
  "device_refs": {
    "hallway_motion": { "type": "sensor", "capabilities": ["motion"], "hint": "Hallway Motion" },
    "hallway_light": { "type": "light", "capabilities": ["on_off"], "hint": "Hallway Light" }
  },
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

Each motion starts its own run, so motion every minute turns the light off five minutes after the first motion, not
the last. To keep the light on while there is movement, trigger on motion **equals** `false` with **Held for** `5m`
and turn the light off from that Flow instead.

Related: [Schedule](schedule.md), [Device Event](device-event.md).
