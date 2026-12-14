# 0046. Webhook test listener: see test requests in the trigger's inspector, run nothing

- Status: Proposed
- Date: 2026-12-14
- Deciders: Jorge Castro (owner), Claude Opus 5.5
- PRD: §5.4 (listeners), §5.5 (secrets), §7.1 T3, §11.6 (inspector, sample events); ADR 0017, 0019, 0020, 0026 §3
  and "Hardening (2026-11-15)", 0027 §3, 0029, 0038, 0039, 0041; D-13, D-45, D-129, D-133, D-137;
  `mockups/13-webhook-listen.html`; D-180

## Context

### 1. The owner's request (Jorge, 2026-12-14)

He is wiring UniFi alarm webhooks into a Webhook trigger and wants to send test webhooks and see the headers and
JSON arrive, as the Runs drawer shows a run, without creating runs. He agreed to the direction this ADR records: a
**Listen** button on the Webhook trigger's inspector, about ten minutes long, a live list of requests with Sereno's
answer to each, a detail view in the Runs JSON viewer, "Use as sample event", rejected requests listed with their
true reason, captures in memory only with credentials masked, LAN binding unchanged, and no new action type.

### 2. What the code does today (checked 2026-12-14)

- `WebhookServer` (`Packages/FlowServices/Sources/FlowServices/Webhook/WebhookServer.swift`) is one actor with one
  `NWListener`, `routes: [String: WebhookRegistration]` keyed by path. `AppRuntime+Triggers.registerTrigger` registers
  a Webhook trigger only for an **enabled** Flow; the listener starts on the first registration and stops on the last
  removal unless `alwaysOn`. A disabled Flow's path answers like any unknown path.
- `WebhookServer+Connection.respond(to:on:loopback:)` checks the secret first (`authenticate`, constant time, one
  store lookup even for an unknown path), so a missing secret, a wrong secret and an unknown path are the same empty
  `401`; only then a wrong method is `405`. A JSON body that does not parse is `400`. `serve(_:)` answers `429` to a
  LAN caller over `rateLimitPerMinute` (60). `HTTPRequestParser` rejects a body over `maxBodyBytes` (1 MB) with `413`,
  a header block over 16 KB or 100 fields with `431`, and anything malformed with `400`, before routing: its
  `.failed(HTTPStatus)` carries no path. Every exit goes through `answer(...)`, which logs method, path, status and
  `loopback` only.
- `WebhookEvent.event(for:query:receivedAt:)` builds the T3 event and drops the `x-sereno-secret` header and the
  `secret` query key. Nothing else is masked: an `Authorization` header reaches the Run's stored event as sent.
- The inspector's SAMPLE EVENT (D-13, `SampleEventTree`) shows `InspectorSamples.sampleEvent(of:)`, built from the
  newest run's executions (`InspectorData.loadSamples`); the trigger's sample is its output under its slug. Template
  autocomplete reads the same `samples`. Nothing stores a sample apart from runs.
- A generated secret (`webhook.<flow>.<trigger>`) is never shown or copied anywhere (ADR 0019). A caller that must
  send it has to use a credential the user created with a value they know.
- `WebhookForm.baseURL(lanHost:)` (`Settings/ServerForms.swift`) gives `http://127.0.0.1:<port>/hooks/` on loopback
  and `http://<host name>:<port>/hooks/` on the LAN.

So today the only way to see what a sender posts is to enable the Flow, let it run, and read the run, which does
whatever the Flow does (for an alarm Flow, the thing the owner does not want while testing); a request that is
refused leaves nothing to read at all, by design.

## Decision

A **test listener** per Webhook trigger, started from its inspector, that captures requests to that trigger's path
for ten minutes, in memory, and shows each one with the answer Sereno gave and the true reason for a refusal. For a
Flow that is not enabled, a captured request runs nothing. The network stays as Settings left it.

### 1. Where it lives

- **FlowServices:** a new actor `WebhookTestListener` (`Webhook/WebhookTestListener.swift`), one per runtime, held in
  `RuntimeSystem` beside `webhook`. It owns the sessions (at most one per path), their captures (a ring of the last
  **20** per session) and each session's `AsyncStream<WebhookCaptureUpdate>` (`bufferingNewest(20)`). Values:
  `WebhookCapture` (id, `receivedAt`, method, path, remote address and `isLoopback`, body size, the status sent, a
  `WebhookCaptureVerdict`, masked headers, masked query, the body as the T3 event would hold it, the masked T3 event
  when the request got that far, the run id when one started) and `WebhookCaptureVerdict` (below).
- **WebhookServer** gains a tap, not a second listener: a lock-protected `Set<String>` of watched paths (the
  `configurationLock` precedent, so a connection checks it without hopping onto the actor) and one call at each exit
  of `respond(to:on:loopback:)` and `serve(_:)` that hands the request and its verdict to the listener when the path
  is watched. Requests to unwatched paths cost one set lookup. `HTTPRequestParser`'s failure carries the request line
  when it was read, so a `413` or `431` to a watched path is captured with its headers (no body: it was never read).
- **Runtime seam (ADR 0027 §3):** `AppRuntime.startWebhookListening(flowID:action:flowSlug:)` takes the trigger
  **as the open document holds it** (saved or not) and returns a `WebhookListenSession` (id, path, the methods and
  secret name in force, `expiresAt`, whether the server binds loopback only, a refusal if any);
  `webhookCaptures(session:)` returns the stream; `updateWebhookListening(session:action:)` re-arms after an edit of
  Path, Methods or Secret, keeping the list; `stopWebhookListening(session:)` ends it. No other caller.
- **FlowUI:** `WebhookListenModel` (`@MainActor @Observable`, `Inspector/WebhookListen*.swift`), one per open Flow in
  `InspectorViewState`'s lifetime (never saved), drives the D-180 section. The capture detail reuses `JSONViewer`,
  the Runs drawer's tree.

### 2. A disabled or unsaved Flow: a test route

The listener registers a **test route** in `WebhookServer`, kept apart from `routes`: path, methods and credential
name from the document's current config. The credential is resolved exactly as `register` does (a generated
`webhook.<flow>.<trigger>` is created if missing, so the secret a sender is given before enabling is the one the Flow
will use). A request to a test route goes through the same checks in the same order; one that passes is captured and
answered **`200 {"captured": true}`** whatever `respond_with` says (there is no result to wait for), and no
`WebhookFire` is made, so no run, no `onCredentialUsed`, no `last_used` change. The server starts for a test route if
it is down and stops when the last test route and the last real route are gone (unless `alwaysOn`), binding as
Settings says.

### 3. Collisions and enabling while listening

- **The same trigger is registered (its Flow is enabled):** no test route. The listener only watches; each request
  runs the Flow as it does today and the capture shows "Ran" with an "Open run" link. Listening never changes what a
  live trigger does: dropping a real alarm because someone is watching would be worse than a test run. The section
  says so before and during listening (D-180).
- **Another trigger owns the path** (an enabled Flow, or another Flow's test route): Listen refuses with that Flow's
  name; nothing is armed.
- **The Flow is enabled while listening:** the real registration replaces the test route on the same path and the
  session goes on as a watcher (the notice changes). Disabled while listening: the test route returns.
- **Another Flow is enabled with this path while listening:** its registration wins; the session stops with
  "Stopped: “<Flow>” was turned on and uses /hooks/<path>."
- **Edits:** a change to Path, Methods or Secret re-arms within the same session; a Path that collides stops it with
  the refusal text. The list is kept.

### 4. The true reason, locally only

What the caller receives does not change: an unknown path, a missing secret and a wrong secret stay the same empty
`401` after the same work (ADR 0020, ADR 0026 hardening row 3). The verdict is computed after the answer is decided
and is seen only by the local listener. `WebhookCaptureVerdict`: `captured` (200, test route), `ran(runID)`
(202, 200 or 504 as today), `runFailed` (500), `noSecret`, `wrongSecret` (401 both), `wrongMethod(allowed)` (405),
`invalidJSON` (400), `tooLarge` (413), `headersTooLarge` (431), `malformed` (400, 501), `rateLimited` (429),
`secretStoreFailed` (500). Requests to **other** paths that no trigger owns are not captured; while listening the
section shows only their count and the last such path ("2 requests to /hooks/unifi_alarm, which nothing uses"), the
most common wiring mistake. Connections refused for `maxConnections` are never read and are not seen.

### 5. Limits and lifetime

- Ten minutes from Listen; "Listen 10 more minutes" restarts the clock. Twenty captures per session, oldest dropped;
  bodies up to the server's own 1 MB cap, so a session holds at most about 21 MB.
- A session ends at the deadline, on Stop, when its Flow closes (tab, window, Flows list delete, home switch that
  closes it), when the trigger is deleted, on quit, and on a runtime restart. Selecting another node or hiding the
  inspector does not end it; the trigger's node footer says "Listening · 8 min left" (the Approval waiting footer's
  look). Captures stay listed after a stop until the Flow closes, the user clears them, or Listen starts again.

### 6. Security

| Threat | Mitigation |
|---|---|
| Captures leak to disk | Memory only: never SQLite, the run log, backups, exports, diagnostics (not even a count), `os_log`, the pasteboard except the user's own Copy, or MCP. Released on stop of the Flow's lifetime above. |
| Credentials shown on screen | Masked before a capture leaves the actor: `authorization` and `proxy-authorization` (scheme kept: "Bearer •••"), `cookie`, `set-cookie`, `x-sereno-secret`, the `secret` query key, any header whose name contains `token`, `secret`, `password` or `api-key`, and any header, query or body string containing the value of a stored credential (values loaded once at Listen, held only for the session, ignored when shorter than 8 characters). `SecretRedactor`'s pattern masking is **not** applied to bodies: alarm and device ids are long hex and would vanish. |
| Listening opens the Mac | It never changes the bind address or port. A disabled Flow's path answers only with its secret, only for the session, and only as `200` with nothing run. On loopback the section warns that LAN devices cannot reach it and links Settings › Webhook server (whose LAN switch keeps its D-133 Touch ID). |
| Probing paths from outside | The wire is unchanged (§4); the true reason exists only in this Mac's UI. |
| Prompt injection through captured text | Not exposed to MCP (§7). Rendered as data in the JSON viewer only. |
| Memory exhaustion from a LAN flood | 20 captures, the existing 1 MB, 16 KB header, 32-connection and 60-per-minute caps. |

Logging: `listen started`, `listen stopped (<reason>)` and the capture count, `.public`; no path, address, header or
body beyond the request line `answer(...)` already logs.

### 7. MCP: none

No tool lists or reads captures. They are bodies from other devices on the network, the textbook route for text
that addresses an assistant, and they exist for a person at the inspector. ADR 0039's tools read what the store
holds; captures are deliberately not in it. A future `get_webhook_capture` would need its own ADR.

### 8. Use as sample event

"Use as sample event" puts the selected capture's masked T3 event (`method`, `path`, `headers`, `query`, `body`,
`received_at`, with `path` as configured) into `InspectorData.samples` under the trigger's slug, overriding the
newest run's trigger output **for the open Flow only, in memory**. SAMPLE EVENT, autocomplete downstream and
"Test this action" on later steps (D-45) then read it. The section header says where it came from, with a way back
to the last run (D-180). Only a request that reached the event stage (`captured`, `ran`) offers it; for a rejected
one with a readable JSON body the button reads "Use body as sample event" and builds the event around the body.

### 9. Not a new action, not a document change

Nothing is added to the Flow document, the thirteen action types, `WebhookConfig`, the `sereno.flow` format or the
`sereno-flows` skill. The listener is runtime state behind one inspector section.

## Consequences

### Positive

- Wiring a sender (UniFi, a script, Shortcuts) is a loop of "send, look, fix" without running the Flow or reading
  logs, and the refusals that matter most (wrong secret, wrong method, wrong path) are finally visible.
- Autocomplete knows the sender's real fields before the first real run.
- The public behaviour of the server, including the `401` sameness, does not change.

### Negative / risks

- A disabled Flow's path can answer `200` for ten minutes, and a listening session can bring the server up on the
  LAN when LAN binding is on and no enabled Flow uses a webhook. Bounded by the secret, the session and the caps.
- On an enabled Flow, test requests run it; the notice is the only guard.
- The server gains a tap in its hot path and the parser carries the request line in a failure: small changes to
  security-sensitive code, covered by the existing `WebhookServer` tests plus new ones for each verdict.
- Masking by known credential values cannot catch a secret Sereno does not hold.

## Alternatives considered

- **Enable the Flow with a "dry run" flag** that stops after the trigger: a new run kind, rows in SQLite, and the
  same refusals still invisible. Rejected.
- **A second listener on another port** for tests: the sender's URL would change between testing and use, and a new
  port is a new opening. Rejected.
- **Suppress runs of an enabled Flow while listening:** a real alarm lost to a debugging session. Rejected.
- **Tell the caller why it failed** (a body on the `401`): reopens path probing. Rejected (ADR 0020).
- **Keep captures in SQLite as "test runs":** they would hold other devices' payloads and headers on disk, in
  backups and in the Runs drawer. Rejected.
- **A Settings-wide request inspector for all paths:** more exposure and no link to a trigger's sample. Deferred; the
  "other paths" count covers the common mistake.

## PRD sentences to approve

Nothing is edited until Jorge approves it. The quoted line is paste-ready and runs past 120 columns, as in ADR 0040
and 0045: the PRD's bullets are single long lines.

1. PRD §7.1 T3, a new bullet after "Emits":
   `- Test listener (ADR 0046): the trigger's inspector can listen for ten minutes, even while the Flow is off; requests are shown with Sereno's answer and the true reason for a refusal, kept in memory only with credentials masked, and run nothing unless the Flow is enabled. One can become the inspector's sample event. The network binding is unchanged.`

## Open questions for the owner

1. **Enabled Flow:** test requests run it (recommended, §3), or refuse Listen while the Flow is on?
2. **Answer to a captured request on a disabled Flow:** `200 {"captured": true}` (recommended), or `202` like a real
   accepted request?
3. **Keep a chosen sample across relaunches** (a saved sample on the Flow, a document change), or memory only as
   proposed?
4. **"Requests to other paths" line** (count and last path only): keep, or drop it?
5. **Generated secrets cannot be copied** (ADR 0019), so a UniFi console needs a credential whose value Jorge typed.
   Leave it so (the section's help says it), or a separate ADR for a Touch ID "Copy secret" on generated webhook
   secrets?
6. **Ten minutes and twenty requests:** right sizes?

## Related

ADR 0019 (secrets never shown; masking), 0020 (loopback default, the `401` sameness), 0026 §3 and "Hardening
(2026-11-15)" (caps, rate limit), 0027 §3 (runtime seam), 0029 (diagnostics carry nothing of this), 0038 (Touch ID on
LAN binding, unchanged), 0039 (MCP gets no tool), 0041 (a test route is per Flow; paths stay global). D-13, D-45,
D-129, D-137, D-180; `mockups/13-webhook-listen.html`.
