# 0040. Approvals: an `approval` action, waiting runs, chat buttons over the user's tunnel, the flow-write guard

- Status: Accepted (2026-11-29, owner's go to build; see docs/plans/2026-11-30-approvals-build-log.md)
- Date: 2026-11-28
- Deciders: Jorge Castro (owner), Claude Fable 5.1
- PRD: §3 C4, §5 (§5.4 listeners, §5.5 secrets), §6 (Run), §7 (the eleven actions, §7.1 T1, §7.2 A5, A7), §9.1,
  §10, §13, §16; ADR 0005, 0010, 0016, 0017, 0018, 0019, 0020, 0023, 0025, 0026, 0028, 0029, 0033, 0035, 0036,
  0038, 0039; `docs/plans/2026-11-28-onboarding-and-guided-tutorials.md` (the guides)

## Context

### 1. The case, and what the engine cannot do today

A Flow runs to the end or fails; nothing in it can stop and ask a person. The owner's case (2026-11-28) is a
privileged light the children should not switch on: Device Event (light on) → Device Action (turn it off) →
*"Was that you?"* → approved: turn it back on; denied or no answer: leave it off and Store a row. The question
has to reach the owner where he is, which is Slack, Discord or Teams on his phone as often as the Mac, and the
Flow has to survive the minutes, hours or a relaunch between the question and the answer.

Four things stand in the way. **The vocabulary is closed**: ADR 0005 fixes eleven action types, and Notify's
`actions[]` buttons do nothing ("clicking does nothing yet", `references/actions.md`; PRD §7.2 A7 marks the
response "phase 2"). **A run cannot wait**: `RunStatus` is `running | succeeded | failed | aborted`
(`Packages/FlowEngine/Sources/FlowEngine/Runtime/Run.swift`); Delay is a `Task.sleep` and a run found `running`
at launch is `aborted` with `app_restart` (`RunRepository.markInterruptedRuns`, PRD §7.2 A5, ADR 0023 §4). A
Send to Flow `wait` releases its limiter slot but still holds the run in memory. **Nothing from outside can
reach the Mac**: the webhook listener binds `127.0.0.1:8642` by default (ADR 0020); a Slack or Discord button
click is an HTTPS request from the vendor to a public URL, which a loopback listener never sees. **The Flow's
own write fires its own trigger**: in the case above the Device Action that turns the light off is itself a
"light changed" event, and the `held_for` and `debounce_ms` tools (ADR 0025 §3 notes) are time filters, not
provenance filters.

### 2. Vendor facts, checked 2026-11-28

- **Slack** ("Verifying requests from Slack", "Handling user interaction in your Slack apps"): an interactive
  click is an HTTP POST, `application/x-www-form-urlencoded`, JSON in the `payload` field, to the app's
  Interactivity Request URL, which must be HTTPS for a distributed app. Headers `X-Slack-Signature` and
  `X-Slack-Request-Timestamp`; the signature is `v0=` + hex(HMAC-SHA256(signing secret, `v0:<timestamp>:<raw
  body>`)); Slack suggests rejecting a timestamp "more than five minutes from local time"; the signing secret is
  "a secret unique to your app". The app must answer `200` "within 3 seconds of receiving the payload". The
  original message is replaced with `response_url` and `replace_original: true` (usable 5 times within 30
  minutes) or, with the bot token, `chat.update` (unverified: the method name was not re-read this session).
  Posting the message is `chat.postMessage` with Block Kit `blocks` (unverified, same reason).
- **Discord** ("Interactions Overview", "Receiving and Responding to Interactions"): an Interactions Endpoint
  URL receives every interaction as a POST with `X-Signature-Ed25519` and `X-Signature-Timestamp`; the app
  verifies the signature over the timestamp concatenated with the raw body against the application's Ed25519
  public key from the Developer Portal; "If the signature fails validation, your app should respond with a 401
  error code". When the URL is saved Discord sends a `PING` (`type: 1`) that must get a `200` with a `PONG`
  (`type: 1`); the URL is rejected otherwise. A component click is interaction type 3; the response "within 3
  seconds" may be callback type `7` `UPDATE_MESSAGE` ("edit the message the component was attached to"); the
  interaction token lives 15 minutes. Posting a message with button components is `POST
  /channels/{channel_id}/messages` with `Authorization: Bot <token>` (unverified: not re-read this session).
- **Microsoft Teams** ("Authenticate requests with the Bot Connector API", "Use Universal Actions for Adaptive
  Card", "Create an Incoming Webhook"): Office 365 connectors and their incoming webhooks "were retired in May
  2026"; the Workflows replacement posts cards but a card response is handled inside Power Automate, never
  delivered to an external URL. A button click reaches a URL only through an **Azure Bot** registration: Teams
  sends an `adaptiveCard/action` invoke (Adaptive Card 1.5 `Action.Execute`) to the bot's messaging endpoint,
  authenticated by a JWT (issuer `https://api.botframework.com`, audience the bot's Microsoft App ID, keys from
  `https://login.botframework.com/v1/.well-known/openidconfiguration` refreshed "at least once every 24 hours",
  "industry-standard clock-skew is 5 minutes", a `serviceUrl` claim that must match the activity, `RS256`); the
  bot replies with a token from `https://login.microsoftonline.com/botframework.com/oauth2/v2.0/token`
  (`client_credentials`, app id + password, scope `https://api.botframework.com/.default`).
- **Tailscale Funnel** ("Tailscale Funnel", "tailscale funnel command"): "available for all plans"; "can only
  listen on ports 443, 8443, and 10000"; the relay "cannot decrypt" the traffic, the node "terminates the TLS
  connection"; hostnames are `<machine>.<tailnet>.ts.net`; `--set-path=<path>` publishes one path, the only
  reverse-proxy target is `http://127.0.0.1`, and `--bg` keeps it "persistently in the background" across
  reboots. Bandwidth is limited by Tailscale, without published figures.
- **Cloudflare Tunnel** ("Create a tunnel (dashboard)", "Quick Tunnels"): a published application needs "a
  website" added to Cloudflare, i.e. a domain the user owns on Cloudflare DNS; a public hostname rule maps
  hostname plus an optional path to a local service URL, and the service "receives the full request path";
  TLS terminates at Cloudflare's edge, so Cloudflare sees plaintext. A quick tunnel needs no account or domain
  but "The hostname changes each time you create a Quick Tunnel" and is "for testing and development": unfit
  for a Request URL saved in a vendor console. The tunnel itself is free on every plan (Cloudflare's docs;
  third-party price claims conflict, so the ADR relies on the vendor's "available on all plans" only).
- **Apple**: `UNNotificationActionOptions.authenticationRequired` means the action "can be performed only on
  an unlocked device"; `UNNotificationAction.options` is available on macOS 10.14 and later. CryptoKit's
  `Curve25519.Signing.PublicKey.isValidSignature(_:for:)` verifies Ed25519 signatures; `HMAC<SHA256>` is in the
  same framework. The exact availability line of `Curve25519.Signing` was not readable this session
  (unverified), which does not matter for a macOS 26 floor (ADR 0021). RSA (for the Teams JWT) is not in
  CryptoKit; `Security.framework`'s `SecKeyVerifySignature` with `rsaSignatureMessagePKCS1v15SHA256` is, and
  FlowServices already imports Security (ADR 0026 §1).

### 3. Owner decisions carried in (2026-11-28; settled)

An approval system generic beyond HomeKit; a proper engine with persisted waiting runs that survive a relaunch;
a twelfth action type rather than a Notify extension; timeout treated as a denial by default; Slack in Buttons
mode only (reactions polling and Socket Mode rejected); the public URL is a tunnel the user runs (Sereno never
runs or installs one, ADR 0018); the flow-write guard is a provenance switch, not a cooldown; "same for Teams"
means Teams follows the same interactivity model.

## Decision

Sereno gains a twelfth fixed action type, `approval`, which pauses a run until a person answers Approve or Deny
through an **approval channel** (this Mac's notifications, a Slack channel, a Discord channel; Teams designed
here and built later) or until a timeout treats the silence as a denial. A paused run is a new persisted state,
`waiting`, that holds no runtime slot, survives a relaunch and resumes by completing its stored execution tree.
Vendor button clicks reach the Mac through a tunnel the user runs (Tailscale Funnel by default, Cloudflare
Tunnel as the alternative) that forwards one public path family, `/approvals/*`, to a new loopback listener on
`127.0.0.1:8645`; Sereno itself keeps binding to loopback (ADR 0020), verifies every inbound request with the
vendor's signature, accepts each answer once through a one-time token, and never lets a Flow, a template, the
HTTP Request action or the MCP server create or answer an approval. The Device Event trigger gains
`ignore_flow_writes`, a switch that drops the characteristic change a Flow's own write produced within 5 s.

### 1. ADR 0005 amended: twelve fixed types, still no plugins

ADR 0005's rule "exactly the 11 action types enumerated in §7" becomes **exactly the twelve types: three
triggers and nine actions, closed**. Everything else in ADR 0005 stands: no plugin mechanism, no scripting
action, behaviour grows through config fields and template filters (ADR 0033 §1 is the model), and a new type
needs an ADR. This is the first time the set grows, and the reason is structural, not a missing field: a
waiting step changes the run state machine, the ports, the run records and the canvas, which no config field on
Notify can express (§12). The count is now written in one place per surface and each is a test:
`ActionType.allCases.count == 12` (FlowEngine), the `type` enum of `flow.v1.schema.json`, the skill's
`references/actions.md` heading, PRD §7.3 (§11), `Packages/DeviceKit/CLAUDE.md` "ADR 0005 fixes the 11" and
`Packages/FlowServices/CLAUDE.md` "New action types need an ADR first".

### 2. The `approval` action (A9)

`ActionType.approval`, display name "Approval", category `.logic` (beside Condition, Delay, Send to Flow),
description "Pauses the Run until a person approves or denies, or the wait runs out." It has an input port, the
`error` port, and two output ports **`approved`** and **`denied`** (`Port.approved`, `Port.denied`; the canvas
rule for two-port nodes is Condition's, DESIGN §3). Timeout is not a third port: see the end of this section.

Config (`ApprovalConfig`, `Packages/FlowEngine/Sources/FlowEngine/Config/ApprovalConfig.swift`, read with
`ConfigReader` like every other type):

| Key | Type | Required | Default | Meaning |
|---|---|---|---|---|
| `channel` | string | no | `"mac"` | The slug of an approval channel from Settings › Approval channels (§4) |
| `title` | string, template | title or body | | The question's first line |
| `body` | string, template | title or body | | The question's text |
| `timeout` | duration or template | no | `"10m"` | `"30s"` … `"7d"`, Delay's grammar (`DurationLiteral`) |
| `on_timeout` | `"denied"` \| `"approved"` | no | `"denied"` | Which port the run takes when nobody answers |
| `responders` | array of strings | no | `[]` = the channel's list | Vendor user ids who may answer; ignored on `mac` |
| `labels` | `{ "approve", "deny" }` | no | `{"Approve","Deny"}` | Button titles, templates allowed, 24 characters |

`responders` hold Slack user ids, Discord user ids or Teams user object ids, as the channel's kind dictates.

Rules, each a test: `title` or `body` is required (`invalid_config`, Notify's message); a `$credential:`
placeholder anywhere in the rendered text is `credential_misuse` (Notify's rule, ADR 0026 §4); a `timeout`
outside 30 s to 7 days is `invalid_config`; `responders` empty **and** the channel's own list empty, on a
channel that is not `mac`, is `invalid_config` "name at least one responder" (the inspector and
`FlowValidator` report it when the channel is known; at run time the executor fails the step the same way, so
an imported Flow never posts an unanswerable question); a `channel` slug no channel has fails the step with
`approval_channel_unknown` and shows as a `TriggerIssue`-style warning in the inspector (edit time) because
channels are per Mac and a document may travel.

What the person sees is built from the rendered `title`, `body`, `labels`, the Flow's name and the word
"Sereno"; nothing else is ever put into a message: no device id, no run id, no credential name, no table name
(the token travels only inside the button's value, §3). The Flow chooses the device display name by writing
`{{ trigger.device.name }}` in the template, which is the PRD §5 rule "nothing leaves the Mac unless a Flow says
so" applied to a question. Rendered text over 2,000 characters is truncated with "…" (Discord's limit; Slack's
is larger).

Emits, on either port:

```json
{ "decision": "approved", "decided_by": { "channel": "slack", "id": "U0123ABCD", "name": "Ana" },
  "decided_at": "2026-11-28T15:42:07Z", "waited_ms": 48210, "comment": null, "channel": "slack-home" }
```

`decision` is `approved`, `denied` or `timed_out`; `decided_by` is `null` on a timeout, and on `mac` it is
`{ "channel": "mac", "id": null, "name": "This Mac" }` (macOS does not tell the app who clicked). `id` and
`name` are the vendor's own user id and display name, a channel-level identity and never a secret. `comment`
is `null` in v1: buttons carry no free text; the field exists so a later "Deny with a reason" modal fills it
without a shape change. `waited_ms` is measured from the message being posted. `declaredOutputShape` carries
the shape above so autocomplete offers `{{ ask.decision }}` downstream.

**Why `timed_out` is a field and not a port** (recommendation, the owner's "timeout → denied by default" kept):
the common Flow has two outcomes, allowed or not, and a third port on every Approval node would be an empty
port on most canvases and a third edge to draw for a case the owner already calls a denial. `on_timeout`
chooses the port, `decision: "timed_out"` keeps the fact, and a Flow that wants a distinct timeout branch adds
a Condition on `{{ ask.decision }}` after the `denied` port, which is the Condition precedent for every other
three-way split in the product. The Store row in the owner's case reads `"decision": "{{ ask.decision }}"` and
records the difference for free.

**Notify's `actions[]`** stay exactly as they are: labels the Mac shows, "clicking does nothing yet". They must
never become an approval surface: an approval is answered only through the paths of §3 and §4, and a Notify
button that approved something would bypass the token, the responder list and the run record. When PRD §16's
"notification action buttons" are built they emit a plain notification-response event, which is a different
thing from an approval and gets its own ADR note then.

### 3. The engine: `waiting` runs, one-time tokens, resume by completing the tree

**States.** `RunStatus` gains `waiting` ("paused at an Approval; holds no slot; survives a relaunch") and
`ExecutionStatus` gains `waiting`. A `waiting` run is not `running`: `markInterruptedRuns` keeps aborting
`running` runs with `app_restart` and **leaves `waiting` runs alone**; this is how `waiting` differs from PRD
§7.2 A5's rule, and the PRD sentence for it is in §11. `builtin_flow_runs` and `builtin_flows` show the status
as any other; `RuntimeStatus.runningRuns` does not count waiting runs; a new `waitingRuns` does.

**Suspension.** The Approval executor (`ApprovalExecutor`, FlowServices `Approvals/`) renders the text, asks
the channel to post the question, writes one `pending_approvals` row (below) and returns
`ExecutionResult.suspended` (a new case beside the output-and-port result: `ExecutionResult` becomes an enum
with `.completed(output, port)` and `.suspended(ApprovalHandle)`; executors that return a value today are
unchanged through a convenience initialiser). The runner records the execution `waiting` with its input, sets
the run `waiting`, releases the `RunLimiter` slot (ADR 0023 §4, the Send to Flow `wait` precedent) and ends
the run's task tree. **The whole run pauses**, not one branch: ADR 0023 §1 runs siblings depth-first, so a
sibling branch that had not started simply has not started yet. An Approval inside a Send to Flow child pauses
the child; a parent `wait`ing on it is bounded by its own `timeout_seconds` (default 30 s) and fails with
`flow_failed` when the child outlives it, so the inspector warns when a Flow that is called with `wait`
contains an Approval (`approval_in_waited_flow`). An Approval is an ordinary action everywhere else: `on_error`
and `timeout_seconds` apply to the posting step (a channel that cannot be reached is `approval_channel_error`
on the `error` port), and a Delay-style exemption applies to the wait itself, which is bounded by `timeout`.

**The pending row** (`pending_approvals`, FlowStore migration v012): `id`, `run_id`, `execution_id`,
`flow_id`, `flow_version`, `channel_id`, `token_hash` (SHA-256 of the token, never the token), `requested_at`,
`expires_at`, `on_timeout`, `responders` (JSON), `rendered_title`, `rendered_body`, `labels` (JSON),
`message_ref` (JSON: Slack `channel` + `ts`, Discord `channel_id` + `message_id`, Teams `conversation_id` +
`activity_id`, Mac notification request id), `state` (`pending | answered | timed_out | cancelled`),
`decision`, `decided_by` (JSON), `decided_at`, `comment`. The rendered text is the user's own data inside his
database, like run payloads (PRD §9.1); the row never holds a secret. `flow_versions` retention (keep 50) skips
a version a `waiting` run references, so a run that waits across many saves still resumes against the Flow it
started with (`Run.flowVersion`, PRD §9.1). The row is runtime state: it is in no export, backup or
diagnostics document (§8, ADR 0029 §2 "run history never appear[s]").

**The token.** 32 random bytes from `SystemRandomNumberGenerator`, base64url without padding (43 characters,
the shape of `WebhookEvent.generateSecret()` and the MCP token, ADR 0039 §3), minted per pending approval,
carried only inside the vendor message's button value (`value` on Slack, `custom_id` on Discord, `data` on a
Teams card, `userInfo` on the Mac notification) and compared by hash in constant time. **An answer is
accepted once**: the first request that carries a valid vendor signature, a token whose hash matches a
`pending` row, a responder on the allowed list and a timestamp inside the window resolves the row in one
transaction (`UPDATE … WHERE state = 'pending'`, so two clicks racing through the tunnel cannot both win); every
later request with the same token, replayed or honest, gets "Already answered by Ana at 3:42 PM" and changes
nothing. An unknown token gets the same answer as a resolved one, so a probe cannot tell them apart. A
responder not on the list gets an ephemeral "Only Ana or Jorge can answer this" and the message stays; the
attempt is counted (`refused_responders`), never logged with the id.

**Timeouts.** `ApprovalCoordinator` (FlowServices actor, §9) arms `clock.sleep(until: expires_at)` on the
injected `SchedulerClock` (ADR 0024's pattern) for every pending row, at posting time and again at launch,
wake (`AppRuntime.wake()` → `approvals.reconcile()`, like the scheduler) and clock change. A row whose
`expires_at` has passed when the app looks is resolved `timed_out` at once with `decided_at = expires_at` and
`waited_ms` computed from it, so a relaunch after the deadline takes the `on_timeout` port exactly as an
awake app would have. The vendor message is updated ("No answer in 10 minutes · treated as denied"); on the
Mac the notification is removed.

**Resume.** `RunCoordinator.resume(runID:)` rebuilds the run from the store: load `Run` and the Flow snapshot
at `flowVersion`, load the `ActionExecution` rows, mark the waiting execution `succeeded` with the decision
event as its output and the chosen port, then **complete the tree**: for every `succeeded` execution E and every
edge leaving E on E's port, a target with no child execution under E is started with E's output, in edge
order, depth-first, under the ordinary runner (`RunLimiter.acquire` first, so a resumed run counts like a new
one; the per-Flow `FlowRunner` queue serialises it with that Flow's other runs). The template context of each
new execution is rebuilt from the stored outputs on its path (ADR 0023 §2); `now` is the resume instant;
`credentials` get a fresh nonce, and a placeholder copied into a stored output before the pause stays literal
text, which is the rule ADR 0023 §2's note already states for Send to Flow children and Test. A stored output
truncated at 256 KB (PRD §9.1) resumes as its truncation marker; the inspector's existing marker handling
covers it and the limitation is recorded in Consequences. Cancelling a `waiting` run (runs drawer, `cancelAll`
on `stop()` does **not** cancel it: stopping the app is exactly what waiting survives) resolves the row
`cancelled`, updates the message ("Cancelled in Sereno") and ends the run `aborted` with code `cancelled`.
Disabling or deleting the Flow cancels its pending approvals the same way with codes `flow_disabled` /
`flow_deleted`: a question whose Flow the owner just switched off must not act on the home later.

**Bounds.** At most 32 pending approvals per Flow and 256 per Mac; a new one beyond that fails the step with
`too_many_pending` (the `error` port), so a trigger that fires in a loop cannot flood a channel with
questions. No approval ever starts a run or writes to a device by itself: an answer only resumes the run that
asked.

### 4. Channels

An approval channel is a row of `approval_channels` (migration v012: `id`, `slug`, `kind` (`mac | slack |
discord | teams`), `name`, `enabled`, `config` JSON, `created_at`, `updated_at`), managed in **Settings ›
Approval channels** (a new pane after Webhook server and before MCP; its look and strings are D-rows written
with the build, not here). The `config` holds channel ids, user ids, a public key and **credential names**,
never a secret: every token and signing secret is a Keychain credential referenced by name (ADR 0019), created
through the Credentials section or by the onboarding guide's token step (the onboarding PRD, question 11:
"Saved as `slack_approvals`"). A channel kind is one `ApprovalChannel` implementation in FlowServices
`Approvals/Channels/` behind one protocol (`post`, `update`, `verify(inbound)`, `parse(inbound)`) with a
`RecordingApprovalChannel` twin for tests, the `NotificationChannel` pattern of ADR 0026 §1.

**(a) This Mac** (`kind: mac`, slug `mac`, seeded by the migration, enabled, zero setup). A local notification
through `UNUserNotificationCenter` in a new category `sereno.approval` with two `UNNotificationAction`s,
`approve` and `deny`, both `authenticationRequired` (the Mac must be unlocked; the option text is "can be
performed only on an unlocked device"), `deny` also `destructive`. Responders: anyone at this unlocked Mac;
`responders` is ignored and the inspector says so. The App's notification delegate (`RuntimeHost.swift`,
`ForegroundNotificationPresenter`) gains `didReceive(_:)` and forwards `(token, decision)` to
`AppRuntime.answerApproval(token:decision:responder:)`, the one internal entry point (§5). Pending Mac
approvals are re-posted at launch and on wake, because a dismissed or missed notification must not silently
become a timeout. **Note 2026-11-30 (build, D35):** only a question whose notification is no longer delivered is
re-posted (with a fresh token); one still in Notification Center keeps its notification and token, so a click on it
stays valid. An Approve or Deny clicked while Sereno was not running reaches the app at launch before its store is
open: it is queued and applied, with the token it carried, before the launch re-post. A plain click on the banner
opens the Flow with the waiting run selected. The entry point is `AppRuntime.answerApproval(fromNotification:)`.
**Touch ID per Approve: not in v1** (recommendation). `authenticationRequired` already needs
an unlocked session; the ADR 0038 §5 boundary is "a person at an unlocked Mac is trusted with the UI", and the
Flows this gate exists for (a lock, an alarm) are already Touch ID-gated when they are enabled. A
`require_touch_id` option on the `mac` channel, which would open the app and run `confirmSensitiveAction`
before resolving, is the natural follow-up if the owner's hands-on says otherwise; it needs no change to the
shapes above.

**(b) Slack** (`kind: slack`, Buttons mode only). Config: `bot_token` (credential name, kind `bearer`, default
`slack_approvals`), `signing_secret` (credential name, kind `custom`, default `slack_approvals_signing`),
`channel_id` (`C…`), `responders` (Slack user ids `U…`). Post: `chat.postMessage` with the bot token, a
`section` block for the title and body and an `actions` block with two buttons, `action_id` `approve` /
`deny`, `value` the token, `style` `primary` / `danger`; the reply's `ts` goes into `message_ref`. Inbound,
on `POST /approvals/slack` (§5), in this order, each a test: body under the listener cap; `X-Slack-Request-
Timestamp` present, numeric and within 300 s of the Mac's clock (else `401`); `X-Slack-Signature` equal, in
constant time, to `v0=` + hex(HMAC-SHA256(signing secret, `v0:<timestamp>:<raw body bytes>`)) (else `401`);
then **`200` with an empty body at once** (Slack's 3 s rule) and the payload processed after the ack:
`application/x-www-form-urlencoded`, `payload` JSON, `type: block_actions`, `user.id`, `actions[0].action_id`,
`actions[0].value`. A `type: url_verification` JSON body (Events API, which this ADR does not use) is answered
with its `challenge`, so a user who turns Events on by mistake sees the console accept the URL rather than
fail. After the decision the original message is replaced through `chat.update` with the bot token (works
after `response_url`'s 30 minutes, which a timeout of hours needs): the text plus "Approved by Ana at 3:42 PM"
or "Denied by …", buttons removed; "Already answered" and "Only … can answer this" go to `response_url` as
`response_type: ephemeral`. The signing secret and bot token are read through `SecretStore` at use, like the
HTTP Request executor, and live in memory for the call only.

**(c) Discord** (`kind: discord`). Config: `bot_token` (credential name, kind `custom`; sent as `Bot <token>`),
`public_key` (the application's Ed25519 public key, 64 hex characters: it is public, so it is config, not a
credential), `channel_id`, `responders` (Discord user ids). Post: `POST /channels/{channel_id}/messages` with
`content` and one action row of two buttons, `custom_id` `approve:<token>` / `deny:<token>` (100 characters
allowed, 52 used), styles success / danger; the reply's `id` goes into `message_ref`. Inbound, on
`POST /approvals/discord`: both headers present; `X-Signature-Timestamp` within 300 s (Discord states no
window; this is Sereno's rule, and the one-time token makes it a second layer); Ed25519 signature over
`timestamp + raw body` valid against `public_key` through `Curve25519.Signing.PublicKey.isValidSignature`
(else `401`, as Discord requires); then `type: 1` → `200` `{ "type": 1 }` (the PING Discord sends when the URL
is saved); `type: 3` with `data.custom_id` → resolve and answer **in the same response** with callback type `7`
`UPDATE_MESSAGE` (new `content`, `components: []`), which fits the 3 s rule because the resolution is one local
transaction; a refused responder or an answered token gets callback type `4` with `flags: 64` (ephemeral) and
the message untouched. A timeout updates the message through `PATCH /channels/{channel_id}/messages/{id}` with
the bot token. **CryptoKit in FlowServices**: ADR 0035 §7 already adds CryptoKit (SHA-256) to the package's
allowed frameworks; this ADR extends that note to `HMAC<SHA256>` and `Curve25519.Signing`.
`scripts/check-imports.sh` has no rule naming CryptoKit, so nothing changes there; `Packages/FlowServices/
CLAUDE.md` "May import" gains CryptoKit in the build task. No dependency is added.

**(d) Teams** (`kind: teams`; **designed here, built later**, recommendation accepted by the "same for Teams"
reading of §Context 3). Config: `app_id` (the Azure Bot's Microsoft App ID, config), `app_secret` (credential
name, kind `custom`), `tenant_id` (required: single-tenant bots only, see the note below), `conversation_id` and
`service_url` (captured when the bot is installed in the team: Teams sends a `conversationUpdate` to the
endpoint, and the pane shows "Install the bot in a team to finish"), `responders` (Teams user object ids / MRIs).
Post: an access token from
`login.microsoftonline.com/<tenant or botframework.com>/oauth2/v2.0/token` (`client_credentials`, scope
`https://api.botframework.com/.default`), then `POST <service_url>/v3/conversations/<id>/activities` with an
Adaptive Card 1.5 carrying two `Action.Execute` buttons whose `data` holds the token and the decision, with
`Action.Submit` in `fallback`. Inbound, on `POST /approvals/teams`: `Authorization: Bearer <jwt>`; the JWT
verified for issuer `https://api.botframework.com`, audience `app_id`, validity with 5 minutes of skew,
`serviceUrl` claim equal to the activity's, and an `RS256` signature by a key from the OpenID metadata
(`jwks_uri`), cached and refreshed every 24 hours and on an unknown `kid`; the verification uses
`Security.framework` (`SecKeyVerifySignature`, PKCS#1 v1.5 SHA-256), which FlowServices already imports, and a
small JWT parser of its own (base64url, three parts, `alg` must be `RS256`, no library). Then the
`adaptiveCard/action` invoke is resolved and answered with `200` and a replacement card. Why later: it is the
only channel whose setup needs a cloud resource the user must create and pay attention to (an Azure Bot, an
Entra app registration, a messaging endpoint, a Teams app manifest), its verifier is the largest piece of
code in this ADR, and the engine, the listener and two channels prove the design first. The shapes above are
fixed now so the pane, the migration and the `kind` enum need no second migration when it ships.

**Note 2026-11-30 (build, D32, D34):** Teams is single-tenant only. `tenant_id` is required: a Teams channel
without one answers and connects nothing (no trust on first use), its status reads "Needs a tenant ID" (D-146), and
only activities from that tenant are acted on; the access token is requested from that tenant. A multi-tenant bot is
not supported. `service_url` must be on an allowlist (`*.botframework.com`, `*.trafficmanager.net`,
`*.teams.microsoft.com`; government-cloud hosts are refused), checked on use and on restore. Because the JWT does not
sign the body, Teams needs a tunnel that ends TLS on the Mac (Tailscale Funnel); see §8.

**(e) What never answers or creates an approval.** The MCP server (ADR 0039) gets no tool for approvals: it
cannot list, create, answer or cancel them, and `runtime_status` shows only counts (§8). No executor other than
`ApprovalExecutor` creates one; no template filter, no HTTP Request action (whose target is any URL the Flow
names, including Sereno's own loopback ports) and no Flow can answer one: `AppRuntime.answerApproval` is called
from exactly two places, the `ApprovalServer` after a vendor signature check (§5) and the Mac notification
delegate, and it is not reachable through `/hooks/*` or `/mcp`. A request to `/approvals/*` on the webhook port
or the MCP port is an unknown path there (`401` / `404` as today).

### 5. Inbound path: a second listener on `127.0.0.1:8645`, one path family, the user's tunnel

**A sibling listener, not new paths on the webhook server.** `ApprovalServer` (FlowServices `Approvals/`) is
an actor built like `WebhookServer` and ADR 0035's `OAuthCallbackListener`: one `NWListener` on
`.ipv4(.loopback)`, port `approvals.port` (default **8645**, joining 8642 webhook, 8643 MCP, 8644 OAuth in PRD
§5.4's list; `0` for tests), reusing `HTTPRequestParser`, `HTTPResponseWriter` and `NetworkIO` with the caps
of ADR 0026 "Hardening" (1 MiB body, 16 KiB headers, 100 fields, 10 s read, 32 connections, `Connection:
close`, no `Server` or `Date` header). Why a second port rather than `/approvals/*` on 8642: the tunnel
publishes **one local port**, and a port that carries nothing but `/approvals/*` cannot expose a webhook
trigger or the MCP endpoint however the tunnel is configured, whereas sharing 8642 would make the user's
per-path tunnel rule the only thing between the internet and `/hooks/*`; the webhook server's secret-first
routing (ADR 0026 row 3) would need a signed-vendor bypass; and the two have different lifecycles and limits.
The listener runs only while an enabled channel of kind `slack`, `discord` or `teams` exists; the `mac` channel
never opens a port. There is no LAN binding option, as for MCP (ADR 0039 §1).

Paths, exactly:

| Method and path | Who calls it | Answer |
|---|---|---|
| `POST /approvals/slack` | Slack, via the tunnel | §4(b); `401` if unsigned or stale; `404` with no channel |
| `POST /approvals/discord` | Discord, via the tunnel | §4(c); `401` on a bad signature; `404` with no channel |
| `POST /approvals/teams` | Bot Framework, via the tunnel | §4(d); `401` on a bad JWT; `404` until the kind ships |
| `GET /approvals/health?check=<nonce>` | Sereno itself, through the public URL (§6) | `204`, empty, always |
| anything else | — | `404`, empty |

Rate limit: every request arrives from loopback (the tunnel client on the same Mac), so a per-address window
is meaningless and no forwarded-for header is trusted for anything. The listener keeps one sliding window of
**120 requests a minute** over the whole port and **10 a minute on the health path**; beyond it every request
is `429` with `Retry-After: 60`, malformed or not (ADR 0026 row 8). Logging: `approvals: <path> <status>
<ms>` and `approvals: refused <status>`, never a header, body, token, user id, Flow name or device name. The
`os.Logger` category is `approvals`, subsystem `sereno.services`.

**What the tunnel publishes.** The guide has the user forward the public hostname's **`/approvals/` path only**
to `http://127.0.0.1:8645`: with Funnel, `tailscale funnel --bg --https=443 --set-path=/approvals
http://127.0.0.1:8645` (the command's documented flags; the exact combination with an `http://127.0.0.1`
target is what the guide's hands-on pass confirms, and only `http://127.0.0.1` is a permitted proxy target);
with Cloudflare, one public hostname rule whose path is `/approvals/*` and whose service is
`http://localhost:8645`, with no rule for `/`. Both leave the request path intact, which is why the listener's
paths carry the `/approvals/` prefix themselves and need no rewrite. Because 8645 serves nothing else, a user
who publishes the whole hostname by mistake still exposes only the four paths above; the per-path rule is
defence in depth, and the guide says so in one sentence.

### 6. The public URL, the pane's job, and the reachability check

Settings keys (FlowStore `SettingsKey`): `approvals.public_url` (string; the user pastes or types the
hostname his tunnel gave him, `https://` assumed, any path stripped) and `approvals.port` (integer, 8645).
Neither joins `AppRuntime.exportedSettingKeys`: the tunnel is this Mac's, like `mcp.*` (ADR 0039 §6). The
`approval_channels` rows **are** in the backup (format version 4; names, ids, credential names, the public
key: nothing secret) because re-creating a Slack app is the expensive part and a restore should keep the
pointers; a restored channel works again only once its credentials are re-entered, as every credential does
(ADR 0029 §2).

The pane shows, per remote channel kind, the exact string to paste into the vendor console, built from the
public URL and the fixed path, each with a copy control that confirms itself (D-129): Slack "Interactivity
Request URL" `https://<host>/approvals/slack`, Discord "Interactions Endpoint URL"
`https://<host>/approvals/discord`, Teams "Messaging endpoint" `https://<host>/approvals/teams`. The
step-by-step for the vendor consoles and the two tunnels is the onboarding PRD's guide component (its Chunk H
"Slack approvals guide", and the Discord and Teams guides as data); this ADR fixes the strings, not the walk.

**"Check reachability"** is a button the user presses. The app mints a 128-bit nonce, sends one `GET
https://<host>/approvals/health?check=<nonce>` through `URLSession` (10 s timeout, no redirects followed, the
HTTP Request executor's transport rules) and declares success only when **its own listener receives a request
carrying that nonce** within the timeout: the request leaves the Mac, crosses the provider's edge and comes
back through the tunnel client into the same process, so a `204` from something else at that hostname proves
nothing and is ignored. The result line reads "Reachable through <host>" or "Not reachable: <cause>" (DNS,
TLS, timeout, no tunnel on this Mac). It is one explicit outbound request to a host the user typed, on his
click, with the sentence "This sends one request to <host> from your Mac" beside the button; the owner
accepted the same shape for the guides' "Test connection" (onboarding PRD, question 18), and PRD §5's
"nothing leaves the Mac unless a Flow says so" is read as it was for that button and for MCP's first-run
text: the user says so, explicitly, each time. No automatic or periodic check exists.

**Recommendation, recorded for the guide: Funnel first, Cloudflare second.** Funnel needs no domain, is on
every Tailscale plan, gives a stable `*.ts.net` hostname, publishes one path with one flag, persists with
`--bg`, and terminates TLS on the Mac so the relay cannot read the request. Cloudflare Tunnel needs a domain
the user owns on Cloudflare DNS, terminates TLS at Cloudflare's edge (Cloudflare sees the plaintext, §8), and
its free quick tunnels have a hostname that changes on every start, which a saved vendor URL cannot follow; it
is the right alternative for a user who already runs a Cloudflare domain or cannot install Tailscale. Any
other reverse tunnel that forwards a path to `127.0.0.1:8645` works; the guide covers these two.

### 7. The flow-write guard: `ignore_flow_writes` on the Device Event trigger

`DeviceEventConfig` gains **`ignore_flow_writes`** (bool, default `false`; an older document without the key
decodes unchanged). With it on, a characteristic change that a Flow's own Device Action produced does not fire
the trigger. Inspector label "Ignore changes made by Flows", hint "A change this Mac's Flows wrote does not
start this Flow. A person flipping the same switch still does."

**Attribution lives in the hub.** `DeviceHub.write(_:_:_:origin:)` gains an `origin: WriteOrigin` (`.flow`,
`.user`; default `.user` so the device page, `DevicesModel`, and every existing caller are unchanged;
`DeviceActionExecutor` passes `.flow`). On a `.flow` write the hub records `RecentWrite(device, capability,
value: the backend's as-written value, at: clock.now)` in a per-device-and-capability slot, after the backend
returns, whether or not `verify` is on. On each `stateChanged` in `DeviceHub.handle`, a slot whose capability
matches, whose `at` is within the window and whose value is `LooseValue.equal` to the event's value marks the
event as attributed and **is consumed** (one write explains one change; the settle read's duplicate of the
same value is already dropped by `only_if_changed`). `DeviceEvent.stateChanged` keeps its shape (adding a field
would touch every `switch` over the enum in three packages); the hub exposes `attributedToFlow(_ change) ->
Bool`, and `DeviceEventSource.process` asks it for registrations with the switch on **after** updating its
own `lastSeen` and stamps, so `previous_value`, `crosses_*` and `held_for` bookkeeping stay correct and only
the fire is suppressed. Both actors are in DeviceKit (ADR 0016); the hub is the only object that sees every
write and every event (ADR 0017), and `DeviceEventSource` already holds a `hub` reference, so no new seam
crosses a package.

**The window is 5 s.** HomeKit delivers a characteristic notification on the LAN in well under a second; the
adapter's settle read reconciles a missed notification 1.5 s after the write (ADR 0025 §3 note, `settleDelay`);
and the Device Action's own verify window is 5 s (PRD §7.2 A2 "within 5s", `verifyTimeout`), after which the
executor already treats a late change as "not this write's effect" (`verified: false`). Making the guard's
window the same figure means "the change this write produced" has one definition in the product; a longer
window would swallow more human changes, a shorter one would let slow bridges fire the trigger on the Flow's
own write. The window is a `DeviceHub` parameter (`flowWriteWindow`, default 5 s) on the injected clock, so
tests do not wait.

**Known miss, stated.** Attribution is by device, capability, value and time, because HomeKit does not say
who wrote a characteristic: a person who sets the same value within 5 s of a Flow's write to it is swallowed
(the children's light turned on by a child 2 s after a Flow turned it on). The inspector hint does not promise
otherwise, and the device log (ADR 0030) still records every change, so the Data tab shows what happened. A
Flow that deliberately chains on another Flow's write (ADR 0033 §7's sampler feeding "Humidity history") keeps
the switch **off**, which is the default; the switch is per trigger, so one home can have both.

**Tests, on `SimulatedBackend`** (`Tests/DeviceKitTests/Triggers/FlowWriteGuardTests.swift`, `TriggerHarness`
and `ManualClock`): a hub write with `.flow` then the backend's `stateChanged` with the same value does not fire
a trigger with the switch on and does fire one with it off; the same change 5.1 s later on the clock fires
both; a `simulate(_:)` change to a different value fires both; a `.user` write (the device page) fires both; a
same-value human change inside the window is swallowed (the documented miss, pinned so it is a choice, not a
surprise); `previous_value` of the next fire is the swallowed value; a snapped write (`.snapping(step:)`
backends) is matched by the as-written value, not the requested one.

### 8. Security and threat model

Each entry: who, what they could try, what stops it.

- **Anyone who learns the public URL** — POST to `/approvals/slack`, `/discord`, `/teams`. Every request must
  carry the vendor's signature over the exact bytes with a secret (Slack) or key (Discord, Teams) only the vendor
  holds; a forged or unsigned request is `401` after one HMAC / signature check and nothing is parsed. Unknown
  paths are `404`. 120 requests a minute, then `429`.
- **The same attacker, replaying a captured valid request** — re-send a real click. The timestamp must be within
  5 minutes; inside that, the one-time token's row is already `answered`, so the replay changes nothing and gets
  "Already answered". A captured request can never approve twice or approve something else.
- **A workspace member who is not a responder** — click Approve. The vendor's user id is checked against
  `responders`; the click is refused with an ephemeral note, counted, never acted on. A responder's compromised
  vendor account is accepted as that person: the responder list is the trust boundary, as it is for any
  chat-based approval.
- **The tunnel provider** — read or alter the request. Funnel: TLS terminates on the Mac; the relay forwards
  ciphertext. Cloudflare: TLS terminates at Cloudflare's edge, which sees the plaintext (the signed vendor payload
  and the token); the signature check still rejects alteration, and the only secret in flight is the one-time
  token, useless after one use. The guide states both. **Teams is the exception (build finding, 2026-11-30):** its
  JWT authenticates the caller but does not sign the request body, so an edge that can read the plaintext could
  alter a click. Teams therefore needs Tailscale Funnel, where TLS ends on the Mac, and Cloudflare is not
  recommended for it; the guide and the pane say so, and `tenant_id` is required on a Teams channel.
- **The LAN or a web page** — reach 8645. Never bound to anything but `127.0.0.1`; no LAN option exists. `GET` on
  a channel path is `404`; `Origin` is irrelevant because nothing is cookie- or ambient-authenticated and the
  answer bodies are empty or fixed.
- **A Flow, a template, the HTTP Request action, an MCP client** — create or answer an approval. No executor,
  filter or tool reaches `answerApproval`; the HTTP Request action can hit `127.0.0.1:8645` but has no vendor
  signing secret and no token. MCP has no approvals tool (§4(e)).
- **Data leaving the Mac** — what a vendor message carries. The rendered `title`, `body`, `labels`, the Flow
  name, "Sereno" and the token. Never a device id, run id, credential name, table name or Flow slug. The Flow
  author chose the words (PRD §5), and `$credential:` text is refused.
- **Logs and diagnostics** — learn something from the app's output. Log lines carry path, status, milliseconds
  and counts. `RuntimeStatus.approvals` and the diagnostics `approvals` block carry counts (`pending`,
  `answered_24h`, `timed_out_24h`, `refused_24h`), the listener state and the channel **kinds** with their
  enabled flags: no names, ids, hostnames or tokens. The `pending_approvals` table is never exported.
- **Secrets at rest** — find a token or signing secret. Vendor secrets are Keychain credentials by name (ADR
  0019). The approval token exists in plaintext only inside the vendor's message; the database holds its
  SHA-256. `SecretRedactor` runs on every document as before; channel configs hold no secret to redact.
- **A person at the unlocked Mac** — click Approve on the notification. Accepted by design:
  `authenticationRequired` makes the lock screen the gate, which is the ADR 0038 §5 boundary. Touch ID per click
  is the follow-up named in §4(a).

Rate limiting, caps and response hygiene are those of ADR 0026 "Hardening"; constant-time comparison is the
webhook's; nothing here loosens a rule the webhook listener already keeps.

### 9. Documents, skill, MCP, implementation seams

**Documents.** `approval` joins the `type` enum and `approved` / `denied` join the port enum of
`flow.v1.schema.json` (`format_version` stays 1: additive). `FlowValidator` checks the rules of §2 (text
required, timeout range, `on_timeout` values, `labels` length, `responders` strings), warns on an edge from a
port the type lacks as it does for Condition, and warns `approval_in_waited_flow` when a Flow containing an
Approval is the `target_flow` of a `wait` call in the same document. `FlowFormat.appMinVersion(for:)` returns
**`0.3.0`** when any action is `approval` or any Device Event has `ignore_flow_writes: true`
(`FlowFormat.approvalsAppMinVersion`), and `currentAppVersion` becomes `0.3.0`; an older build refuses such a
document with "This Flow needs Sereno 0.3.0" instead of failing to decode it. `SecretRedactor` is unchanged:
configs name a channel slug and nothing secret. Backups: `approval_channels` in (format version 4),
`pending_approvals` out (§3, §6).

**Skill** (ADR 0036, same change): `references/actions.md` becomes "The twelve actions", gains the `approval`
table of §2 with the emitted shape, the `ignore_flow_writes` row on `device_event`, and the rule "never put a
device id, a credential name or a table name in approval text; name the device with `{{ trigger.device.name
}}`"; `SKILL.md` §6 adds that an Approval never counts as the user's confirmation for a sensitive write (rule 0
applies: a Flow must not use an Approval to launder a lock write the conversation did not confirm); a new
example `references/examples/light-needs-approval.flow.json` (Porch Light: Device Event `on_off` `equals true`
with `ignore_flow_writes: true` → Device Action off → Approval "Was that you? The Porch Light just came on." →
`approved`: Device Action on; `denied`: Store `blocked_switches` `{ device, decision, decided_at }`) is
asserted by `SkillExamplesTests` like the others and lands in `Fixtures/samples/` as the dogfood Flow.

**MCP** (ADR 0039): `validate_flow` and `create_or_update_flow` accept the type through `FlowFormat.decode`
with no tool change; the `initialize` `instructions` paragraph and `list_flows` / `list_runs` results carry
`waiting` as a status value for free (`RunStatus` raw values); `runtime_status` gains the counts block of §8.
No approvals tool is added (§4(e)).

**Seams, per package** (ADR 0016; the layering check is unchanged except the CryptoKit note):

- FlowEngine: `ActionType.approval`, `Port.approved` / `.denied`, `ApprovalConfig`, `DeviceEventConfig.
  ignoreFlowWrites`, `RunStatus.waiting`, `ExecutionStatus.waiting`, `ExecutionResult` as `.completed` /
  `.suspended`, `RunStore.recordRunWaiting` / `loadRunTree`, `RunCoordinator.resume(runID:)` with the
  complete-the-tree rule, limiter release on suspension. Pure Swift, tested with `InMemoryRunStore`.
- FlowStore: migration v012 (`pending_approvals`, `approval_channels` with the seeded `mac` row, the
  `flow_versions` retention exemption); `RunRepository` waiting queries; `markInterruptedRuns` scoped to
  `running`; `builtin_flow_runs` unchanged in shape. `ApprovalRepository`, `ApprovalChannelRepository`.
- DeviceKit: `WriteOrigin`, `DeviceHub.write(…origin:)`, `RecentWrite` slots and `attributedToFlow`,
  `DeviceEventSource` guard, `DeviceActionExecutor` passing `.flow`. `SimulatedBackend` unchanged.
- FlowServices: `Approvals/` with `ApprovalCoordinator` (pending rows, timers, resume calls, counts),
  `ApprovalExecutor`, `ApprovalServer` (the listener), `ApprovalChannel` protocol with `MacApprovalChannel`,
  `SlackApprovalChannel`, `DiscordApprovalChannel`, `RecordingApprovalChannel` (Teams later), `SlackSignature`,
  `DiscordSignature` (pure functions over bytes), `ReachabilityCheck`; `AppRuntime+Approvals` (`start()`
  loads channels and re-arms pending rows after `markInterruptedRuns`, `answerApproval`, `cancelApproval`,
  `checkReachability`, `approvalChannels()` CRUD, `RuntimeEvent.approvalsChanged`). New framework use:
  CryptoKit (extending ADR 0035 §7's note).
- FlowUI: palette entry and inspector schema (`ActionSchemas.swift`), the two-port node, `waiting` rows and
  Cancel in the runs drawer, the Device Event switch, Settings › Approval channels (list, per-kind editor,
  public URL, copy controls, Check reachability, "Show me how" to the guide), all through `AppRuntime` and
  `HostServices`, no new import. Every string and layout is a D-row in `docs/DECISIONS.md` before the build.
- App: the `sereno.approval` category registered at launch; `didReceive` on the existing delegate.

## Consequences

### Positive

- A Flow can stop and ask a person, anywhere that person is, and resume minutes or days later, across a
  relaunch, with the record of who answered and when in the run tree and in every `{{ }}` downstream.
- The engine change is one new state and one resume rule derived from stored rows; no in-memory continuation
  has to survive anything, so "survives a relaunch" is a property of the store, not of luck.
- The Mac stays on loopback. The only public surface is a signed-request path family on a port that serves
  nothing else, behind a tunnel the user controls, and the user can see exactly what is published.
- The guard answers the owner's case directly and keeps every other Flow's behaviour: default off, per trigger.
- Everything is testable on a plain runner: signatures are pure functions over bytes, channels have a
  recording twin, the listener runs on port `0`, the guard runs on `SimulatedBackend` and `ManualClock`.

### Negative / risks

- A twelfth type touches every surface that enumerates the set (schema, skill, inspector, MCP instructions,
  PRD): the count tests in §1 exist because a missed surface would be a silent lie.
- A resumed run sees the stored outputs of its path, so a payload truncated at 256 KB before the pause resumes
  as its marker, and credential placeholders copied into stored outputs stay literal. Both are the existing
  rules for Send to Flow children and Test, now reachable from one more place.
- The whole run pauses at an Approval; a Flow that wants "ask, and meanwhile do something else" needs two Flows
  (Send to Flow `fire_and_forget` before the Approval), which is the ADR 0023 §1 no-join design showing.
- The guard swallows a human change to the same value within 5 s of a Flow write, by construction.
- Teams is specified and not built; a user who wants Teams first waits for the follow-up slice.
- Slack's and Discord's vendor pages move (both redirected this session); the guide carries an "as of" date
  (onboarding PRD, question 10) and the hands-on pass re-reads them.
- Through Cloudflare the provider sees the plaintext payload; the guide says so and recommends Funnel.
- The user runs a tunnel Sereno cannot see: when it stops, clicks stop arriving and approvals time out into
  their `on_timeout` port. "Check reachability" is on demand only, by design (PRD §5); the runs drawer's
  `waiting` rows and the timed-out decisions are the signal.
- `approval_channels` in backups carries channel and user ids across Macs; they are addresses, not secrets,
  and a restored channel is inert until its credentials are re-entered.

### Work breakdown (rough sizes; one `p1/<task>` branch each, in this order)

Sizes are lines including tests (S under 500, M under 1,500, L above).

1. **FlowEngine, M (~1,200)** — `approval` type, the two ports, `ApprovalConfig`, `waiting` states, the
   `ExecutionResult` cases, `resume` with complete-the-tree, limiter release, `ignore_flow_writes` field; tests.
2. **FlowStore, M (~800)** — migration v012, `ApprovalRepository`, `ApprovalChannelRepository`, run-tree load,
   `markInterruptedRuns` scoped to `running`, the `flow_versions` exemption; tests.
3. **DeviceKit, S (~400)** — `WriteOrigin`, recent-write slots, `attributedToFlow`, the source guard, the
   executor's origin; `FlowWriteGuardTests`.
4. **FlowFormat and the skill, S (~400)** — schema enums, validator rules, `0.3.0`, `actions.md`, the example,
   `SkillExamplesTests`.
5. **FlowServices, L (~2,500)** — `ApprovalCoordinator`, `ApprovalExecutor`, `ApprovalServer`, the Mac channel,
   the signature functions, the reachability check, status and diagnostics counts, `AppRuntime+Approvals`; tests
   on port `0`.
6. **FlowServices, M (~700)** — the Slack channel: post, update, inbound parse, ephemeral replies.
7. **FlowServices, M (~600)** — the Discord channel: post, PING, type 7 update, patch on timeout.
8. **FlowUI and App, L (~2,500)** — D-rows first; palette and inspector, the two-port node, drawer rows and
   Cancel, the Device Event switch, Settings › Approval channels, the `sereno.approval` category and `didReceive`.
9. **Docs, S** — PRD sentences (§11), CHANGELOG, the `CLAUDE.md` counts, one DESIGN §10 line, PLAN rows.
10. **Teams, L (~1,500), built 2026-11-30 (untried against a live tenant)** — token service, JWT verifier over
    Security, Adaptive Card, install capture, the pane's fields (FlowServices and FlowUI).

### Test plan (beyond the per-section tests above)

- `ApprovalRunTests` (FlowEngine, in-memory store): suspend → `waiting` run and execution, slot released;
  resume on `approved` routes the `approved` edges only; `denied` and `timed_out` with `on_timeout` both ways;
  complete-the-tree starts an unstarted sibling branch in edge order and never re-runs a `succeeded`
  execution; cancel, disable and delete resolve with their codes; a child Flow's Approval under a parent `wait`
  fails the parent with `flow_failed` at its timeout.
- `ApprovalCoordinatorTests` (FlowServices, `ManualClock`): a row expired across a "relaunch" (a second
  runtime over the same in-memory database) resolves at `expires_at`; a pending row re-arms; the Mac channel's
  re-post at launch; the per-Flow and per-Mac caps; one-time acceptance under two concurrent answers.
- `SlackSignatureTests`, `DiscordSignatureTests`: vectors built in the test from a known secret and key, the
  5-minute window at both edges, a body altered by one byte, a header missing.
- `ApprovalServerTests` (loopback, port `0`): `404` on unknown paths and disabled kinds, `401` on bad
  signatures, `200` empty ack for Slack before processing, PING → PONG, the global and health rate limits, the
  caps inherited from the webhook, the reachability nonce round trip, log lines carrying no token or id.
- FlowUI `ApprovalChannelsPaneTests` over stub services: copy strings built from the public URL, the check
  button's sentence, no automatic request on appear.
- Hands-on (owner): the Porch Light Flow on the real Home with the Mac channel; Funnel with Slack on his
  workspace; a relaunch while a question is open; a timeout; a replayed click from a saved request; the
  guard with a child's switch flip 2 s after the Flow's write (the documented miss, seen once on purpose).

## Alternatives considered

- **Slack reactions polling** (post, then poll `reactions.get`) — rejected by the owner: a poll loop from the
  Mac every few seconds, no signature, any member's emoji counts, no 3-second ack problem solved because there
  is no inbound request at all; it trades the tunnel for a chatty outbound loop with weaker identity.
- **Slack Socket Mode** (an app-level token, a persistent WebSocket, no public URL) — rejected by the owner:
  a long-lived connection the app must keep alive through sleep and reconnects, an app-level token in the
  Keychain with workspace-wide scope, and no equivalent for Discord without its Gateway or for Teams at all.
- **A cooldown on the trigger** ("ignore changes for N seconds after a Flow runs") — rejected by the owner for
  the guard: it swallows every change, human or not, for the window and expresses time, not provenance;
  `ignore_flow_writes` swallows only a change that matches a write the hub issued.
- **Notify with ports instead of a new type** — rejected: a Notify that sometimes pauses the run, has two
  output ports and resumes on a vendor request is a different node wearing an old name; the inspector,
  schema and skill would have to document two behaviours under one `type`, and PRD §7.2 A7's one-way Notify
  is still wanted as it is.
- **Sereno runs or installs the tunnel** — rejected: ADR 0018 forbids `Process`, agents install nothing, and
  a tunnel client embedded in the app would make Sereno the thing on the internet; the user's tunnel is a
  tool he already understands and can stop.
- **A Sereno-published Slack app** (one shared app, Sereno's own signing secret, an interactivity endpoint
  Sereno hosts) — rejected: it needs a hosted endpoint and a cloud relay to each Mac, which is PRD §17's paid
  cloud service, not the local product; the user's own Slack app keeps every secret in his workspace.
- **A blocking executor that awaits the answer in memory** — rejected: the run stays `running`, a relaunch
  aborts it with `app_restart`, and a day-long wait would hold a limiter slot; the owner asked for the engine
  that survives.
- **Three output ports** (`approved`, `denied`, `timed_out`) — rejected in §2; a field plus `on_timeout`.
- **New paths on the webhook listener (8642)** — rejected in §5: the tunnel would then be the only thing
  between the internet and `/hooks/*`.
- **`response_url` as the only Slack update path** — rejected: it expires after 30 minutes and a timeout of
  hours must still rewrite the message; `chat.update` with the bot token has no such limit.
- **Teams in the first build** — deferred in §4(d).

## PRD sentences this ADR needs (verbatim, ready to paste; applied 2026-12-06, see below)

The quoted lines below are paste-ready and run past 120 columns on purpose: the PRD's own paragraphs are single
long lines, and a wrapped paste would change its layout.

Applied 2026-12-06 (owner's approval, Jorge, 2026-12-06), item by item:

- 1. Overtaken by ADR 0042, applied 2026-12-05: the heading reads `## 7. Action specification (the 13)`.
- 2. Applied 2026-12-06: the **A9. Approval** block sits between A8 and A10, so §7.2 runs A8, A9, A10.
- 3. Overtaken by ADR 0042, applied 2026-12-05: §7.3 reads "3 triggers + 10 actions = 13 (ADR 0005 as amended by
  ADR 0040 and ADR 0042)".
- 4. Applied 2026-12-06 (T1 Config, `ignore_flow_writes`).
- 5. Applied 2026-12-06 (A5, the `waiting` sentence, before "Phase 2: persisted timers").
- 6. Applied 2026-12-06, with "LAN binding opt-in" narrowed to the Webhook trigger (ADR 0039 §1 and ADR 0040 allow
  no LAN option on 8643 and 8645).
- 7. Applied 2026-12-06 (§9.1, after the retention paragraph).
- 8. Applied 2026-12-06 (§13).
- 9. Applied 2026-12-06, reconciled: Teams was built in phase 1 with Slack and Discord (build log D3), so the
  Phase 2 bullet keeps "Deny with a reason" and Touch ID per Approve and says Teams shipped.

1. Under `## 7. Action specification (the 11)`, the heading becomes:
   `## 7. Action specification (the 12)`
2. Under `### 7.2 Actions`, after the **A8. Send to Flow** block and before `### 7.3`:
   ```
   **A9. Approval**
   - Config: `channel` (an approval channel from Settings › Approval channels; default `mac`, this Mac's notifications), `title`, `body` (templated), `timeout` (duration, `30s`…`7d`, default `10m`), `on_timeout` (`denied` | `approved`, default `denied`), `responders[]` (who may answer, per channel), `labels` (`approve`, `deny` button titles) — 2026-11-28, ADR 0040.
   - Output ports: `approved`, `denied`.
   - Emits: `{ "decision": "approved" | "denied" | "timed_out", "decided_by": { channel, id, name } | null, "decided_at", "waited_ms", "comment", "channel" }`.
   - The Run pauses as `waiting` until a person answers through the channel or the timeout passes; an answer is accepted once, from an allowed responder, within the window. Approvals are answered only by a person through a channel: never by a Flow, a template, the HTTP Request action or the MCP server.
   ```
3. `### 7.3 Counted: 3 triggers + 8 actions = 11. No others in MVP.` becomes:
   `### 7.3 Counted: 3 triggers + 9 actions = 12 (ADR 0005 as amended by ADR 0040). No others.`
4. Under `### 7.1 Triggers`, **T1. Device Event**, at the end of the Config line:
   `, \`ignore_flow_writes\` (default false; a change a Flow's own Device Action produced within 5 s does not fire — 2026-11-28, ADR 0040 §7)`
5. Under `### 7.2 Actions`, **A5. Delay**, after "Survives app restart? *MVP: no* (run marked `aborted: app_restart`)." add:
   `A Run paused at an Approval is \`waiting\`, not \`running\`, and is left alone at launch (ADR 0040 §3).`
6. Under `### 5.4 Sandbox readiness`, replace "8642 for the Webhook trigger (§7.1 T3), 8643 reserved for a future MCP socket transport (ADR 0008 keeps MCP on stdio)" with:
   `8642 for the Webhook trigger (§7.1 T3), 8643 for the MCP server (ADR 0039), 8644 for the OAuth sign-in redirect (ADR 0035), 8645 for approval answers (ADR 0040)`
   and append to the paragraph:
   `Approval buttons in Slack, Discord or Teams reach the Mac only through a public HTTPS URL the user provides by running a tunnel on this Mac (Tailscale Funnel or Cloudflare Tunnel) that forwards the \`/approvals/\` path to \`127.0.0.1:8645\`; Sereno never binds a public address, never runs or installs the tunnel, verifies every inbound request with the vendor's signature, and sends nothing to a vendor unless a Flow's Approval action says so or the user presses "Check reachability" (ADR 0040 §5–§6).`
7. Under `### 9.1 Engine tables`, after the retention paragraph ("Retention: `runs`/`action_executions` pruned …"):
   `Run statuses are \`running\`, \`waiting\` (paused at an Approval; holds no runtime slot; survives a relaunch; the only status \`markInterruptedRuns\` leaves alone), \`succeeded\`, \`failed\`, \`aborted\`. Approvals (ADR 0040): migration v012 adds \`pending_approvals\` (runtime state, never exported) and \`approval_channels\` (channel kinds, ids and credential names, never a secret; in backups since format version 4).`
8. Under `## 13. Notifications`, append:
   `A second category, \`sereno.approval\`, carries Approve and Deny actions that require an unlocked Mac (\`authenticationRequired\`); they answer the Approval action of §7.2 A9 and nothing else (ADR 0040 §4).`
9. Under `## 16. Roadmap`, **Phase 2**, the bullet "Persisted timers (Delay survives restart), notification action buttons, frames/notes." gains:
   `Approval channels: Teams (designed in ADR 0040 §4(d), built after Slack and Discord); "Deny with a reason" filling \`comment\`; Touch ID per Approve on the Mac channel.`

## Related

ADR 0005 (amended: twelve types), 0010 (the channel abstraction the Mac channel extends), 0016 and 0017
(hub-side attribution, actors), 0018 (no `Process`, no tunnel in the app), 0019 (vendor secrets as
credentials), 0020 and 0026 (the loopback listener reused, "Hardening" rules inherited), 0023 (run states,
`app_restart`, no joins, the limiter), 0025 §3–§4 (settle read and verify window behind the 5 s guard), 0028
(host seam for the pane), 0029 (backups: channels in, pending rows out), 0033 (config extension within the
fixed set as the model), 0035 (the sibling listener on 8644 and CryptoKit in FlowServices), 0036 (skill in the
same change), 0038 (Touch ID boundary; the follow-up), 0039 (MCP never touches approvals; `mcp.*` settings
precedent). D-105 (red Cancel confirms), D-129 (copy controls). PRD §3 C4, §5.4, §5.5, §6, §7, §9.1, §10,
§13, §16. `docs/plans/2026-11-28-onboarding-and-guided-tutorials.md` (the guides that carry the vendor and
tunnel steps; Chunk H).
