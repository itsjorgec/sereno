---
title: Schedule
description: Starts a Run on a cron, interval, daily time, or solar event.
section: Actions
order: 2
---

# Schedule

A trigger. It starts a run at a time of day, every few minutes, on a cron pattern, or around sunrise or sunset.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Repeat | `mode` | `daily_at` | `daily_at`, `interval`, `cron`, `sunrise` or `sunset`. |
| Time | `expression` | | For `daily_at`: `"HH:mm"`, 24-hour, such as `"07:30"`. |
| Every | `expression` | | For `interval`: `"30s"`, `"5m"`, `"2h"`, `"1h30m"` or a number of seconds; at least 5 seconds. |
| Cron expression | `expression` | | For `cron`: five fields, minute hour day month weekday, such as `"0 7 * * 1-5"` (7:00 on weekdays). No seconds field and no `@daily`-style shortcuts. |
| Offset | `offset_minutes` | `0` | For `sunrise` and `sunset`: minutes after (or before, when negative). |
| Days | `days_of_week` | every day | Any of `"mon"` … `"sun"`. |
| Time zone | `timezone` | the Mac's | An IANA name such as `"Europe/Madrid"`. |
| Catch up | `catch_up` | `false` | After the Mac wakes or Sereno restarts, run the one most recent missed time. |

Notes:

- Sunrise and sunset need a location in **Settings › General**; without one, the inspector warns
  `location_required`. With more than one home, Settings › General can set sunrise and sunset per home.
- A schedule fires only while the Mac is awake and Sereno is open. Without **Catch up**, times missed while the Mac
  slept are skipped.

## What it emits

```json
{ "scheduled_for": "2026-12-06T07:00:00Z", "fired_at": "2026-12-06T07:00:00Z", "mode": "daily_at" }
```

Later steps read it as `trigger`, for example `{{ trigger.fired_at | format_date }}`.

## Example

[Porch light at sunset](../../../.claude/skills/sereno-flows/references/examples/light-on-at-sunset.flow.json)
turns a light on 15 minutes after sunset. A weekday morning reminder:

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "weekday_morning_reminder",
    "name": "Weekday morning reminder",
    "description": "A notification at 7:30 on weekdays.",
    "tags": ["reminders"]
  },
  "actions": [
    {
      "slug": "weekdays_730",
      "type": "schedule",
      "name": "Weekdays at 7:30",
      "config": {
        "mode": "daily_at",
        "expression": "07:30",
        "days_of_week": ["mon", "tue", "wed", "thu", "fri"]
      },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "remind",
      "type": "notify",
      "name": "Remind me",
      "config": {
        "title": "Good morning",
        "body": "Take the bins out on your way."
      },
      "position": { "x": 550, "y": 200 }
    }
  ],
  "edges": [
    { "from": "weekdays_730", "port": "default", "to": "remind" }
  ],
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

Related: [Device Event](device-event.md), [Webhook](webhook.md), [Delay](delay.md).
