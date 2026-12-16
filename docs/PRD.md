# Sereno — Product Requirements Document

**Name:** Sereno (decided 2026-09-30; the working title was the `APP_NAME` placeholder)
**Automation unit:** a **Flow**
**Author:** Jorge · **Date:** 2026-09-19 · **Status:** v1 draft, decisions locked unless marked *open*

---

## 0. TL;DR

A native Mac app that brings a pro-grade automation model (a small set of composable actions, JSON events flowing between them, a node canvas UI, shareable templates) to home automation enthusiasts, with HomeKit as the first device backend, an embedded SQLite store, and a local MCP server an assistant can use to read the setup and author Flows (ADR 0039, moved into phase 1 on 2026-11-17).

Positioning: the power-user alternative to Apple Shortcuts / Home app automations. Open source (Apache-2.0).

**MVP priority order:** 1) canvas UX → 2) HomeKit reliability → 3) action reliability. Everything else (community library, iOS, cloud services) is phase 2+. Dashboards (ADR 0031) and the local MCP server (ADR 0039) were moved into phase 1.

**Build order:** Phase 0 UI/UX deep-dive with HTML/JS mockups → Phase 1 MVP in Swift.

---

## 1. Decisions log (locked in the scoping conversation)

| # | Decision | Rationale |
|---|----------|-----------|
| D1 | Native Swift/SwiftUI app. Mac Catalyst target (required for HomeKit; see §3). | HomeKit is Apple-platform-only; native gives the fluidity required. |
| D2 | Embedded SQLite as the only datastore. Postgres = optional future connector. | Zero-install consumer app. |
| D3 | JSON event passed between actions; upstream steps referenced via template syntax `{{ step_slug.field.path }}`. Slugs are renamable; minimal filter set (defaults, formatting). | Proven in pro automation tools. |
| D4 | Autocomplete for step references is a first-class UI feature, populated from real data of the last test run. | The "reference previous steps" UX enthusiasts know from pro automation tools is a must-have. |
| D5 | Exactly 13 action types (§7): the MVP's 11, Approval (ADR 0040) and Run Command (ADR 0042). The set stays closed; there is no plugin mechanism and no scripting language. | Minimalism: a few building blocks an enthusiast learns in an afternoon. |
| D6 | Send to Flow supports both *wait for result* and *fire-and-forget*, with a depth limit for loop safety. | |
| D7 | HomeKit is the only shipped device backend. Device Abstraction Layer (DAL) designed now so Home Assistant and Matter can be added later. | HA is the most requested future backend. |
| D8 | MCP server: Streamable HTTP on `127.0.0.1:8643` inside the app, one local client authenticated by a bearer token kept in the Keychain, read and author only; moved up to the end of phase 1 (ADR 0039, which supersedes ADR 0008's "phase 2, local stdio only"). | Remote = auth + exposure; remote MCP stays the phase-3 cloud service (§17). A stdio server is a child process of the client, which the app cannot be and may not spawn. |
| D9 | Community sharing: phase 2. Versioned Flow export format ships in MVP. | Export format underpins both sharing and MCP. |
| D10 | Notifications: macOS local only in MVP. Notify action is channel-based for future push/iOS. | |
| D11 | Apache-2.0. No Mac App Store for MVP. MVP user = author, dev-signed builds. | See §3 for the signing constraint this creates. |
| D12 | Simple marketing site at end of MVP. Future revenue: open-core + optional paid cloud services (§17). | |
| D13 | Phase 0: HTML/JS interactive mockups to finalize UI/UX before any SwiftUI canvas code. | Nail the design cheaply first. |

---

## 2. Problem, users, goals

### 2.1 Problem
Apple Home automations and Shortcuts are shallow: limited conditions, no data transforms, no HTTP-in/out, no persistence, no debugging, no versioning. Home Assistant is powerful but heavy, YAML-centric, and not Mac-native. Power users on Apple platforms have no fluid, visual, programmable automation tool.

### 2.2 Users
- **MVP:** the author (security engineer, developer background, HomeKit household, always-on Mac).
- **v1 public:** Apple-ecosystem power users comfortable with JSON and HTTP; Shortcuts users who've hit the ceiling; developers who want Claude to build their automations.
- **Non-users (for now):** people who need a wizard-only, no-JSON experience.

### 2.3 Goals
1. Build any automation on a visual canvas with a small vocabulary of actions.
2. React to HomeKit state changes and control HomeKit devices reliably.
3. Persist sensor data locally without external services (replaces author's existing cloud pipeline: a phone shortcut posting to a cloud function that appends a CSV in a cloud drive).
4. Feel like a top-tier native Mac app: fast, fluid, keyboard-first, right-click everywhere, light and dark.
5. Be easy to contribute to.

### 2.4 Non-goals (MVP)
No iOS app, no cloud sync, no accounts, no remote MCP, no community library UI, no App Store, no device pairing (users pair in Apple Home), no non-HomeKit backends. (Dashboards, ADR 0031, and the local MCP server, ADR 0039, were moved into phase 1.)

---

## 3. Hard platform constraints (verified 2026-09; re-verified 2026-09-19 — see `docs/research/2026-09-19-homekit-catalyst-verification.md`)

**C1 — HomeKit on macOS is Mac Catalyst only.** Apple DTS: "HomeKit is an outlier in that it's supported on the Mac but only for Mac Catalyst apps." There is no AppKit-native HomeKit API. Consequence: the app is a Mac Catalyst target built with SwiftUI, using the `.mac` idiom ("Optimize interface for Mac") so controls render natively. An AppKit bundle loaded at runtime can provide `NSStatusItem` menu bar, `NSWindow` tweaks, etc. (established pattern in HomeClaw / HomeKitMCP open-source projects).

**C2 — The HomeKit entitlement is not permitted in Developer ID (notarized) builds.** Only development signing or Mac App Store distribution. Consequences:
- MVP: author runs a development-signed build (paid or free Apple developer account; free accounts have 7-day re-sign limits — a paid account is recommended).
- Open-source users: build from source with their own Team ID (`Local.xcconfig`, gitignored). Document this prominently.
- Non-developer public distribution: requires Mac App Store (sandboxed) — phase 3 decision. Design so sandboxing is not a rewrite (see §5.4).

**C3 — Catalyst HomeKit lacks `addAndSetupAccessories`.** Users pair accessories in Apple Home; Sereno reads and controls only. Not a product problem. *Update 2026-09-19:* Apple's documentation lists `HMAccessorySetupManager` (the modern pairing API) as available on Mac Catalyst from 27.0 — unannounced and untested. MVP keeps "no device pairing" (§2.4); Phase 1 includes a time-boxed spike after checkpoint (b) to test it, and §2.4 is revisited only if the spike succeeds. *Spike result 2026-09-30 (macOS 27.0.1):* the class resolves at runtime on Catalyst but `performAccessorySetup` fails with `NSCocoaErrorDomain 4099` (no helper service); §2.4 stands. Re-test with the macOS 27 SDK and at macOS 28 (`docs/research/2026-09-30-hmaccessorysetupmanager-catalyst-spike.md`).

**C4 — Always-on requirement.** Flows run only while the app process is alive. The Mac must be awake/on (or a dedicated Mac mini "hub"). App supports launch-at-login, menu-bar-resident mode, and warns if System Settings allow sleep. The legacy Home architecture was retired by Apple in February 2026 across all platforms; assume the new architecture only (floor macOS 13.1; macOS 27 is current as of 2026-09-19). A HomeKit home hub (Apple TV/HomePod) is still recommended for remote and hub-dependent accessories.

**C5 — HomeKit permission prompt.** First launch prompts for Home access; provide a recovery path (System Settings › Privacy & Security › HomeKit).

**Fallback if C2 becomes unacceptable:** speak HAP directly to accessories (Home Assistant's `homekit_controller` approach), bypassing Apple's framework. Rejected for now: requires accessories to be unpaired from Apple Home. Keep the DAL abstract enough to make this an adapter later.

---

## 4. Phase 0 — UI/UX deep-dive (before Swift canvas work)

**Goal:** finalize the canvas UI/UX with cheap, throwaway, interactive HTML/JS mockups so the SwiftUI implementation is a port, not a design exercise.

### 4.1 Deliverables
1. `mockups/01-canvas.html` — the main editor: canvas, node rendering, edges, pan/zoom, selection, drag, connect, delete, context menus, keyboard shortcuts (§11.5), inspector panel, dark/light toggle. Plain HTML + CSS + vanilla JS (or a single small lib); no build step.
2. `mockups/02-inspector-autocomplete.html` — the action config editor with `{{ }}` autocomplete (§11.7): typing `{{` opens a searchable tree of upstream steps and fields from sample event data.
3. `mockups/03-run-and-events.html` — run log, event viewer (input/output JSON per step), test-run-single-action flow, error state on a node.
4. `mockups/04-flows-list-and-devices.html` — Flow list/sidebar, device browser, settings shell.
5. `mockups/DESIGN.md` — the resulting design spec: spacing/typography/color tokens for both themes, node anatomy, interaction rules, animation timings, the final keyboard map, and a list of every context-menu item. This file becomes the source of truth for the SwiftUI build.

### 4.2 Exit criteria
- Author can build a 10-step sample Flow in the mockup without touching the mouse for configuration, and without touching the keyboard for layout.
- Every interaction in §11 is demonstrated or explicitly cut.
- `DESIGN.md` is signed off; issues opened for each SwiftUI component.

### 4.3 Reference points (study, don't copy)
Node-based automation editors (node layout, event references, test-run per action), Apple Shortcuts (Mac-native feel, light/dark), Node-RED (edge routing), Figma/Freeform (canvas physics), Xcode/Linear (keyboard-first, command palette).

---

## 5. Architecture

### 5.1 Process model
Single Catalyst app process, three logical layers as separate Swift packages (local SPM packages in the repo, so each is independently testable and contributable):

```
Sereno.app (Catalyst, SwiftUI UI)
├── FlowUI          — canvas, inspector, run viewer, settings (SwiftUI + UIKit/Core Animation for the canvas)
├── FlowEngine      — Flow model, template language, scheduler, runner, run logs (pure Swift, no UI, no HomeKit)
├── FlowStore       — SQLite access, migrations, Store action tables, event history (GRDB.swift, ADR 0014)
├── DeviceKit       — Device Abstraction Layer protocols + HomeKitAdapter (only package that imports HomeKit)
├── FlowFormat      — export/import JSON schema, codecs, validation (pure Swift; shared by the MCP server, ADR 0039)
├── DocsKit         — the bundled Docs pages: front matter, Markdown block model, links, search (pure Swift; ADR 0043)
└── macOSBridge     — AppKit bundle: menu bar item, native window/menu extras (loaded via Bundle at runtime)
```

Rules: `FlowEngine` and `FlowFormat` must compile and test on macOS without Catalyst or HomeKit (CI runs them as plain `swift test`). Only `DeviceKit/HomeKitAdapter` imports `HomeKit`.

### 5.2 Runtime
- App launches → restores Flows from SQLite → `DeviceKit` connects to HomeKit and subscribes to characteristic notifications → `FlowEngine` registers triggers → runs execute on a serial-per-Flow actor with a global concurrency cap (default 8).
- Menu-bar mode: main window can close; process stays resident. Launch at login via `SMAppService`.
- Structured logging via `os.Logger` with subsystem per package; a "Diagnostics" export bundles logs + Flow JSON + device snapshot (with secrets redacted).

### 5.3 Concurrency
Swift 6 strict concurrency. `FlowEngine` is actor-based: `FlowRunner` actor per Flow; `Scheduler` actor; `DeviceHub` actor in DeviceKit. Cancellation propagated via structured concurrency; a Delay is a cancellable `Task.sleep`.

### 5.4 Sandbox readiness
Don't require sandbox in MVP, but: no writes outside the app container except user-chosen export paths (security-scoped bookmarks); no shelling out: the app never creates a process (`Process`, `NSTask`, `posix_spawn` and the like are forbidden), with one exception, the Run Command action (§7.2 A10), which runs only an executable file the user placed in Sereno's Application Scripts folder, through Apple's `NSUserUnixTask` in the AppKit bridge, after the owner approved that file's exact contents (ADR 0042); the app never writes to that folder; network via `URLSession` only; local listeners bound to loopback by default on fixed, documented ports — 8642 for the Webhook trigger (§7.1 T3), 8643 for the MCP server (ADR 0039), 8644 for the OAuth sign-in redirect (ADR 0035), 8645 for approval answers (ADR 0040) — LAN binding opt-in for the Webhook trigger only (edited 2026-09-30, ADR 0020; ports edited 2026-12-06). This keeps a future App Store build feasible. Approval buttons in Slack, Discord or Teams reach the Mac only through a public HTTPS URL the user provides by running a tunnel on this Mac (Tailscale Funnel or Cloudflare Tunnel) that forwards the `/approvals/` path to `127.0.0.1:8645`; Sereno never binds a public address, never runs or installs the tunnel, verifies every inbound request with the vendor's signature, and sends nothing to a vendor unless a Flow's Approval action says so or the user presses "Check reachability" (ADR 0040 §5–§6). Docs pages are the repository's Markdown files under `docs/guides/`, copied read-only into the app bundle at build time; the app never downloads documentation, never loads a remote image, never interprets HTML in a page and opens an external link only in the user's browser after a click (ADR 0043).

### 5.5 Secrets
Credentials for HTTP actions (API keys, bearer tokens) live in a **Credentials** store backed by Keychain, referenced from actions as `{{ credentials.name }}`. Never written to SQLite, run logs, or exports.

---

## 6. Core concepts

| Concept | Definition |
|---------|-----------|
| **Flow** | A directed graph of Actions. Belongs to one home. Has a name, slug (unique within its home), description, enabled flag, version (integer, bumps on save), tags. |
| **Action** | A node. Has a type (one of 13, §7), slug (unique within Flow, auto-derived from name, renamable), config (typed per action), position (x, y), optional notes. |
| **Edge** | Directed connection A → B. Conditions/branches use labeled output ports (`true`/`false`, `matched`/`unmatched`). |
| **Event** | An immutable JSON object emitted by an Action when it completes. Downstream actions receive the *full chain* of upstream events, addressed by slug. |
| **Run** | One execution of a Flow from a trigger, with a tree of Action Executions, each recording input, output, status, duration, error. |
| **Device** | A DAL entity with a stable ID, name, home, room, type, and a set of typed **Capabilities** (e.g., `on_off`, `brightness`, `temperature`, `motion`, `lock`). |
| **Credential** | Named secret in Keychain. |
| **Template** | The Flow export JSON (§10). |

### 6.1 Event addressing
Every action's output is stored under its slug. A downstream action's template context is:
```
{
  "<slug>": <that action's output event>,   // for every upstream action on the path
  "trigger": <alias of the triggering action's event>,
  "flow": { "name", "slug", "home", "home_id", "run_id", "started_at" },
  "now": <ISO-8601>, "credentials": <opaque; resolved at send time>,
  "env": { "timezone", "sunrise", "sunset" }
}
```
Only actions on the executed path are addressable; referencing a non-executed branch yields `null` (and a validation warning at edit time).

---

## 7. Action specification (the 13)

Common to all: `name`, `slug`, `notes`, `enabled`, `on_error` (`stop` | `continue` | `retry {count, backoff}`), `timeout_seconds`. Every action emits exactly one event or an error. Errors are events too (`{ "error": { "code", "message", "action" } }`) routed to an optional `error` output port on every action.

### 7.1 Triggers (no inputs; start a Run)

**T1. Device Event**
- Config: `device_id` (one device, or `"any"` for every device that reports `capability` — 2026-10-31, ADR 0032 §2), `capability`, `condition` (`changed` | `equals` | `greater_than` | `less_than` | `between` | `crosses_above` | `crosses_below`), `value(s)`, `debounce_ms` (default 0), `only_if_changed` (default true), `ignore_flow_writes` (default false; a change a Flow's own Device Action produced within 5 s does not fire — 2026-11-28, ADR 0040 §7).
- Emits: `{ "device": { id, name, room, type }, "capability", "value", "previous_value", "changed_at" }`.
- Reliability: subscription re-established on HomeKit reconnect; missed transitions during reconnect are reconciled by state diff (emit if value differs from last known).

**T2. Schedule**
- Config: `mode` (`cron` | `interval` | `daily_at` | `sunrise` | `sunset`), `expression`, `offset_minutes` (for solar), `timezone` (default system), `days_of_week` filter. Solar modes use the location in Settings › General (latitude/longitude, prefilled from the Mac's time zone and labelled approximate; editable by hand; a "Use my location" button fills it through CoreLocation) — 2026-09-30, ADR 0024.
- Emits: `{ "scheduled_for", "fired_at", "mode" }`.
- Reliability: missed schedules while app was down are *not* replayed by default (`catch_up: false` option exists, max 1 replay).

**T3. Webhook**
- Config: `path` (auto-generated slug, editable), `secret` (auto-generated; checked as `X-Sereno-Secret` header or `?secret=`), `methods` (default `POST`), `respond_with` (`202 immediately` | `wait for flow result`, timeout 30s).
- Server: loopback + LAN binding option (`127.0.0.1` default; `0.0.0.0` opt-in with warning); single `URLSession`-free lightweight server (`Network.framework` `NWListener`); port configurable (default 8642). No TLS in MVP.
- Emits: `{ "method", "path", "headers", "query", "body" (parsed JSON if content-type JSON, else string), "received_at" }`.
- Test listener (ADR 0046): the trigger's inspector can listen for ten minutes, even while the Flow is off; requests are shown with Sereno's answer and the true reason for a refusal, kept in memory only with credentials masked, and run nothing unless the Flow is enabled. One can become the inspector's sample event. The network binding is unchanged.
- Responses (ADR 0046 §10, added 2026-12-15): `202 {"run_id"}` when the Flow starts, `200` with the Flow's returned value when waiting, `200 {"captured": true}` for a test listener's capture; every error is an RFC 9457 `application/problem+json` body with no detail that reveals whether a path exists or why a secret failed, and a missing secret, a wrong secret and an unknown path get the same `401`.

### 7.2 Actions

**A1. HTTP Request**
- Config: `method`, `url`, `headers` (templated), `query`, `body` (raw / JSON / form), `content_type`, `follow_redirects`, `timeout`, `retry` (count, backoff), `insecure_tls` (off, warned).
- Emits: `{ "status", "headers", "body" (parsed JSON when possible, else string), "duration_ms" }`.
- Non-2xx is *not* an error by default (`fail_on_status: 4xx,5xx` optional).

**A2. Device Action**
- Config: `mode` (`set` | `get`, default `set`), `device_id` (or `device_ids[]`), `capability`, `value` (templated), `verify` (read back after write, default true), `transition_ms` if capability supports. In `get`, `value`, `verify` and `transition_ms` do not apply and `device_id` accepts `"any"` (every device that reports `capability`) — 2026-11-05, ADR 0033.
- Emits: `set`: `{ "device", "capability", "requested_value", "confirmed_value", "verified": bool, "latency_ms" }`. `get` with one `device_id`: a reading `{ "device": { id, name, room, type }, "capability", "capability_name", "value", "value_text", "previous_value", "observed_at", "error" }` (`error` is null on a successful reading). `get` with `device_ids[]` or `"any"`: `{ "capability", "capability_name", "readings": [ reading, … ], "count", "failed_count", "observed_at" }`.
- Reliability: write → wait for characteristic notification or read-back within 5s → `verified`. Unreachable device = error event with `code: "device_unreachable"`. `get` with one `device_id`: a read that fails or exceeds 5s fails the action. `get` with `device_ids[]` or `"any"`: a read that fails or exceeds 5s gives that reading a null `value` and an `error`, and the action still succeeds. The last known value is never substituted for a reading.

**A3. Condition**
- Config: `rules[]` each `{ left (template), operator, right (template) }`, `match` (`all` | `any`); operators: `==, !=, >, >=, <, <=, contains, starts_with, ends_with, matches_regex, is_null, is_not_null, in`.
- Output ports: `true`, `false`.
- Emits: `{ "result": bool, "rules": [ {left_value, right_value, passed} ] }`.

**A4. Transform**
- Config: `mode` (`build` | `extract` | `pick`), `template` — for `build`, a JSON document where any string value can be a template; for `extract`, a single expression; for `pick`, a list of paths.
- Emits: the constructed JSON.
- Explicitly *no* scripting language in MVP. Loops/maps: provide `{{ list | map: "path" }}`, `{{ list | filter: "path == value" }}`, `{{ list | first }}`, `{{ list | count }}` filters (§8).

**A5. Delay**
- Config: `duration` (templated; `30s`, `5m`, `2h`, or seconds integer), `until` (ISO time, alternative).
- Emits: `{ "delayed_ms", "resumed_at" }`. Survives app restart? *MVP: no* (run marked `aborted: app_restart`). A Run paused at an Approval is `waiting`, not `running`, and is left alone at launch (ADR 0040 §3). Phase 2: persisted timers.

**A6. Store**
- Config: `table` (created on first write; name slug), `row` (JSON built from templates), `mode` (`insert` | `upsert` with `key_fields[]`), `each` (optional; a template that renders to an array of at most 1 000 elements; `row` is written once per element with `item` bound to it, all rows in one transaction — 2026-11-05, ADR 0033 §4).
- Emits: `{ "table", "row_id", "inserted_at" }`; with `each`, also `"row_ids"` and `"count"` (`row_id` is the last row).
- Tables are user tables in SQLite with a JSON column plus auto-extracted indexed columns for top-level scalar fields (`generated columns`). See §9.3.

**A7. Notify**
- Config: `channel` (MVP: `macos`), `title`, `body`, `sound`, `actions[]` (button labels; clicking emits into a Webhook-like *notification response* — *phase 2*).
- Emits: `{ "channel", "delivered": bool, "notification_id" }`.

**A8. Send to Flow**
- Config: `target_flow`, `payload` (JSON template), `mode` (`wait` | `fire_and_forget`). The common `timeout_seconds` bounds `wait` mode (D-32, 2026-09-28).
- `wait` mode emits the target Flow's designated **Return** value (a Flow may mark one action's output as its return; default = last completed action). `fire_and_forget` emits `{ "run_id" }`.
- Loop safety: max call depth 8; a Flow cannot `wait`-call itself; cycles detected at save time (warning) and at run time (hard stop).

**A9. Approval**
- Config: `channel` (an approval channel from Settings › Approval channels; default `mac`, this Mac's notifications), `title`, `body` (templated), `timeout` (duration, `30s`…`7d`, default `10m`), `on_timeout` (`denied` | `approved`, default `denied`), `responders[]` (who may answer, per channel), `labels` (`approve`, `deny` button titles) — 2026-11-28, ADR 0040.
- Output ports: `approved`, `denied`.
- Emits: `{ "decision": "approved" | "denied" | "timed_out", "decided_by": { channel, id, name } | null, "decided_at", "waited_ms", "comment", "channel" }`.
- The Run pauses as `waiting` until a person answers through the channel or the timeout passes; an answer is accepted once, from an allowed responder, within the window. Approvals are answered only by a person through a channel: never by a Flow, a template, the HTTP Request action or the MCP server.

**A10. Run Command**
- Config: `command` (the slug of an executable file in Sereno's Application Scripts folder, `~/Library/Application Scripts/<bundle id>/`; the file name is the slug), `params` (values for the parameters the file's `# sereno:` header declares; templated; typed and checked; a value never starts with `-`; never a credential) — 2026-12-05, ADR 0042.
- Emits: `{ "command", "params", "exit_code", "output" (parsed JSON, text or null, per the header), "stderr", "stderr_truncated", "duration_ms", "started_at", "file_sha256" }`.
- Runs only a file the owner approved with Touch ID or the account password in Settings › Commands; a changed file is refused until approved again. No shell, no stdin, no environment from Sereno; stdout capped at 1 MiB; default timeout 120 s; one run at a time per command. Sereno never adds, changes or approves a command on behalf of a Flow, an import or the MCP server.

### 7.3 Counted: 3 triggers + 10 actions = 13 (ADR 0005 as amended by ADR 0040 and ADR 0042). No others.

---

## 8. Template language

Deliberately tiny. Implemented in `FlowEngine/Template` as a hand-written lexer/parser (no third-party Liquid engine; no JS).

- Delimiters: `{{ expression }}`. Outside delimiters is literal text. A field whose entire value is one `{{ }}` yields the typed JSON value (object/array/number/bool), not a string.
- Path expressions: `slug.field.sub[0].name`; bracket for odd keys `slug["content-type"]`.
- Literals: strings `'x'` / `"x"`, numbers, `true/false/null`.
- Operators (for Condition and inline): `== != > >= < <= && || !`, `+ - * /` on numbers, `+` on strings.
- Filters with `|`: `default: x`, `round: n`, `format_date: "yyyy-MM-dd HH:mm"`, `to_number`, `to_string`, `upper`, `lower`, `trim`, `json` (serialize), `parse_json`, `count`, `first`, `last`, `join: ", "`, `map: "path"`, `filter: "expr"`, `sum`, `avg`, `min`, `max`, `keys`, `values`.
- Errors: unknown slug/path → `null` (with edit-time warning); type mismatch in filter → action error `template_error` with position.
- Every action config field is validated at edit time against the *last known* event shapes; UI shows unresolved references in amber.

---

## 9. Data (SQLite)

### 9.1 Engine tables
```
flows(id, home_id, slug, name, description, enabled, version, created_at, updated_at, tags JSON, UNIQUE(home_id, slug))  -- ADR 0041
homes(id, name, is_primary, removed_at, updated_at)                  -- ADR 0041
actions(id, flow_id, slug, type, name, config JSON, position_x, position_y, notes, enabled, UNIQUE(flow_id, slug))
edges(id, flow_id, from_action_id, from_port, to_action_id)
flow_versions(id, flow_id, version, snapshot JSON, saved_at)         -- undo/history, keep last 50
runs(id, flow_id, flow_version, trigger_action_id, status, started_at, finished_at, error JSON)
action_executions(id, run_id, action_id, status, input JSON, output JSON, error JSON, started_at, finished_at, attempt)
devices_cache(id, backend, name, room, type, capabilities JSON, last_seen, reachable, home_id)
device_state_log(id, device_id, capability, value JSON, observed_at)  -- ring buffer, default 30 days
credentials(name, keychain_ref)                                       -- name only; secret in Keychain
settings(key, value JSON)
dashboards(id, slug UNIQUE, name, description, definition JSON, created_at, updated_at, home_id)  -- ADR 0031; home_id NULL = all homes (ADR 0041)
```
Retention: `runs`/`action_executions` pruned by age (default 30 days) and size (default 500 MB). Large event payloads (>256 KB) are truncated with a marker.

Run statuses are `running`, `waiting` (paused at an Approval; holds no runtime slot; survives a relaunch; the only status `markInterruptedRuns` leaves alone), `succeeded`, `failed`, `aborted`. Approvals (ADR 0040): migration v012 adds `pending_approvals` (runtime state, never exported) and `approval_channels` (channel kinds, ids and credential names, never a secret; in backups since format version 4).

Device log (ADR 0030, D-57): migration `v005_device_log` added `device_state_log.previous` and `.kind`,
`devices_cache.removed_at` and the view `builtin_device_events` (the log joined to `devices_cache`). Settings
`device_log.enabled` (true), `device_log.retention_days` (30), `device_log.max_bytes` (512 MiB) and
`device_log.excluded_capabilities` (none) control it.
The Data tab shows the view read-only as Built-in › Device events.

Run views: migration v010 adds the read-only views `builtin_flow_runs` (one row per run: Flow and trigger names,
status, timestamps, duration, the engine's error code and message, step and retry counts, the failed step) and
`builtin_flows` (one row per Flow: trigger type, last run, runs and failures in the last 24 h); neither exposes
step input or output, action config, or a Flow's description or tags. The Data tab shows them read-only as
Built-in › Flow runs and Built-in › Flows; dashboards and query mode read them, never `runs` or
`action_executions` directly.

Dashboards (ADR 0031): migration `v006_dashboards` adds the `dashboards` table and
`meta_user_tables.retention_days` (per-table retention, ADR 0032).

### 9.2 Migrations
Numbered SQL migrations in `FlowStore/Migrations`, applied at launch, tested in CI against a fixture DB from each prior release.

### 9.3 User tables (Store action)
`user_<table>` with `(id INTEGER PK, data JSON, created_at, updated_at)` plus generated virtual columns (indexed) for top-level scalar keys, each added when its key first arrives with a scalar value; the first scalar's type fixes the column's type, and existing or declared columns are never altered. A **Data** tab in the UI (spec: `docs/DESIGN.md` §10; D-33, 2026-09-28): an overview table of user tables (rows, size, last write, created, written-by), "New table…" and "Import…" (CSV/JSON with preview and inferred types); per table a grid with per-column filters, quick search, multi-column sort, show/hide/reorder/pin columns, density, resizable columns, row detail, multi-row copy and delete, CSV/JSON export of filtered or all rows, and a query mode running read-only `SELECT` against `user_*` tables with schema-aware autocomplete. Dashboards over user tables and the built-in views ship in Phase 1 slice 8 (ADR 0031); saved queries remain Phase 2.

### 9.4 Location
`~/Library/Application Support/Sereno/app.sqlite` (WAL mode). Backup = "Export everything" (Flows + user tables) to a folder.

---

## 10. Flow export format (`.flow.json`)

Ships in MVP; is the contract for sharing (phase 2) and for the MCP server (ADR 0039).

```json
{
  "format": "sereno.flow",
  "format_version": 1,
  "flow": { "slug": "...", "name": "...", "description": "...", "tags": [] },
  "actions": [ { "slug": "...", "type": "device_event", "name": "...", "config": {}, "position": {"x":0,"y":0}, "notes": "" } ],
  "edges": [ { "from": "slug", "port": "default", "to": "slug" } ],
  "device_refs": { "living_room_lamp": { "type": "light", "capabilities": ["on_off","brightness"], "hint": "Living Room Lamp" } },
  "credential_refs": ["openweather_key"],
  "requires": { "app_min_version": "0.1.0", "backends": ["homekit"] }
}
```
- Device references in configs are symbolic (`$device.living_room_lamp`), resolved on import via a **mapping sheet** ("Living Room Lamp → pick one of your lights"). Same for credentials.
- Import validates schema, unknown action types, template syntax, and cycles; shows a diff if a Flow with the same slug exists.
- Export never includes secrets, run history, or raw device IDs.
- JSON Schema published at `FlowFormat/Schema/flow.v1.schema.json`.

---

## 11. Canvas UI/UX specification

This section is the product. Phase 0 mockups refine it; Phase 1 implements it.

### 11.1 Window layout
```
┌───────────────────────────────────────────────────────────────┐
│ Toolbar: [Flows ▾] [name ✎] [●enabled] [Run ▶] [Test] [Share] │
├───────────┬───────────────────────────────────┬───────────────┤
│ Sidebar   │ Canvas                             │ Inspector     │
│ Flows     │ (infinite, pan/zoom, minimap)      │ (selected     │
│ Devices   │                                    │  action)      │
│ Data      │                                    │               │
│ Runs      │                                    │               │
├───────────┴───────────────────────────────────┴───────────────┤
│ Bottom drawer: Run log / Event viewer (collapsible, resizable) │
└───────────────────────────────────────────────────────────────┘
```
Sidebar and inspector collapsible (⌘1, ⌘2). Bottom drawer toggles with ⌘J. All panes remember size per window.

### 11.2 Node anatomy
- Rounded card, left color stripe by action category (trigger / device / logic / data / io), icon, name (editable inline on double-click), one-line subtitle summarizing config (e.g., "Living Room Motion · changed"), status badge (last run: ok / error / never), disabled = 50% opacity + dashed border.
- Ports: one input (top), one or more outputs (bottom) with labels for Condition (`true`/`false`) and the optional `error` port (shown on hover or when connected).
- Widths fixed (280pt), height content-driven; text truncates with middle ellipsis.

### 11.3 Canvas interactions
- **Pan:** two-finger scroll, space+drag, middle-drag. **Zoom:** pinch, ⌘+scroll, ⌘+/⌘−, ⌘0 fit, ⌘⇧0 100%. Zoom around cursor. 10%–300%.
- **Select:** click; ⇧click add; drag-marquee; ⌘A all. Selection outline uses accent color; multi-select shows count in inspector.
- **Move:** drag selection; arrow keys nudge 1pt, ⇧arrow 10pt; snap-to-grid (8pt) toggleable; smart alignment guides against neighbors.
- **Connect:** drag from output port to input port (or to empty space → opens "add action" palette and auto-connects); hover highlights valid targets; drop on node body connects to its input.
- **Insert between:** drag a node onto an existing edge to splice it in. ⌥-drag from a port creates a new connected node via palette.
- **Add action:** ⌘K opens a command palette (fuzzy: actions, Flows, devices, commands); double-click empty canvas opens add-action palette at that point; drag from a left-rail "action tray" also supported.
- **Delete:** ⌫/⌦ removes selection; edges through a deleted node are *reconnected* (A→B→C, delete B → A→C) unless ⇧ held.
- **Duplicate:** ⌘D; copy/paste ⌘C/⌘V works across Flows and as JSON text on the clipboard (paste into a text editor gives valid export JSON fragments; pasting such JSON creates nodes).
- **Undo/redo:** ⌘Z/⇧⌘Z for every graph and config change, unlimited within session, coalesced typing.
- **Group/annotate:** frames (⌘G) and sticky notes (N) — *stretch for MVP*.
- **Minimap:** bottom-right, click to jump, hidden below 600pt canvas width.
- **Auto-layout:** ⇧⌥L tidies the selection (or whole Flow) top-down.

### 11.4 Context menus (right-click / ctrl-click / long-press on trackpad)
- **Node:** Run from here · Test this action · Edit name · Duplicate · Disable/Enable · Copy · Copy as JSON · Set as Flow return · Add note · Delete · (Device actions) Open device.
- **Edge:** Insert action… · Delete edge.
- **Canvas:** Add action… · Paste · Select all · Fit to screen · Auto-layout · Toggle grid · Toggle minimap.
- **Port:** Connect to… (searchable list).
- **Sidebar Flow:** Run · Enable/Disable · Duplicate · Export… · Rename · Delete.

### 11.5 Keyboard map (initial; Phase 0 finalizes)
| Keys | Action |
|------|--------|
| ⌘K | Command palette |
| ⌘N | New Flow |
| ⌘S | Save (autosave is on; ⌘S bumps version + snapshot) |
| ⌘R | Run Flow now (synthetic trigger event) |
| ⌘⇧R | Test selected action with last event |
| ⌘E | Enable/disable selected |
| ⌘J | Toggle run/event drawer |
| ⌘1 / ⌘2 | Toggle sidebar / inspector |
| ⌘F | Find in Flow (nodes by name/config) |
| ⌘⇧F | Find across all Flows |
| ⌘L | Focus name field of selected node |
| Enter | Open inspector focus on selected node |
| Esc | Deselect / close palette / blur |
| Tab / ⇧Tab | Next / previous node in graph order |
| ⌘↑ / ⌘↓ | Jump to upstream / downstream node |
| ⌘⇧E | Export Flow |
| ⌘, | Settings |

All shortcuts appear in menus (Catalyst `UIMenuBuilder`) so they are discoverable and rebindable via System Settings.

### 11.6 Inspector
- Header: type icon, name, slug (editable, shows validation), enabled toggle.
- Config form generated from a per-action schema (labels, help text, defaults). Text fields that accept templates get a monospace "template" mode with syntax highlighting and inline pill rendering of `{{ }}` references (pill shows resolved sample value on hover).
- "Sample event" section: the last input event to this action (from the last run/test), collapsible JSON tree with copy-path on click (inserts `{{ path }}` into the focused field).
- Footer: Test this action (uses last input), On error policy, Timeout.

### 11.7 Reference autocomplete
- Typing `{{` in any template field opens a popover: fuzzy-searchable tree of upstream slugs → fields, populated from the most recent events (falls back to declared output shape when no run exists).
- Arrow keys navigate, Enter inserts `{{ slug.path }}`, `.` drills in, Esc closes. Shows the sample value and type next to each field.
- Invalid/unknown references render amber; references to non-executed branches render grey with a tooltip.

### 11.8 Runs and events drawer
- Left: list of runs (status, trigger, time, duration). Right: for the selected run, the executed path highlighted on the canvas; each node shows a mini status; clicking a node shows Input / Output / Error tabs with JSON viewer (search, collapse, copy).
- Live: a running Flow animates edge flow and node spinners; the drawer streams.
- Filters: status, date, action type. "Re-run with this event" on any run.

### 11.9 Devices view
- Table: name, room, type, capabilities, reachable, last value; live-updating. Search and filter by room/type. Click → detail with current characteristic values, a manual control panel (for testing), and "Create Flow from this device" (pre-adds a Device Event trigger).

### 11.10 Theming
- Full light/dark following system, with manual override. Semantic color tokens (`surface`, `surfaceRaised`, `border`, `textPrimary`, `accent`, category colors) defined once in an Asset Catalog and mirrored in `DESIGN.md`. Respect Reduce Motion and Increase Contrast. Accent follows system accent color by default.

### 11.11 Performance targets
- 120 Hz-smooth pan/zoom with 500 nodes and 800 edges on an M-series Mac; hit-testing < 1 ms; first paint of a 100-node Flow < 100 ms.
- Implementation note: the canvas is a `UIView` with `CALayer`-per-node (or a Metal/Core Graphics-drawn layer for edges), embedded via `UIViewRepresentable`; SwiftUI is used for inspector/sidebar/overlays. Do not render 500 nodes as SwiftUI views. Edge paths cached; only dirty nodes redraw. Measured with a perf test fixture Flow committed to the repo.

### 11.12 Accessibility
VoiceOver labels on nodes/ports, full keyboard operability (11.5), Dynamic Type in inspector, focus rings visible.

### 11.13 Dashboards view
See `docs/DESIGN.md` §14 (D-63 to D-70).

### 11.14 Docs
The user guides in `docs/guides/` (Markdown, optional front matter) are bundled at build time and shown natively in the Docs section of the main window's sidebar (Help › Sereno Help, ⌘?) with sections, full-text search and Back / Forward, offline and always matching the running version. Every action's inspector, the Settings panes and run errors link to the page that explains them ("Learn more"). A Flow or dashboard example in a page opens through the import sheet, disabled. The MCP server reads the same pages (`list_docs`, `read_doc`). No web view. See ADR 0043, DESIGN §15 and the onboarding PRD.

---

## 12. Device Abstraction Layer (DeviceKit)

```swift
public protocol DeviceBackend: Sendable {
  var id: String { get }                       // "homekit", later "home_assistant", "matter"
  func connect() async throws
  func devices() async throws -> [Device]
  func read(_ device: Device.ID, _ cap: Capability) async throws -> JSONValue
  func write(_ device: Device.ID, _ cap: Capability, _ value: JSONValue) async throws
  var events: AsyncStream<DeviceEvent> { get }  // state changes, reachability, device added/removed
}
```
- `Capability` is a closed enum of normalized capabilities, each with a value type and unit; the set changes only by an ADR (ADR 0034 holds the current list: lights, locks, sensors, fans, climate, coverings, security, water, air quality). Unmapped characteristics surface as `custom(String)` so nothing is inaccessible.
- `HomeKitAdapter` maps HomeKit services/characteristics → capabilities; unmapped characteristics surface as `custom("<UUID>")` so nothing is inaccessible.
- Device IDs are stable: `homekit:<accessory-UUID>:<service-UUID>`.
- Devices carry the HomeKit home they belong to; the app shows one home at a time and runs every home's Flows (ADR 0041).
- Reliability requirements: automatic re-subscription after `HMHomeManager` reloads; exponential-backoff reconnect; per-device reachability tracking; write verification (§7.2 A2); a "HomeKit health" panel in Settings with last event time and subscription counts.
- Future adapters (documented stubs, not implemented): `HomeAssistantAdapter` over the HA WebSocket API; `MatterAdapter` via Apple's Matter framework.

---

## 13. Notifications
`UNUserNotificationCenter` local notifications. Categories registered for future action buttons. Channel abstraction: `NotificationChannel` protocol with `macos` implementation; future `push` (APNs via cloud service), `ios_companion`. A second category, `sereno.approval`, carries Approve and Deny actions that require an unlocked Mac (`authenticationRequired`); they answer the Approval action of §7.2 A9 and nothing else (ADR 0040 §4).

---

## 14. Open-source structure

```
Sereno/
├── README.md, LICENSE (Apache-2.0), CONTRIBUTING.md, CODE_OF_CONDUCT.md, SECURITY.md, CHANGELOG.md
├── docs/            — PRD (this), DESIGN.md, ADRs/, and guides/: the user documentation the app bundles as its Docs (ADR 0043)
├── mockups/         — Phase 0 HTML/JS
├── App/             — Xcode project, Catalyst target, macOSBridge bundle, Assets, Local.xcconfig.example
├── Packages/        — FlowEngine, FlowStore, DeviceKit, FlowFormat, FlowServices, FlowUI, DocsKit (local SPM)
├── Fixtures/        — sample Flows, perf fixture, HomeKit simulator snapshots
├── scripts/         — bootstrap.sh (checks Xcode, copies xcconfig), lint, release
└── .github/         — CI (swift build/test on macOS runner; SwiftLint/SwiftFormat), issue/PR templates, labels
```
- ADR per significant decision (start with the D-table above).
- `good first issue` labels seeded from Phase 0 component list.
- A **HomeKit simulator backend** (`SimulatedBackend` in DeviceKit, fixture-driven) so contributors without HomeKit devices — and CI — can run the app and tests end-to-end.
- Conventional commits; semver; release notes auto-generated.

---

## 15. Distribution & signing
- **MVP:** development-signed Catalyst build via `xcodebuild`, Team ID in gitignored `Local.xcconfig`. `scripts/bootstrap.sh` guides setup. Document the free-vs-paid account tradeoff.
- **Open-source users:** same path; README "Build & run in 5 minutes."
- **Phase 3 (public non-developers):** Mac App Store. Track sandbox constraints from day one (§5.4). Before an App Store build, remove the SPI sleep-timer read (`SleepSettingsReader`, ADR 0028 §5 note, 2026-10-30). Verify Run Command in the sandboxed build and put the ADR 0042 §9 wording in the App Review notes. Auto-update (Sparkle) is irrelevant until a non-App-Store path exists — revisit only if Apple changes entitlement policy.

---

## 16. Roadmap

**Phase 0 — Design (mockups)** — §4.
**Phase 1 — MVP**
1. Packages skeleton, CI, SimulatedBackend, SQLite + migrations.
2. FlowEngine: model, template language (with 100% unit-test coverage of the parser), runner, scheduler, Condition/Transform/Delay/Send to Flow/Store.
3. HomeKitAdapter: discovery, subscriptions, read/write/verify, health panel.
4. HTTP Request, Webhook listener, Notify.
5. Canvas UI per §11 (port from mockups), inspector, autocomplete, runs drawer, devices view, data view.
6. Export/import + mapping sheet.
7. Launch at login, menu-bar mode, diagnostics export.
8. Dogfood: capture humidity for every sensor into a user table and read it on a dashboard (ADR 0032); run for 2 weeks; fix reliability bugs.
9. Marketing site (static, one page: pitch, screenshots, build-from-source instructions, GitHub link).
10. Docs and onboarding: in-app Docs from the bundled guides (ADR 0043), then guided tutorials (`docs/plans/2026-11-28-onboarding-and-guided-tutorials.md`).

**Phase 2**
- ~~MCP server (local stdio sidecar)~~ Moved up to the end of phase 1 (2026-11-17) and built as Streamable HTTP on `127.0.0.1:8643` inside the app, read and author only, Flows saved disabled (ADR 0039, superseding ADR 0008); `run_flow` and every device or enable write stay out. The Claude skill that describes the Flow format shipped with ADR 0036.
- Persisted timers (Delay survives restart), notification action buttons, frames/notes. Approval channels: "Deny with a reason" filling `comment`; Touch ID per Approve on the Mac channel (ADR 0040; Teams, designed in ADR 0040 §4(d), was built in phase 1 with Slack and Discord).
- Exact "Run from here": an engine seam (`RunCoordinator.start(flow:startingAt:event:path:)`) that executes the chosen action first with the original trigger event and the last run's upstream outputs seeded, so history and `{{ }}` references match the real path. MVP re-roots a copy of the Flow at the action instead (decided 2026-09-30; see PLAN slice-6 open items).
- Restore a backup (`sereno.backup`) through the import sheet with a multi-Flow mapping step; MVP writes backups and recognises them on import.
- Community library: GitHub-hosted registry of `.flow.json` first; in-app browser later.
- Saved queries over Store tables (dashboards moved to Phase 1, ADR 0031).
- Home Assistant adapter.
- **Natural-language Flow editing (Apple Intelligence).** A `FlowAssist` package turns a sentence ("add a Transform that rounds the temperature") into a validated D-09 fragment `{ actions, edges }` using Apple's on-device `FoundationModels` guided generation, with the engine's `Flow.validate(context:)` as the retry loop and the autocomplete's `TemplateContext` (upstream slugs, samples, filter signatures) as the prompt context; surfaced as an "Ask" mode in the ⌘K palette with a preview card (Apply is one undo entry), and as an App Intent so Siri can dictate the request ("Add an action in Sereno" → "What should it do?"). Requires macOS 26 on Apple silicon with Apple Intelligence enabled; the same fragment pipeline serves the MCP server's `create_or_update_flow`, so larger models get the capable path. Decided 2026-09-30 (Jorge); build after the dogfood, which supplies the evaluation prompts (~50).

**Phase 3**
- iOS companion (viewer, notifications, remote trigger), Mac App Store build, Matter adapter.

---

## 17. Business model (future, not MVP)
Open core. The app is free and local forever. Optional paid **cloud services**, modeled on Home Assistant Cloud: secure remote access (webhooks/MCP from anywhere without port-forwarding), push notifications to iOS, Flow backup/sync across Macs, hosted community library with ratings, remote MCP endpoint. None of this is designed in MVP beyond keeping the channel/backend/format abstractions clean.

---

## 18. Open questions
1. ~~SQLite library: GRDB.swift vs SQLite.swift vs raw `sqlite3`~~ Resolved 2026-09-28: GRDB.swift (ADR 0014).
2. ~~Canvas rendering: `CALayer`-per-node vs single custom-drawn layer~~ Resolved 2026-09-30: a `CALayer` per node, chosen after prototyping both against the perf fixture (ADR 0015).
3. ~~Free vs paid developer account for MVP~~ Resolved 2026-09-30: paid Apple Developer Program, so builds need no 7-day re-sign (ADR 0011; PLAN "Signing").
4. ~~App name~~ Resolved 2026-09-30: **Sereno** (the Spanish night watchman who held the keys and kept the lamps lit). "Flow" stays the unit name.
5. ~~Should Webhook trigger ship in MVP if only loopback is bound?~~ Resolved 2026-09-28: yes, loopback by default with LAN binding opt-in; useful for local scripts/Shortcuts → Sereno bridging (ADR 0020).
6. ~~Should the author's existing cloud pipeline be migrated via a bundled sample Flow (doubles as a tutorial)?~~ Resolved 2026-12-06: the humidity capture Flow is a runnable example in Docs that opens through the import sheet, disabled (ADR 0043 §7).

---

## 19. Glossary
**Flow** automation graph · **Action** node · **Event** JSON output of an action · **Run** one execution · **Slug** stable identifier used in templates · **DAL** Device Abstraction Layer · **Capability** normalized device feature · **Template** `{{ }}` expression or an exported Flow file (context disambiguates; prefer "export" for files).
