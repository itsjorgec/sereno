---
title: Condition
description: Evaluates rules and routes to the true or false port.
section: Actions
order: 6
---

# Condition

Checks one or more rules and sends the run down its **true** port or its **false** port. Connect the steps for each
case to the matching port; a port with nothing connected ends that branch.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Passes when | `match` | `all` | `all` rules must pass, or `any` one is enough. |
| Rules | `rules` | (at least one) | Each rule is a left side, an operator and (for most operators) a right side. |

Each side is a template such as `{{ trigger.value }}` or a literal. A bare `true`, `false`, `null` or number is typed
(`26` is a number); quote text to keep it text (`"open"`).

| Operator | Passes when |
|---|---|
| `==`, `!=` | the sides are equal / not equal |
| `>`, `>=`, `<`, `<=` | the left number compares so with the right |
| `contains`, `starts_with`, `ends_with` | the left text (or list, for `contains`) holds the right |
| `matches_regex` | the left text matches the regular expression on the right |
| `in` | the left value is one of the items of the right list |
| `is_null`, `is_not_null` | the left side is (not) `null`; no right side |

A rule that names a step that did not run on this path reads `null`.

## What it emits

```json
{ "result": true, "rules": [ { "left_value": "open", "right_value": "open", "passed": true } ] }
```

The event goes out of whichever port matches `result`. Later steps can read `{{ <slug>.result }}`.

## Example

When the front door opens and nobody is home, notify. The rule reads a device with a
[Device Action](device-action.md) `get` first:
[Front door opened while away](../../../.claude/skills/sereno-flows/references/examples/door-opened-while-away.flow.json).

A Condition that checks the trigger alone:

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "garage_left_open",
    "name": "Garage left open at night",
    "description": "When the garage door opens, notifies only if it is late evening or night.",
    "tags": ["doors"]
  },
  "actions": [
    {
      "slug": "garage_opens",
      "type": "device_event",
      "name": "Garage door opens",
      "config": {
        "device_id": "$device.garage_door",
        "capability": "current_position",
        "condition": "equals",
        "value": "open"
      },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "is_night",
      "type": "condition",
      "name": "Is it night?",
      "config": {
        "match": "any",
        "rules": [
          { "left": "{{ now | format_date: \"H\" | to_number }}", "operator": ">=", "right": "22" },
          { "left": "{{ now | format_date: \"H\" | to_number }}", "operator": "<", "right": "6" }
        ]
      },
      "position": { "x": 550, "y": 200 }
    },
    {
      "slug": "tell_me",
      "type": "notify",
      "name": "Tell me",
      "config": {
        "title": "Garage door opened",
        "body": "{{ trigger.device.name }} opened at {{ now | format_date: \"HH:mm\" }}."
      },
      "position": { "x": 380, "y": 340 }
    }
  ],
  "edges": [
    { "from": "garage_opens", "port": "default", "to": "is_night" },
    { "from": "is_night", "port": "true", "to": "tell_me" }
  ],
  "device_refs": {
    "garage_door": { "type": "garage_door", "capabilities": ["current_position"], "hint": "Garage Door" }
  },
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

Related: [Templates](../templates.md), [Transform](transform.md).
