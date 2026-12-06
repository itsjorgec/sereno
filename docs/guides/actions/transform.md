---
title: Transform
description: Builds a new JSON event from upstream data.
section: Actions
order: 7
---

# Transform

Builds a new event out of earlier ones: pick a few fields from a long API response, compute a value, or shape data
for a later Store or HTTP Request. There is no scripting language; you combine values with
[templates](../templates.md) and their filters (`map`, `filter`, `sum`, `round`, `format_date`…).

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Output | `mode` | `build` | `build`, `extract` or `pick`. |
| Template | `template` | (required) | `build`: any JSON whose strings may be templates. |
| Expression | `template` | (required) | `extract`: one `"{{ expression }}"`; the output is its value. |
| Paths | `template` | (required) | `pick`: a list of paths such as `"fetch_weather.body.current"`; each is copied into the output. |

In `build`, a string that is exactly one `{{ }}` keeps the value's type: `"{{ trigger.value }}"` stays a number, a
list stays a list. A string with other text around the braces becomes text.

## What it emits

The JSON it built. With `build` and this template:

```json
{ "room": "{{ trigger.device.room }}", "warm": "{{ trigger.value > 25 }}", "reading": "{{ trigger.value | round: 1 }}" }
```

the output is `{ "room": "Bedroom", "warm": true, "reading": 26.4 }`, and a later step reads
`{{ <slug>.reading }}`.

## Example

A Schedule reads every humidity sensor, a Transform works out the average and the most humid room, and a Notify
reports it:
[Daily humidity summary](../../../.claude/skills/sereno-flows/references/examples/daily-humidity-summary.flow.json).

A smaller one, turning a webhook's body into a clean record:

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "log_shortcut_event",
    "name": "Log a Shortcut event",
    "description": "A Shortcut posts a mood and a note; the Flow keeps the two fields with a timestamp.",
    "tags": ["webhook", "data"]
  },
  "actions": [
    {
      "slug": "from_shortcut",
      "type": "webhook",
      "name": "From a Shortcut",
      "config": { "path": "journal", "methods": ["POST"], "respond_with": "202 immediately" },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "clean",
      "type": "transform",
      "name": "Keep two fields",
      "config": {
        "mode": "build",
        "template": {
          "mood": "{{ trigger.body.mood | default: 'unknown' | lower }}",
          "note": "{{ trigger.body.note | default: '' | trim }}",
          "at": "{{ trigger.received_at }}"
        }
      },
      "position": { "x": 550, "y": 200 }
    },
    {
      "slug": "save",
      "type": "store",
      "name": "Save to journal",
      "config": { "table": "journal", "row": "{{ clean }}" },
      "position": { "x": 550, "y": 340 }
    }
  ],
  "edges": [
    { "from": "from_shortcut", "port": "default", "to": "clean" },
    { "from": "clean", "port": "default", "to": "save" }
  ],
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

The webhook has no Secret set, so Sereno generates one in Credentials the first time the Flow is turned on.

Related: [Templates](../templates.md), [Store](store.md), [Condition](condition.md).
