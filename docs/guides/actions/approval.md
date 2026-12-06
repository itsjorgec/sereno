---
title: Approval
description: Pauses the Run until a person approves or denies, or the wait runs out.
section: Actions
order: 12
---

# Approval

Asks a person a yes-or-no question and waits for the answer. The run continues down the **approved** port or the
**denied** port. Use it before a step you do not want to happen unattended: unlocking a door at night, turning on a
heater while you are away.

The question goes to an **approval channel**: this Mac's notifications (always there, named `mac`), or a Slack,
Discord or Microsoft Teams channel you set up in **Settings › Approval channels**. The
[Approval channels guide](../approvals-setup.md) walks through each one.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Channel | `channel` | `mac` | Which approval channel asks. |
| Title | `title` | title or body | The question's first line. May be a template. |
| Body | `body` | title or body | The question's text. May be a template. |
| Wait for | `timeout` | `10m` | How long to wait for an answer, from `30s` to `7d`. |
| If no answer | `on_timeout` | `denied` | Which port the run takes when nobody answers in time. |
| Who can answer | `responders` | the channel's list | User ids on Slack, Discord or Teams allowed to answer. Not used on `mac`. |
| Buttons | `labels` | Approve / Deny | The two button titles, at most 24 characters each. |

While it waits, the run shows as **waiting** in the runs drawer. The waiting run stays waiting across an app restart.

## What the person sees

Only the rendered title, body and button labels, the Flow's name and "Sereno". Name things the way a person would:
`{{ trigger.device.name }}`, not a device id or a table name. Sereno refuses a credential in this text. Long text is
cut at 2,000 characters.

What you put in the title and body leaves your Mac when the channel is Slack, Discord or Teams; that is the Flow
deciding to send it. On `mac`, nothing leaves.

## Who can answer, and how

- An answer counts once, from an allowed person, before the wait runs out. A second click, or a replayed request,
  changes nothing.
- On a chat channel, the click reaches your Mac through a tunnel you run (Tailscale Funnel or Cloudflare Tunnel) to
  Sereno's approvals listener on `127.0.0.1:8645`. Every request must carry the chat service's signature.
- A Flow, a template, an HTTP Request step or an assistant connected over MCP can never answer an Approval.

See [Security](../security.md#approvals).

## What it emits

On either port:

```json
{ "decision": "approved", "decided_by": { "channel": "mac", "id": null, "name": "This Mac" },
  "decided_at": "2026-12-06T22:41:07Z", "waited_ms": 48210, "comment": null, "channel": "mac" }
```

`decision` is `approved`, `denied` or `timed_out`; `decided_by` is `null` after a timeout. Read it as
`{{ <slug>.decision }}`.

## Example

When the porch light comes on, turn it straight back off and ask on this Mac "Was that you?"; Approve turns it on
again:
[Porch light needs approval](../../../.claude/skills/sereno-flows/references/examples/light-needs-approval.flow.json).

Related: [Notify](notify.md), [Approval channels](../approvals-setup.md), [Security](../security.md).
