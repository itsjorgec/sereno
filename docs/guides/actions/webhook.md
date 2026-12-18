---
title: Webhook
description: Starts a Run when an HTTP request hits a local URL.
section: Actions
order: 3
---

# Webhook

A trigger. It starts a run when something on your Mac (a Shortcut, a script, another app) sends an HTTP request to
`http://127.0.0.1:8642/hooks/<path>`.

## Settings

| Field | Config key | Default | What it does |
|---|---|---|---|
| Path | `path` | (required) | The part after `/hooks/`. Letters, digits and `- _ . ~ /`. |
| Methods | `methods` | `["POST"]` | Which of `GET`, `POST`, `PUT`, `PATCH`, `DELETE`, `HEAD` it accepts. |
| Secret | `secret` | generated | The **name** of a credential holding the shared secret. Leave it empty and Sereno creates one in Credentials, named `webhook.<flow>.<trigger>`, when the trigger is first registered. |

With Secret empty, the inspector shows the generated secret as `•••••••` with **Copy** and **Rotate**. The value is
never shown. Copy asks for Touch ID or your password every time, then puts the secret on the clipboard of this Mac
only (not your other devices) for 2 minutes, so you can paste it into the sender, such as a UniFi console. Rotate
asks you to confirm, then Touch ID, then makes a new secret and copies it: the old one stops working at once, so
update every sender. A Secret that names a credential you created has neither button; manage it in Credentials.
([ADR 0047](https://github.com/itsjorgec/sereno/blob/main/docs/adr/0047-webhook-secret-copy-never-reveal.md))
| Respond | `respond_with` | `202 immediately` | `202 immediately`, or `wait for flow result`: answer with the Flow's return value, or time out after 30 seconds. |

Every request must carry the secret, as the `X-Sereno-Secret` header or a `?secret=` query parameter:

```sh
curl -X POST http://127.0.0.1:8642/hooks/movie-night \
  -H "X-Sereno-Secret: <the secret>" \
  -H "Content-Type: application/json" \
  -d '{"scene": "movie"}'
```

A missing or wrong secret, and a path that does not exist, all get the same `401`, byte for byte, so a caller cannot
probe which paths exist. A body over 1 MB gets `413`. Every error answer is a short JSON problem document
(`Content-Type: application/problem+json`), such as `{"status":401,"title":"Unauthorized","type":"about:blank"}`.
Only after a correct secret does it add a `detail`, for a body that is not valid JSON (`400`), a run that could not
start or failed (`500`) and a wait that ran out (`504`). Successful answers are unchanged: `202 {"run_id": …}`, or
the Flow's result as `200`.

## The server

**Settings › Webhook server** holds the port (8642 by default), the base URL with a copy button, and the bind
address. By default the server answers only on this Mac (`127.0.0.1`). Opening it to your network (`0.0.0.0`) asks
for Touch ID or your password and shows a warning: there is no TLS, and the shared secret is the only protection.
See [Security](../security.md#the-webhook-server).

A path belongs to one Flow across all your homes; a second Flow using the same path is an error.

## What it emits

```json
{
  "method": "POST",
  "path": "movie-night",
  "headers": { "content-type": "application/json" },
  "query": {},
  "body": { "scene": "movie" },
  "received_at": "2026-12-06T20:15:02Z"
}
```

`body` is parsed when the request is JSON, else it is a string. Later steps read `{{ trigger.body.scene }}`.

To answer the caller with data, set **Respond** to `wait for flow result` and mark the step whose output to send
with **Set as Flow return** in its right-click menu.

## Example

[Movie night scene](../../../.claude/skills/sereno-flows/references/examples/webhook-movie-scene.flow.json): a POST
dims the living room lamp and turns the TV backlight on. Create the credential named in its Secret first.

Related: [HTTP Request](http-request.md), [Send to Flow](send-to-flow.md), [Security](../security.md).
