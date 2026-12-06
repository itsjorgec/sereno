---
title: Send to Flow
description: Runs another Flow with a payload, waiting for its return or not.
section: Actions
order: 11
---

# Send to Flow

Starts another Flow of the same home and hands it a payload. Use it to share one set of steps between Flows ("the
goodnight routine"), or to split a long Flow into parts.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Flow | `target_flow` | (required) | The other Flow, by its slug. Only Flows in this Flow's home are listed. |
| Payload | `payload` | `{}` | JSON whose strings may be templates. It becomes the other Flow's `trigger`. |
| Wait for result | `mode` | `wait` | `wait`: pause until the other Flow finishes and pass on its return value. `fire_and_forget`: start it and carry on at once. |

In `wait` mode the step's **Timeout** bounds the wait (30 seconds unless you change it).

## The other Flow's return value

The Flow you call decides what it returns: right-click one of its steps and choose **Set as Flow return**; that step
shows "Flow return" under its name. Without one, the return value is the output of the last step that finished.

## Limits

- Calls nest at most 8 deep.
- A Flow that waits on itself fails with `flow_cycle` every time; to start a Flow again from itself, use
  `fire_and_forget`. Cycles between Flows are a warning when you save and a stop when they run.
- A Flow that contains an [Approval](approval.md) should not be called with `wait`: the caller would hold its
  timeout while a person decides. Use `fire_and_forget`, or put the Approval in the caller.

## What it emits

`wait`: the other Flow's return value, as it is. `fire_and_forget`:

```json
{ "run_id": "…" }
```

## Example

A bedside button that hands the work to a shared Flow with the slug `goodnight_routine`, which you build separately:

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "goodnight_button",
    "name": "Goodnight button",
    "description": "A press of the bedside button starts the goodnight routine Flow.",
    "tags": ["routines"]
  },
  "actions": [
    {
      "slug": "pressed",
      "type": "device_event",
      "name": "Bedside button pressed",
      "config": {
        "device_id": "$device.bedside_button",
        "capability": "button",
        "condition": "changed"
      },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "run_goodnight",
      "type": "send_to_flow",
      "name": "Run goodnight routine",
      "config": {
        "target_flow": "goodnight_routine",
        "mode": "fire_and_forget",
        "payload": { "source": "bedside button", "pressed_at": "{{ trigger.changed_at }}" }
      },
      "position": { "x": 550, "y": 200 }
    }
  ],
  "edges": [
    { "from": "pressed", "port": "default", "to": "run_goodnight" }
  ],
  "device_refs": {
    "bedside_button": { "type": "button", "capabilities": ["button"], "hint": "Bedside Button" }
  },
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

Importing it before `goodnight_routine` exists gives the warning `unknown_flow`; it clears once that Flow exists in
the same home. In `goodnight_routine`, `{{ trigger.source }}` reads `"bedside button"`.

Related: [Webhook](webhook.md), [Approval](approval.md).
