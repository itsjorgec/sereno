---
title: Build your first Flow
description: Add a Flow, place a trigger and an action, connect them, and turn the Flow on.
section: Getting started
order: 2
---

# Build your first Flow

This page builds a Flow that shows a notification when the front door opens. It takes about two minutes.

## The window

- The **sidebar** (⌘1) on the left: Dashboards, Flows, Devices, Data, Credentials and Runs, then the list of Flows,
  then Settings and the HomeKit health pill.
- The **canvas** in the middle: the open Flow's steps (nodes) and the connections between them (edges). The narrow
  tray on its left edge lists the action types.
- The **inspector** (⌘2) on the right: the settings of the selected step, or of the Flow when nothing is selected.
- The **runs drawer** (⌘3) at the bottom: past runs of the Flow. See [Runs and debugging](runs-and-debugging.md).

## 1. Add a Flow

Press ⌘N (**Add Flow**). A new Flow named "Untitled Flow" opens on an empty canvas. Click its name in the toolbar
(or double-click it in the sidebar) to rename it, for example "Front door opened".

New Flows start **disabled**: nothing runs until you turn the Flow on in step 5.

## 2. Add a trigger

Every Flow starts with one trigger. Press ⌘K (**Add action…**), type "device", and choose **Device Event**. You can
also drag a type from the tray, or double-click an empty spot on the canvas.

In the inspector:

- **Device**: pick the front door's contact sensor.
- **Capability**: Contact.
- **Condition**: equals, with the value `open`.

The other two triggers are [Schedule](../actions/schedule.md) (a time, an interval, sunrise or sunset) and
[Webhook](../actions/webhook.md) (a local web request).

## 3. Add an action and connect it

Drag from the trigger's output port (the dot on its bottom edge) and release on an empty spot: the palette opens
there and the new step is connected for you. Choose **Notify**.

In the inspector, set **Title** to `Front door` and **Body** to:

```text
{{ trigger.device.name }} opened at {{ trigger.changed_at | format_date: "HH:mm" }}
```

`{{ }}` reads from earlier steps. `trigger` is the event the trigger produced; type `{{` in any field and the
inspector suggests what you can reach. The **Sample event** section at the bottom of the inspector shows the data
the step will see. [Templates](../templates.md) has the whole language.

## 4. Save

Press ⌘S. Sereno also saves on its own a moment after each change. Every save bumps the Flow's version.

## 5. Turn it on

Click the **Flow enabled** switch in the toolbar, or choose Enable from the Flow's menu in the sidebar. The trigger
is registered at once; open the door to see the notification.

If a Flow writes to a lock, a security system or a garage door, turning it on asks for Touch ID or your password
first. See [Security](../security.md#touch-id-for-sensitive-gestures).

To try a Flow without waiting for its trigger, press ⌘R (**Run Flow**). It runs once now with a made-up trigger
event, even while the Flow is disabled, and every step really runs: a Device Action really sets the device.

## The same Flow as a document

Every Flow can be written as a `sereno.flow` JSON document. Copy one, press ⌘V on the Flows list (or on an open
canvas), and Sereno shows an import sheet: what the Flow does, which of your devices to use for each device it names,
and any problems. Imported Flows arrive disabled, in the home you are looking at. File › Export… (⌘⇧E) saves the
open Flow as a file.

This is the Flow from this page:

```json sereno-example
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": {
    "slug": "front_door_opened",
    "name": "Front door opened",
    "description": "Shows a notification when the front door opens.",
    "tags": ["doors"]
  },
  "actions": [
    {
      "slug": "door_opens",
      "type": "device_event",
      "name": "Front door opens",
      "config": {
        "device_id": "$device.front_door",
        "capability": "contact",
        "condition": "equals",
        "value": "open"
      },
      "position": { "x": 550, "y": 60 }
    },
    {
      "slug": "tell_me",
      "type": "notify",
      "name": "Tell me",
      "config": {
        "title": "Front door",
        "body": "{{ trigger.device.name }} opened at {{ trigger.changed_at | format_date: \"HH:mm\" }}"
      },
      "position": { "x": 550, "y": 200 }
    }
  ],
  "edges": [
    { "from": "door_opens", "port": "default", "to": "tell_me" }
  ],
  "device_refs": {
    "front_door": { "type": "sensor", "capabilities": ["contact"], "hint": "Front Door" }
  },
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```

More complete examples:

- [Porch light at sunset](../../../.claude/skills/sereno-flows/references/examples/light-on-at-sunset.flow.json)
- [Toilet fan off after the light](../../../.claude/skills/sereno-flows/references/examples/fan-off-after-light.flow.json)

## Handy keys

| Keys | What they do |
|---|---|
| ⌘K | Command palette: add an action, open a Flow or a device, run a command |
| ⌘F / ⌘⇧F | Find in this Flow / across Flows |
| ⌘D, ⌘C, ⌘V | Duplicate, copy, paste steps |
| ⌫ / ⇧⌫ | Delete a step and reconnect around it / leave the gap |
| ⌘L | Rename the selected step |
| ⇧⌥L | Auto-layout |
| ⌘0 / ⌘⇧0 | Fit to screen / 100% |
| ⌘[ / ⌘] | Back / Forward |
| ? | The full keyboard map |

Next: [Runs and debugging](runs-and-debugging.md).
