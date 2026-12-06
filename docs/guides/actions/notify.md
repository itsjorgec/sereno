---
title: Notify
description: Sends a local macOS notification.
section: Actions
order: 10
---

# Notify

Shows a notification on this Mac. Nothing is sent anywhere else: the notification is local, through macOS.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Title | `title` | title or body | The first line. May be a template. |
| Body | `body` | title or body | The text. May be a template. |
| Sound | `sound` | `default` | `default`, `none`, or a system sound such as `Glass`, `Ping` or `Submarine`. |
| Buttons | `actions` | none | Button labels to show on the notification. Clicking one does nothing yet. |
| Channel | `channel` | `macos` | The only channel. |

Set a title, a body, or both. macOS must allow Sereno's notifications: **Settings › Notifications** shows the
permission and sends a test notification. If notifications are turned off for Sereno in System Settings, the step
fails with `notifications_denied`.

To ask a question and wait for the answer, use [Approval](approval.md), not Notify's buttons.

## What it emits

```json
{ "channel": "macos", "delivered": true, "notification_id": "…" }
```

## Example

[Build your first Flow](../getting-started/your-first-flow.md) ends with a Notify. Another, which reports a step
that failed: connect any action's red error port to a Notify like this one.

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "porch_light_with_alert",
    "name": "Porch light at sunset, with an alert",
    "description": "Turns the porch light on at sunset and notifies if the light does not respond.",
    "tags": ["lights"]
  },
  "actions": [
    {
      "slug": "at_sunset",
      "type": "schedule",
      "name": "At sunset",
      "config": { "mode": "sunset" },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "porch_light_on",
      "type": "device_action",
      "name": "Porch light on",
      "config": {
        "mode": "set",
        "device_id": "$device.porch_light",
        "capability": "on_off",
        "value": true
      },
      "position": { "x": 550, "y": 200 }
    },
    {
      "slug": "tell_me",
      "type": "notify",
      "name": "Tell me it failed",
      "config": {
        "title": "Porch light did not turn on",
        "body": "{{ porch_light_on.error.message }}",
        "sound": "Glass"
      },
      "position": { "x": 800, "y": 340 }
    }
  ],
  "edges": [
    { "from": "at_sunset", "port": "default", "to": "porch_light_on" },
    { "from": "porch_light_on", "port": "error", "to": "tell_me" }
  ],
  "device_refs": {
    "porch_light": { "type": "light", "capabilities": ["on_off"], "hint": "Porch Light" }
  },
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

Related: [Approval](approval.md), [Runs and debugging](../getting-started/runs-and-debugging.md).
