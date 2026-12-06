---
title: Start here
description: What Sereno is, what it never does, and where to go next.
section: Getting started
order: 0
---

# Start here

Sereno is a Mac app that runs automations over your HomeKit devices. An automation is a **Flow**: a small graph of
steps you draw on a canvas. A trigger starts it (a device changes, a time arrives, a local web request comes in), and
each step after that does one thing: reads or sets a device, calls a web address, checks a rule, waits, saves a row,
shows a notification, asks someone to approve, or runs a script you wrote.

Everything lives on your Mac, in one local database. Sereno has no account, no cloud service and no server of its
own.

## The words you will see

| Word | Meaning |
|---|---|
| Flow | One automation: a trigger and the steps it leads to. Each Flow belongs to one HomeKit home. |
| Action | One step in a Flow. There are thirteen types: three triggers and ten actions. |
| Event | The JSON an action produces when it finishes. The next steps read it. |
| Template | Text with `{{ }}` that reads values from earlier events, like `{{ trigger.device.name }}`. |
| Run | One time a Flow ran, with every step's input, output and timing. |
| Credential | A named secret (an API key, a token) kept in the macOS Keychain. Flows use it by name. |

## What Sereno never does

- **Nothing leaves your Mac unless a Flow says so.** Sereno sends data out only when one of your Flows has a step
  that does it: an HTTP Request, an Approval sent to a chat app, a script you approved. There is no telemetry and no
  analytics.
- **It never shows, logs or exports a secret.** Credentials live in the Keychain and are referenced by name.
- **It never opens a port to your network on its own.** Its local listeners answer only on this Mac (`127.0.0.1`);
  the webhook server can be opened to your network only if you turn that on.
- **It never pairs or removes accessories.** You add devices in Apple's Home app; Sereno reads and controls them.
- **It never runs a program you did not place and approve.** Run Command runs only a script you put in Sereno's
  scripts folder and approved with Touch ID or your password.
- **It never turns on a Flow for you.** New, pasted and imported Flows start disabled; you switch them on.

The full list is on the [Security](security.md) page.

## Where to go next

1. [Connect your Home and devices](getting-started/connect-your-home.md): HomeKit access, the Devices section,
   keeping the Mac awake.
2. [Build your first Flow](getting-started/your-first-flow.md): the canvas, the inspector, turning a Flow on.
3. [Runs and debugging](getting-started/runs-and-debugging.md): what happened on each run, and why a step failed.
4. [Storing data and dashboards](getting-started/data-and-dashboards.md): tables, queries and charts.

Reference:

- The thirteen actions, one page each, starting with [Device Event](actions/device-event.md).
- [Templates](templates.md): the `{{ }}` language and its filters.
- How-tos: [Run Command](run-command.md), [Approval channels](approvals-setup.md),
  [Gmail with a Google sign-in](google-oauth.md).
