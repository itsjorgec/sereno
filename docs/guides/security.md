---
title: Security
description: What stays on your Mac, how secrets are kept, which ports Sereno opens, and what asks for Touch ID.
section: Security
order: 1
---

# Security

Sereno runs on your Mac, controls your home, and keeps its data in one local database. This page says what it
protects and how. The reasons behind each rule are in the linked decision records.

## What leaves your Mac

Nothing, unless a Flow says so. Sereno has no account, no cloud service, no telemetry, no analytics and no sync. Data
goes out only through:

- an [HTTP Request](actions/http-request.md) step, to the address you wrote, with what you put in it;
- an [Approval](actions/approval.md) on a Slack, Discord or Teams channel: the question's text goes to that service;
- a [Run Command](actions/run-command.md) script you approved, which can do whatever you wrote it to do;
- a sign-in you start for an OAuth 2.0 credential, in your browser;
- **Check reachability** in Settings › Approval channels, when you press it;
- a file you export, to the place you choose.

## Secrets

API keys, tokens, passwords and webhook secrets are **credentials**, kept in the macOS Keychain on this Mac only
(they do not sync to iCloud Keychain). Sereno's database holds their names, never their values.
([ADR 0019](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0019-keychain-only-secrets.md))

- A Flow refers to a credential by name: `{{ credentials.weather_key }}`. The value is filled in only when an HTTP
  Request is sent, or when the Webhook trigger checks a caller's secret.
- Run history, the inspector and logs show `•••• (credentials.<name>)`, never the value.
- The secret field in Credentials is write-only: once saved, a value is never shown again.
- A webhook secret Sereno generated is never shown either. The Webhook trigger's **Copy** puts it on this Mac's
  clipboard for 2 minutes (not Universal Clipboard) after Touch ID or your password, every time; **Rotate** replaces
  it and copies the new one. Neither is possible over MCP.
  ([ADR 0047](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0047-webhook-secret-copy-never-reveal.md))
- A credential cannot be deleted while a Flow uses it. Deleting one asks for Touch ID or your password.
- Run Command parameters and Approval text refuse credentials (`credential_misuse`).

## Local listeners

Every listener answers on `127.0.0.1` (this Mac only) unless noted.

| Port | What | Open to your network? |
|---|---|---|
| 8642 | [Webhook](actions/webhook.md) trigger | Only if you choose it |
| 8643 | MCP server for an assistant | Never |
| 8644 | OAuth sign-in redirect, only while a sign-in is in progress | Never |
| 8645 | Approval answers from Slack, Discord or Teams | Never; a tunnel you run forwards to it |

### The webhook server

([ADR 0020](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0020-webhook-trigger-mvp-loopback-default.md))

- It runs only while an enabled Flow has a Webhook trigger, or while you turn it on in **Settings › Webhook server**.
- Every webhook has a secret. A request without the right one, or for a path that does not exist, gets the same `401`
  problem answer whatever the reason, with nothing that says why; a body over 1 MB gets `413`.
- Opening it to your network (`0.0.0.0`) asks for Touch ID or your password and shows a warning: there is no TLS,
  so anyone on the network who learns the secret can call it, and can read requests in transit.

### Approvals

([ADR 0040](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0040-approvals.md))

- The approvals listener answers only on `127.0.0.1:8645`, and only under `/approvals/`. Sereno never binds a public
  address and never installs or runs a tunnel; for chat buttons to reach the Mac, you run Tailscale Funnel or
  Cloudflare Tunnel yourself ([guide](approvals-setup.md)).
- Every request must carry the chat service's signature (an HMAC for Slack, Ed25519 for Discord, a signed token for
  Teams) and a recent timestamp; anything else gets `401` before it is read.
- Each question has a one-time token. An answer is accepted once, from an allowed person, before the wait runs out;
  a replayed click changes nothing.
- Only a person answers. A Flow, a template, an HTTP Request step and the MCP server cannot.
- Signing secrets and bot tokens are credentials in the Keychain.

### MCP

([ADR 0039](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0039-mcp-server-loopback-http.md),
[ADR 0044](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0044-mcp-dashboards-and-aliases.md))

**Settings › MCP** lets an assistant on this Mac (Claude Code or another MCP client) read your Flows, runs, devices
and tables, and draft Flows, dashboards and custom capability names.

- Off by default. Turning it on asks for Touch ID or your password.
- Loopback only, with no network option. Every request needs a bearer token kept in the Keychain; requests from a
  web page (an `Origin` header, or a host name other than `127.0.0.1` / `localhost`) are refused.
- Read and author only. An assistant cannot run, enable, disable or delete a Flow, cannot write to a device, cannot
  read a credential's value, and cannot answer an Approval. A Flow it saves arrives **disabled**, and it cannot
  replace an enabled Flow; you review it on the canvas and turn it on yourself.
- Dashboards: an assistant can create a new dashboard, and can replace only a dashboard it created that you have not
  saved since. Once you change one in the app (its panels, its name or its time range), it is yours and the
  assistant must use a new name. Panel queries run read-only, as yours do.
- Custom capabilities: an assistant can name a characteristic. Its names always arrive with **Writable** off, and it
  cannot change a name that an enabled Flow uses or one you made writable.
- Nothing is deleted over MCP: no Flow, dashboard or custom capability.
- Revealing or copying the token asks for Touch ID. Your MCP client stores the token in its own settings file;
  **Rotate** revokes it.
- The console logs each call's tool name, outcome and duration, never its arguments or results.

## Run Command

([ADR 0042](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0042-run-command.md))

Sereno creates no processes, with one exception: [Run Command](actions/run-command.md).

- It runs only a script file **you** placed in Sereno's scripts folder. Sereno can read that folder but cannot write
  to it, so no Flow, import or assistant can add or change a script.
- You approve each script once, with Touch ID or your password, after reading it. A change of one byte stops it
  until you approve it again.
- No shell: each parameter is one argument, checked against the script's declared type and pattern, never starting
  with `-`, never a credential.
- A script runs as you, outside Sereno's sandbox. Approve only what you have read.

The [Run Command guide](run-command.md) has the details.

## Touch ID for sensitive gestures

([ADR 0038](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0038-touch-id-confirmation.md))

With **Confirm sensitive actions with Touch ID** on (Settings › General › Security; on by default), these ask for
Touch ID or your account password, once each:

- turning on a Flow that writes to a lock, a security system or a garage door, or saving such a write into a Flow
  that is already on;
- opening the webhook server to your network;
- **Export everything** and **Export diagnostics**;
- deleting a credential;
- turning this setting off.

Copying or rotating a generated webhook secret, and approving a Run Command script, ask every time, whatever this
setting says.

Cancel means nothing happens. Runs never ask: a Flow that is already on keeps running with nobody at the Mac.

## Imports and exports

- **Imported, pasted and MCP-saved Flows arrive disabled**, in the home you are looking at. The import sheet shows
  what the Flow does, which devices it will use, the credentials it needs and the web hosts it calls.
- **Export…** of a Flow carries credential names and device references, never values or device ids.
- **Export everything** saves a `sereno.backup` file with your Flows, dashboards, settings and tables, and the
  names and kinds of your credentials, never their values. Run history is not included.
- **Export diagnostics** saves a `sereno.diagnostics` file for troubleshooting. It includes device names and rooms
  and recent run summaries, so read it before you share it. Home names appear only as a count.
- Every exported document goes through a redactor that masks anything shaped like a token (`Bearer …`, long hex or
  base64 runs, webhook secrets).

## Reporting a problem

See [SECURITY.md](https://github.com/itsjorgec/sereno/blob/main/SECURITY.md) for how to report a vulnerability.
