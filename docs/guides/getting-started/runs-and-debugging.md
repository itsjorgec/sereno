---
title: Runs and debugging
description: See what each run did, test one step, and handle errors.
section: Getting started
order: 3
---

# Runs and debugging

Every time a Flow runs, Sereno records a **run**: which steps ran, what each one received and produced, how long it
took, and the error if one failed. Runs are kept on your Mac; Settings › Advanced sets how long.

## The runs drawer

Open a Flow and press ⌘3 (**Toggle Runs Drawer**), or click **Runs** in the sidebar to see the runs of every Flow in
the home. The drawer has three panes:

- **Runs**: newest first, each with a status (✓ succeeded, ✕ failed, a spinner while running, ⚠ aborted), the
  start time, the trigger and the duration. Filter by status, date or the action types that ran.
- **Steps**: the selected run's steps in graph order, each with a status and duration. Sereno selects the most
  useful one for you: the failed step, else the last one.
- **Event**: the selected step's **Input**, **Output** and **Error** tabs, as a JSON tree. Click a value to copy it;
  click a key to copy its template path, such as `{{ read_fan.value }}`, ready to paste into a later step.

Selecting a run also lights up its path on the canvas: steps that ran stay bright, the others dim, and a failed
step shows its error message under its name.

## Try things without waiting

- **Run Flow** (⌘R, or the toolbar's Run button) runs the whole Flow once with a made-up trigger event. It runs
  even while the Flow is disabled, and its steps really act: a Device Action sets the device, an HTTP Request sends.
- **Re-run with this event**, in the Event pane, starts a new run with the selected run's real trigger event.
- **Test this action** (⌘⇧R, or from a step's right-click menu) runs only the selected step with the input it had
  in the selected run. A sheet says which run's input it uses. The result replaces the Event pane and is not saved
  as part of any run.
- **Run from here** (⌘R on a selected step) starts a run at that step.

## When a step fails

A failed step produces an **error event** instead of its normal output:

```json
{ "error": { "code": "device_unreachable", "message": "Porch Light did not answer", "action": "porch_light_on" } }
```

What happens next is the step's **On error** setting in the inspector:

| On error | What happens |
|---|---|
| Stop (default) | The run ends as failed. |
| Continue | The run carries on down the step's normal output, with the error event in place of the output. |
| Retry | The step runs again, up to a count, with a fixed or growing wait between tries. |

Every action (not the triggers) also has an **error port**, the red dot that appears when you hover the node. Connect
it to a step, such as a Notify, to handle failures inside the Flow; that step reads `{{ <slug>.error.message }}`.

**Timeout** (default 30 seconds) bounds each attempt. Delay ignores it, and Run Command uses the smaller of it and
its script's own limit.

## Common problems

| What you see | Why, and what to do |
|---|---|
| A Flow never runs | Check that it is enabled, that the Mac was awake, and that Sereno was open. |
| `device_unreachable` | The device did not answer. Check it in the Home app; a home hub helps. |
| A sunrise or sunset schedule warns `location_required` | Set a location in Settings › General. |
| A run shows "aborted" after a restart | A run waiting in a Delay does not survive quitting Sereno. |
| A template field shows an unresolved reference | The step it names is not before this one on the path, or the name changed. |
| An Approval run shows "waiting" | It waits for a person to answer; it is not stuck. |

For a look across all Flows, the **Data** section has a built-in **Flow runs** table, and the Dashboards section can
chart it. See [Storing data and dashboards](data-and-dashboards.md).
