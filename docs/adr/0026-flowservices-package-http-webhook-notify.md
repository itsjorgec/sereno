# 0026. FlowServices package: HTTP Request, Webhook listener, Notify, secrets, and the app runtime

- Status: Accepted
- Date: 2026-09-30
- Deciders: Jorge (slice order, 2026-09-30); orchestrator (Claude Fable 5.1)
- PRD: §5.1, §5.2, §5.4, §5.5, §7.1 T3, §7.2 A1, A7, §13; ADR 0016, 0018, 0019, 0020, 0023

## Context

ADR 0023 §5 left the executors that need system frameworks — HTTP Request (`URLSession`), Notify
(`UserNotifications`), the Webhook listener (`Network.framework`) and the Keychain credential store
(`Security`) — "in the app layer". Putting them in `FlowUI` would mix networking with views and put them
behind UIKit; putting them in the app target would make them untestable by `swift test`. They need a home
that `swift test` reaches on a plain macOS runner, that ADR 0016's import rule can police, and that the app
composition root can assemble with the engine, store and device hub into one running system (PRD §5.2).

## Decision

### 1. A sixth package, `FlowServices`

```
FlowServices ← FlowEngine, FlowStore        HTTPRequestExecutor, WebhookServer, NotifyExecutor +
                                             NotificationChannel, SecretStore (Keychain + in-memory),
                                             AppRuntime (composition of everything but HomeKit)
FlowUI       ← … , FlowServices
App          ← FlowUI, HomeKitAdapter        injects HomeKitAdapter into AppRuntime
```

`FlowServices` may import `Foundation`, `Network`, `UserNotifications`, `Security` and `os`; never UIKit,
AppKit, SwiftUI or HomeKit (`scripts/check-imports.sh` extended; ADR 0016's graph is amended, not replaced).
Every framework touch sits behind a protocol with an in-memory implementation so the package's tests run
without a network, a keychain or a notification center: `SecretStore` (`KeychainSecretStore`,
`InMemorySecretStore`), `NotificationChannel` (`MacNotificationChannel`, `RecordingNotificationChannel`),
`HTTPTransport` (`URLSession`, a scripted transport for tests). The Webhook listener is tested against a
real loopback `NWListener` on an ephemeral port.

### 2. HTTP Request (PRD §7.2 A1, ADR 0019)

`HTTPRequestExecutor` decodes `HTTPRequestConfig`, renders `url`, `headers`, `query` and `body` with the
run context, then **resolves `$credential:` placeholders only here and only at send time** through
`SecretStore`, in header values, query values and string bodies; a placeholder anywhere else (the URL host,
a JSON key) is `credential_misuse`. The emitted event is `{ status, headers, body, duration_ms }` with `body`
parsed as JSON when the response is `application/json` (else a string); response bodies are capped at 10 MB
(`response_too_large`). The rendered request is never stored: the execution row holds the input event and the
output event, and neither carries request headers. `follow_redirects` is honoured through a session delegate;
`insecure_tls` skips certificate validation for that request only and is logged at `.notice`; the action's
`timeout_seconds` is the request timeout; non-2xx is not an error unless `fail_on_status` matches
(`http_status`). Any host is allowed, including LAN and loopback — a home-automation app talks to local
devices by design (PRD §2); the sandbox posture is ADR 0018's.

*Note (2026-11-15, security review):* CFNetwork drops `Authorization` on a redirect but carries every other header,
custom credential headers such as `X-Api-Key` included, to whatever the `Location` names, https → http too. With
`follow_redirects` on, the task delegate now follows a redirect only when its scheme, host and port (default 80/443)
equal the original request's; any other redirect is not followed and the 3xx itself (status, headers, `Location`)
is the action's output, as with `follow_redirects: false`. Placeholders resolve only when they carry the run's nonce
(ADR 0023 §2 note).

### 3. Webhook listener (PRD §7.1 T3, ADR 0020)

`WebhookServer` is an actor over one `NWListener` on `127.0.0.1:8642` (LAN opt-in, port from settings),
hand-parsing HTTP/1.1 requests (method, path, query, headers, body; `Content-Length` only, no chunked bodies;
1 MB cap → `413`; header block cap 16 KB → `431`; 10 s read timeout). Routing is by `path` to the registered
Webhook triggers; method not in `methods` → `405`; secret compared in constant time against the credential the
trigger's `secret` names (`401`); the emitted event is `{ method, path, headers, query, body, received_at }`
with `body` parsed for `application/json`. `respond_with: 202 immediately` answers before the run starts;
`wait for flow result` answers with the run's return value as JSON (`200`) or `504` after 30 s. The server
runs only while a trigger is registered or Settings says "always on"; it starts lazily on the first
registration and stops on the last removal. Requests are logged as method, path and status only.

### 4. Notify (PRD §7.2 A7, §13)

`NotificationChannel` (`send(title:body:sound:) async throws -> NotificationReceipt`) with
`MacNotificationChannel` over `UNUserNotificationCenter` (requests authorization on first use; a denial is
`notifications_denied`) and `RecordingNotificationChannel` for tests. `NotifyExecutor` renders `title` and
`body`, refuses a `$credential:` placeholder in either (`credential_misuse`), and emits
`{ channel, delivered, notification_id }`. Action buttons stay Phase 2.

### 5. Secrets (ADR 0019)

`SecretStore` is `get(name)`, `set(name, value)`, `delete(name)`, `names()`. `KeychainSecretStore` implements
ADR 0019's item class and accessibility and keeps the metadata row in `credentials` (FlowStore migration
v003: `kind`, `created_at`, `last_used_at`, `note`). `RunEnvironment.credentialNames()` reads `names()`.
The Webhook secret is a credential named `webhook.<flow slug>.<action slug>`, generated on first registration.

### 6. `AppRuntime` — the composition root's engine (PRD §5.2)

`public actor AppRuntime` in `FlowServices` (the App constructs it, injecting the HomeKit adapter; FlowUI
observes a `@MainActor` snapshot of it). `start()`: open `AppDatabase` (or in-memory for tests), migrate,
`markInterruptedRuns`, load Flows, register backends and `connectAll`, build `ActionExecutors` (pure + Store +
Device Action + HTTP + Notify), create `RunCoordinator`, `Scheduler`, `DeviceEventSource`, `WebhookServer`,
then register the triggers of every enabled Flow; `apply(flow:)` after a save re-registers that Flow's
triggers; `setEnabled`; `wake()` forwards to the scheduler, the device source (`reconcile`) and the adapter
(`resubscribeAll`); `stop()` cancels everything in order. It exposes `RuntimeStatus` (backend states,
registered trigger counts, running runs, last run, store write failures) for the diagnostics strip and later
the health pill. `swift test` runs it end to end on `SimulatedBackend` + `ManualClock` + in-memory stores.

### 7. Verify tuning (from checkpoint (d))

`DeviceActionExecutor` reads back after 1 s while still listening for the notification, and reports
`confirmed_by: "notification" | "read"`. On the Hue bridge that turns a 5.3 s verified write into ~1 s.

## Consequences

### Positive
- Every executor and the listener are unit-tested on a plain runner; the app target stays a thin root.
- Secrets have exactly two consumers (HTTP send, Webhook check) and a grep-able type.

### Negative / risks
- A sixth package extends ADR 0016's graph and the CI matrix; contributors learn one more layer.
- Hand-parsing HTTP/1.1 is a small attack surface; the caps and the loopback default bound it.

## Alternatives considered

- **Executors in `FlowUI`** — rejected: networking behind UIKit, untestable without Catalyst.
- **Executors in `FlowEngine` behind protocols** — rejected: FlowEngine stays Foundation-only and pure
  (ADR 0016); URLSession and Keychain calls are I/O.
- **SwiftNIO or Vapor for the webhook** — rejected: a dependency for a few hundred lines of HTTP/1.1 on
  loopback (ADR 0018: `Network.framework` only).

## Related

- 0016 (graph amended), 0018 (sandbox posture), 0019 (secrets), 0020 (webhook), 0023 (executors), 0025
  (device hub the runtime wires)

## Hardening (2026-11-15)

A pre-launch audit of the Webhook listener (`Packages/FlowServices/Sources/FlowServices/Webhook/`), with a test for
each row in `Tests/FlowServicesTests/Webhook/WebhookHardeningTests.swift`. §3 above is unchanged except where a row
says otherwise.

| # | Item | Before | After |
|---|---|---|---|
| 1 | Body cap | Already there: 1 MiB (`maxBodyBytes`, ADR 0020); a declared `Content-Length` over it is `413` as soon as the header block arrives, before any body byte is read; chunked bodies are `501`; the connection closes; no Flow starts | Unchanged; a test now proves the `413` comes back without the body ever being sent |
| 2 | Header cap, read deadline, keep-alive | 16 KiB header block (`431`) and a 10 s deadline for the whole request were there; one request per connection, so no idle keep-alive. No limit on the number of fields | Added 100 fields at most (`maxHeaderCount`, `431`); a stalled half request is closed at the deadline (test) |
| 3 | Constant-time secret check, no path enumeration | Comparison was constant-time with the length check folded in. But an unknown path was `404` without a secret lookup, and a wrong method was `405` before the secret check, so a caller could tell which paths exist | The secret is checked first. Unknown path, missing or wrong secret, and wrong method without the secret all get the same empty `401`, after the same one secret-store lookup (a decoy credential name and a decoy 43-character secret for an unknown path). `405` only after a correct secret. **This replaces ADR 0020's "unknown paths `404`"** |
| 4 | Per-source rate limit on the LAN | Missing | With LAN binding on, each remote address gets 60 requests in any 60 s window (`rateLimitPerMinute`, sliding window, at most 1024 addresses tracked); beyond that `429` with `Retry-After: 60` and nothing is routed. Loopback callers (`127.0.0.0/8`, `::1`) are never limited |
| 5 | Response hygiene | Already there: no `Server` or `Date` header; every response says `Connection: close`; error bodies are empty or fixed text (`timeout`, `body is not valid JSON`, the run's status and error code), never a Flow name or a stack | Unchanged; a test checks the header names of every error response |
| 6 | Logging | Method, path and status only; never a header, the query or the body | Adds `loopback=true/false`; a test reads this process's log and checks no secret, header or body appears |
| 7 | Connection cap (review fix, same day) | `listener.newConnectionLimit = maxConnections` (32) was set once. That value is a budget the system spends one per accepted connection and never refills, so from the 33rd connection since the listener started (429s included) every caller hung until it timed out | The budget is left at its default (unlimited). `accept` serves at most `maxConnections` (32) at once and closes one more straight away (the caller sees a reset); a freed slot is reused at once. Tests in `WebhookConnectionLimitTests.swift`: 40 requests in a row all answered; 32 idle connections open, a 33rd is refused, and after one leaves the next is served |
| 8 | Malformed requests and the rate limit (review fix) | Counted before the read, but a malformed request (`400`, `413`, `431`, `501`) was answered with its error even over the limit | Over the limit every request is `429`, malformed or not (test) |
| 9 | Secret help text (review fix) | The inspector, `WebhookConfig` and the skill said leaving the secret empty lets anyone call the webhook | They say what happens: Sereno generates one, named `webhook.<flow>.<trigger>`, in Credentials; a secret is always required |
| 10 | `--run-fixture` (review fix; App and `AppRuntime+Triggers`) | `--run-fixture <path>` and `--map-device` imported and enabled a Flow from any path in every build, so any process running as the user could start Flows under the app's HomeKit grant | The flags are parsed only in Debug builds; `runFixture(url:mapping:enable:)` saves the Flow disabled unless `--enable-fixture` is passed (tests for both) |
| 11 | Status item "Run Flow ▸" (review fix; `AppRuntime+UI`) | Ran any Flow id it was handed, enabled or not | `runEnabledFlow(flowID:)` refuses a disabled Flow (`flowDisabled`, test); the editor's Run (`runFlow(flowID:)`) still runs disabled Flows (DESIGN §9). The App's `bridgeRunFlowRequested` must call the new method (follow-up outside this change) |

Not done, deliberately: no per-address connection cap (the 32-connection cap, row 7, and the 10 s deadline bound a
single slow caller); no artificial minimum response time (the decoy lookup makes the work the same; Keychain hit
and miss timings differ by far less than network jitter); no TLS (still out of MVP scope, ADR 0020).
