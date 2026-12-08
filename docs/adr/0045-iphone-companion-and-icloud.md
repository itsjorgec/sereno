# 0045. iPhone companion: a read-only viewer and widgets, fed by encrypted snapshots in the user's iCloud

- Status: Proposed
- Date: 2026-12-08
- Deciders: Jorge Castro (owner), Claude Opus 5.5
- PRD: §0, §1 (D10), §2.4 (non-goals), §5.1 (packages), §5.4 (network), §5.5 (secrets), §13, §16 (Phase 3 "iOS
  companion"), §17; ADR 0010, 0016, 0017, 0019, 0020, 0021, 0028, 0029, 0031, 0038, 0039, 0040, 0041, 0043, 0044;
  `docs/plans/2026-12-08-iphone-companion.md` (the waves)

## Context

### 1. The owner's decisions carried in (Jorge, 2026-12-08)

Sereno gets an iPhone companion app, and the phone reaches the Mac through iCloud. Everything else below is this
ADR's proposal.

### 2. HomeView, as reported (sources checked 2026-12-08; not yet verified on hardware, see the spikes)

- Apple announced HomeView on 2026-10-13: a $299 home hub with a 7-inch screen, shipped 2026-11-13 [1].
- It has no App Store and no HomeView SDK. Widgets of third-party **iPhone** apps appear on it, in the **small
  system family only**, and they are **on by default** [2][3]. The Apple Developer Program License Agreement
  (§6.4.1, as quoted in [3][5]) makes the developer responsible for judging that a widget is "functional and
  suitable" for CarPlay and HomeView. Sources disagree on whether a widget's `disfavoredLocations` can keep it off
  HomeView [3][5].
- Widget content needs the paired iPhone nearby (a footnote in Apple's press release, for select apps) [1][2].
- **Mac apps do not appear on HomeView** [2][5].
- Not documented anywhere we found: whether interactive widgets (buttons, toggles) work on HomeView, how often
  HomeView refreshes a widget, and whether the new Siri can call a third-party app's App Intents (MacStories:
  "not addressed by Apple") [4].

Sources: [1] https://www.macrumors.com/2026/10/13/apple-announces-homeview-smart-home-hub/ ·
[2] https://9to5mac.com/2026/10/14/homeview-can-display-third-party-widgets-from-your-iphone/ ·
[3] https://www.macrumors.com/2026/10/14/apple-homeview-apps-carplay/ ·
[4] https://www.macstories.net/stories/homeview-points-to-siri-ai-as-the-next-developer-platform/ ·
[5] https://blakecrosley.com/blog/apple-homeview-developers-day-one

### 3. Why now

The only route onto HomeView is a small widget of an iPhone app. A Mac-only Sereno cannot appear there, however
good its dashboards are. The PRD parked an "iOS companion (viewer, notifications, remote trigger)" in phase 3
(§16) and listed "No iOS app, no cloud sync" among the non-goals (§2.4). The viewer part moves forward; the
notifications and remote-trigger parts stay where they are (§10 below).

### 4. What the code looks like today (checked 2026-12-08)

- The app is one Mac Catalyst target (`App/project.yml`: `platform: iOS`, `supportedDestinations: [macCatalyst]`,
  `SUPPORTED_PLATFORMS: macosx`). It is not sandboxed and carries the HomeKit entitlement
  (`App/Sereno/Sereno.entitlements`).
- `FlowUI` depends on every package, GRDB-backed `FlowStore`, `DeviceKit` and `FlowServices` included
  (`Packages/FlowUI/Package.swift`). Linking FlowUI into a phone app would link GRDB, the runtime and the device
  layer.
- The dashboard pieces a phone would reuse are in FlowUI and import FlowStore for value types only:
  `Dashboards/TimeRange.swift`, `Dashboards/Panels/PanelData.swift` (shaping), `PanelBucketLadder.swift`,
  `ChartBucketer.swift`; `QueryResult` and `UserTables.defaultQueryLimit` (1,000 rows) live in
  `Packages/FlowStore/Sources/FlowStore/UserTables+Query.swift`.
- Panels run only while a dashboard is open (`PanelRunner`, between `DashboardModel.activate()` and
  `deactivate()`). Nothing runs a panel headless today.
- Run history is already exposed read-only through the `builtin_flow_runs` and `builtin_flows` views (`status`,
  `started_at`, `finished_at`, `error_code`, `error_message`, `failed_step`, `home_id`, `home`; migration V013).
- `FlowFormat.SecretRedactor` masks token-shaped strings in backups and diagnostics (ADR 0029 §3).
- The PRD's §5.4 limits the network to `URLSession` and loopback listeners. The rule "nothing leaves the Mac unless
  a Flow says so" is stated in `README.md` ("Security") and the root `CLAUDE.md`, and read by ADR 0040 §6 as "the
  user says so, explicitly, each time". This ADR adds a second, standing, user-enabled path out of the Mac, so it
  needs the owner's approval of new PRD sentences (the last section), not a reinterpretation.

## Decision

The Mac stays the only engine. An opt-in publisher on the Mac writes **signed, end-to-end-encrypted snapshots** of
chosen dashboards and of Flow health into a **custom zone of the user's CloudKit private database**; a separate
**read-only iPhone app** and its **small widgets** read them. The phone never writes data the Mac reads, and the Mac
never reads what is in the container.

### 1. The Mac is the engine; the phone is a v1 read-only viewer

The phone app runs no Flow, no trigger, no Run Command, no Approval answer and no HomeKit read or write. It has no
database of its own beyond a cache. v1 shows:

- **Dashboards** the user published: stat, line, bar and table panels drawn from snapshot rows with the same
  shaping code as the Mac (§6), the dashboard's time range as published (no range picker on the phone in v1).
- **Flow health**: per Flow, its name, home, enabled state, last run (status and time) and failures in the last
  24 h.
- **Recent runs**: the last 50 runs across published homes: Flow name, status, started and finished times, duration,
  `error_code`, `error_message` (redacted, at most 300 characters) and `failed_step`. Never a step's input or output,
  never the trigger event.
- **Docs**: the bundled DocsKit pages, read-only, compiled into the phone app at build time (ADR 0043); nothing
  crosses for them.
- **Widgets**, small family only: (a) a **panel widget** showing one stat panel or one line panel as a sparkline,
  chosen by the user in the widget's configuration from the published panels of those two kinds; (b) a **Flow
  health widget**: counts of enabled Flows and of failures in 24 h, and the most recent failure's Flow name and age.

Alternatives: run Flows on the phone (rejected: HomeKit automation, triggers and scripts need the always-on Mac,
PRD §2.2 and ADR 0007; two engines would race on the same devices); a read-write v1 that enables Flows or answers
approvals (deferred, §10: each is a new write path into the Mac and needs its own threat model).

### 2. Transport: the CloudKit private database, encrypted fields only

**Container and zone.** One container, `iCloud.$(APP_BUNDLE_ID_PREFIX).sereno`, listed by the Mac app, the phone
app and the widget extension. The Mac publishes into one **custom zone per installation**, named
`companion-<install id>` where the install id is 128 random bits minted when the user first turns publishing on
(kept in the Mac's settings, never derived from a device or home name). A custom zone is needed for
`CKDatabaseSubscription` and zone-change fetches, and lets one zone deletion remove everything (§4). Two Macs on
one Apple Account give two zones; the phone lists them as two sources.

**Records.** Three record types, each with **one custom field, `payload`, stored in `encryptedValues`**, and no
other custom field:

| Record type | Record name | Count | Payload |
|---|---|---|---|
| `Manifest` | `manifest` | 1 per zone | publisher key, sequence, heartbeat, the published dashboards and panels |
| `Panel` | a random UUID per (dashboard, panel) | 1 per published panel | one panel's options and rows |
| `Runs` | `runs` | 1 per zone | Flow health and recent runs |

Record names are random or fixed words, never a slug, a Flow name or a home id. The payload is a `sereno.companion`
document (§6) as JSON bytes, uncompressed.

**What `encryptedValues` covers, precisely.** CloudKit encrypts values written through `CKRecord.encryptedValues`
with keys derived from the user's iCloud account key material, held in iCloud Keychain, so Apple's servers store
ciphertext they cannot read. It covers the **value** of `payload` and nothing else. Apple sees, in the clear:

- the container identifier (which names the app family), the zone name, the record types, the record names and the
  custom field's name (`payload`);
- each record's creation and modification times, change tag, the creating and modifying user record id (the same
  user throughout), and its size;
- which devices on the account talk to the container, when, and how often (request logs, APNs pushes to the phone).

From that Apple, or anyone who can read Apple's metadata, can learn: that this Apple Account uses Sereno's
companion, how many dashboards and panels are published, roughly how many rows each panel holds (sizes), and when
the Mac is on and publishing (modification times, heartbeats). It cannot learn names, values, home names or error
text. Because publishing runs on a fixed cadence and never on an event (§5), modification times do not reveal when a
run failed or a door opened.

Not relied on: Advanced Data Protection (the design is the same with it off), `CKAsset` (not used; assets are not
in `encryptedValues`), queryable or indexed fields (encrypted fields cannot be either, and none are needed: the
phone fetches the zone's changes).

**Size.** A CloudKit record holds at most 1 MB of non-asset data. A panel's rows are capped at the panel query's
1,000 rows (`UserTables.defaultQueryLimit`) and the payload at **512 KB**; a panel over that publishes its first rows
that fit, with `truncated: true`, and the phone shows the Mac's own "Showing the first N rows" line. Spike S4
measures the real limit for encrypted fields.

**Alternatives.**
- *LAN only: Bonjour discovery and a paired key.* Works with no account and no Apple party, but widgets refresh when
  the phone is away from home, which is the HomeView and lock-screen case that motivates this ADR; it also needs a
  new non-loopback listener on the Mac, which ADR 0020 allows only for the Webhook trigger. Rejected for v1; it
  stays a possible later "local only" mode.
- *The user's own tunnel (Tailscale Funnel, Cloudflare Tunnel), as for approvals (ADR 0040 §5–§6).* Needs a public
  URL, an inbound listener, a bearer secret on the phone, and the tunnel running; a widget extension cannot keep a
  connection or authenticate interactively. Rejected: more moving parts and a reachable Mac, for a read path.
- *CloudKit shared database (`CKShare`) or public database.* The public database is readable by every user of the
  app and needs no account for reads; it is never acceptable for home data. A shared zone exists to give *other*
  Apple Accounts access; v1 has one person. Rejected; household sharing is a later ADR (§10).
- *Exposing the MCP server (8643) or another HTTP listener beyond loopback.* ADR 0039 §1 and ADR 0040 allow no LAN or
  public option on 8643 and 8645 and that stays (ADR 0020). Rejected.
- *iCloud Drive files or `NSUbiquitousKeyValueStore`.* Drive files are not end-to-end encrypted without Advanced
  Data Protection and have no change subscription a widget can use; the key-value store holds 1 MB in all and is not
  end-to-end encrypted. Rejected.

### 3. What crosses: an explicit allowlist

A snapshot carries only these fields; the `sereno.companion` validator (§6) rejects any other key, and the publisher
builds documents only from typed values, never by serialising a store row.

| Crosses | From | Notes |
|---|---|---|
| Dashboard id (as a random snapshot id), title, home scope, home name | `dashboards` | Home name only inside `payload` |
| Panel title, visualization, options (`StatOptions`, `BarOptions`, `LineOptions`), grid frame, time range title | the stored panel | Not the SQL |
| Panel result: column names and rows, `truncated`, the bound bucket | the Mac's read-only panel query (`UserTables.query(sql:parameters:deadline:)`) | At most 1,000 rows, each cell through the redactor |
| Flow name, home name, enabled | `builtin_flows` | No slug, no id, no actions, no config |
| Run status, times, duration, `error_code`, `error_message`, `failed_step` | `builtin_flow_runs` | Message redacted, 300 chars |
| Publisher: install id, Ed25519 public key, sequence, `published_at`, heartbeat, cadence | the publisher | No Mac name, no user name |

Never crosses: panel SQL text (it can hold literals); raw tables, the device event log wholesale, device state;
SQL execution of any kind on the phone; secrets, **credential names**, webhook paths or secrets, approval channel
ids, tokens and pending approvals, Run Command scripts, file names, hashes or arguments, MCP tokens; Flow documents,
step inputs and outputs, trigger events; device ids and room names except as cells of a panel the user put on a
published dashboard; home ids (ADR 0041: a home is identified on the phone only by its name inside `payload`).

Home names are user data (ADR 0041): they travel only inside `payload`, are never in a record name, zone name or log
line, and the phone logs them `.private`. Device names appear only inside panel rows the user chose to publish.

Alternatives: publish the dashboard document and let the phone run SQL (rejected: needs the database on the phone or
a query path into the Mac; both break §1); publish shaped chart points instead of rows (rejected: shaping already
runs on rows with known caps, and one shaping implementation shared by both apps is less code; §6).

### 4. Opt-in, scope and turning it off

- **Off by default.** Nothing touches CloudKit until the user turns on **Settings › iPhone** "Publish to iPhone
  through iCloud". Turning it on asks for Touch ID or the Mac password (the ADR 0038 confirmation, as for "exporting
  everything"), because it starts a standing export. The pane says, in one sentence, what leaves the Mac and that
  Apple sees sizes and times but not content.
- **Per dashboard.** A "Show on iPhone" switch per dashboard in the pane, all off at first; a separate switch for
  "Flow health and recent runs" (off at first). Publishing on with nothing chosen publishes only the manifest.
- **Turning a dashboard off** deletes its `Panel` records and rewrites the manifest. **Turning publishing off**
  deletes the whole zone (`CKModifyRecordZonesOperation`, one operation), forgets the record-name map and keeps the
  signing key (so a later turn-on is recognised by an already paired phone; "Reset iPhone pairing" in the pane
  deletes the key). A delete that fails (offline, account signed out) is retried at the next launch and on network
  return until it succeeds; the pane shows "Removing from iCloud…" until then.
- **Redaction.** Every string in every payload goes through `SecretRedactor` with an empty `referenceNames` (nothing
  is exempt), after the publisher has replaced any cell equal to a credential name with the mask: credential names
  are themselves withheld here, unlike in backups. A redaction test runs over the fixtures and every sample dashboard.
- **Signed out or a different account.** If the Mac's iCloud account changes or signs out
  (`CKAccountChanged`), publishing pauses and the pane says so; it never publishes into another account's zone.

The pane is a new UI and gets a `D-NN` row before it is built (follow-up F1); this ADR fixes its behaviour, not its
look.

### 5. Cadence and cost

- **Panels** are published by a headless publisher on the Mac (§6), not by the open dashboard's `PanelRunner`: each
  published dashboard is refreshed **at most every 15 minutes** (pane choices: 5, 15, 60 minutes), in one batched
  `CKModifyRecordsOperation` per dashboard, only when its rows changed (a hash of the payload is kept on the Mac).
  Queries run through the same read-only path and the same 2 s deadline (`Dashboard.panelDeadline`) as on screen.
- **Runs** are published on the same tick, never on a run event.
- **Heartbeat**: the manifest is rewritten at least every 15 minutes, so the phone can show the Mac's age even when
  nothing changed (96 small writes a day).
- **Cost** lands on the user: the private database counts against the user's iCloud storage (well under 10 MB for 20
  dashboards of 1,000-row panels) and CloudKit's per-user request limits; the publisher honours
  `CKError.requestRateLimited` and `zoneBusy` with their `retryAfter`, and backs off to the next tick on any other
  error.
- **On the phone**: the app subscribes with one `CKDatabaseSubscription` (content-available, no alert). iOS delivers
  silent pushes at its discretion: they are throttled, coalesced, may be dropped, and are not delivered to an app the
  user force-quit. They are a hint, never a guarantee. The app fetches zone changes on launch, on foreground, on a
  push and in a `BGAppRefreshTask` (also discretionary), writes the decoded snapshots to a cache in the App Group
  container, and asks WidgetKit to reload.
- **Widgets** read the App Group cache first; their timeline provider also fetches the zone's latest changes itself,
  with a 5 s timeout, and asks for its next reload after 15 minutes (`.after`). WidgetKit grants each widget a daily
  reload budget (Apple's guidance has been "about 40 to 70 a day" for a frequently viewed widget), so the practical
  freshness on the phone is 15 to 60 minutes. HomeView's own cadence is unknown (spike S1). The widget always shows
  the data's age ("12 min ago"), never a bare value.

Alternatives: publish on every panel refresh or run (rejected: write volume, and modification times would leak event
timing to Apple, §2); a visible push per failure (out of scope: that is notifications, §10).

### 6. Layering, packages and the document

ADR 0016 allows `FlowServices` Network, UserNotifications and Security, and keeps `FlowEngine`, `FlowFormat` and
`DocsKit` Foundation-only. CloudKit is new. Proposed:

- **`FlowFormat`: `CompanionDocument`**, `format: "sereno.companion"`, `format_version: 1`, `kind` one of
  `manifest`, `panel`, `runs`, with a validator that enforces the allowlist of §3 (unknown keys rejected, caps
  checked) and an envelope `{ document, sequence, signature }` (§9). Pure, tested like the other documents (the
  "new document or export" recipe in the root `CLAUDE.md`). It is not a file format: nothing exports or imports it,
  and the skill (ADR 0036) does not describe it.
- **Pure dashboard pieces move to `FlowEngine/Dashboard/`**: `TimeRange` parameter computation, `TimeBucket`, the
  bucket ladder decision, `PanelQueryParameters` names, and a pure `PanelRows` value (columns, rows as
  `JSONValue`, `truncated`) that FlowStore's `QueryResult` converts to. FlowUI keeps using them; no behaviour change.
- **New package `Packages/FlowUICore`** (SwiftUI, UIKit, Charts; depends on FlowEngine, FlowFormat, DocsKit only):
  `DesignTokens`, panel shaping (`PanelData`, `ChartBucketer`, `HoverIndex`), the stat, line, bar and table panel
  views, the sparkline, and the Docs page renderer. FlowUI depends on it and re-exports nothing new. The Charts rule
  becomes "only `FlowUICore`'s panel folder may `import Charts`".
- **New package `Packages/CloudSync`** (Foundation, CloudKit, CryptoKit; depends on FlowFormat only), with two
  library products that share a schema file: **`CloudSyncPublisher`** (create zone, save records, delete records,
  delete zone; no fetch API at all) and **`CloudSyncReader`** (fetch zone changes, decode, verify signatures, save its
  own subscription; no record save or delete API).
- **`FlowServices`: `CompanionPublisher`** (an actor, ADR 0017) that owns the tick, runs the panel queries through
  FlowStore, builds and redacts documents, signs them through a `CompanionSigner` seam and hands them to a
  **`CompanionSink` protocol**. FlowServices does not import CloudKit; the App composition root wires
  `CloudSyncPublisher` in as the sink (the `HostServices` pattern, ADR 0028). Tests use an in-memory sink.
- **`scripts/check-imports.sh`** gains: only `Packages/CloudSync/Sources` may `import CloudKit`; `CloudSync` never
  imports GRDB, HomeKit, SwiftUI, UIKit or FlowStore; `FlowUICore` never imports FlowStore, FlowServices, DeviceKit,
  HomeKitAdapter or GRDB; nothing under `App/SerenoPhone` or `App/SerenoWidgets` imports FlowUI, FlowStore,
  FlowServices, DeviceKit, HomeKitAdapter, GRDB or `CloudSyncPublisher`. CI also checks the built phone binary's
  linked frameworks and symbols for GRDB and HomeKit (belt and braces for transitive links).

Alternatives: CloudKit inside FlowServices (rejected: it would let the runtime package read the container, and puts
an Apple service SDK under the layer that must stay testable with `swift test`); the phone app linking FlowUI and
guarding everything with `#if` (rejected: §7); publishing from FlowUI's `PanelRunner` (rejected: it runs only while a
window shows the dashboard; the Mac is often a menu-bar app with no window, ADR 0028).

### 7. App structure: a separate iOS app target

Recommended: **a new iOS app target `SerenoPhone` and a widget extension `SerenoWidgets`** in `App/project.yml`, with
sources under `App/SerenoPhone/` and `App/SerenoWidgets/`, linking `FlowEngine`, `FlowFormat`, `DocsKit`,
`FlowUICore` and `CloudSyncReader` only.

- Bundle ids: `$(APP_BUNDLE_ID_PREFIX).sereno.companion` and `$(APP_BUNDLE_ID_PREFIX).sereno.companion.widgets`;
  App Group `group.$(APP_BUNDLE_ID_PREFIX).sereno.companion`; iCloud container
  `iCloud.$(APP_BUNDLE_ID_PREFIX).sereno` shared with the Mac app. Same paid team as the Mac build, set in
  `App/Local.xcconfig` as today (never written in docs, SECURITY.md).
- Entitlements: phone app: iCloud (CloudKit, the container), App Group, `aps-environment` (silent pushes), Data
  Protection; widget extension: iCloud (same container), App Group; Mac app gains iCloud (CloudKit, the container)
  only. No HomeKit entitlement on the phone.
- Deployment floor: iOS 26 (ADR 0021), raised if HomeView needs a later iOS for widgets (spike S1).

Alternative considered and rejected: **add iPhone as a destination of the existing Catalyst target.** That target is
an iPad app built for the Mac; adding iPhone would install the Mac UI, the runtime, GRDB, HomeKitAdapter, the
macOSBridge loader and the HomeKit entitlement on the phone, and every Mac-only path would need an `#if` guard
forever. The phone would then have its own database and its own HomeKit access, which is exactly what §1 forbids.

### 8. Security

**Assets.** Published dashboard rows (device names, readings, home names), Flow names, error messages; the Mac's
signing key; the integrity of what the phone shows (a false "all healthy" is a harm on a home device).

**Trust boundaries.** The Mac process; Apple's CloudKit servers and APNs; the phone app, its widget extension and the
App Group cache; HomeView and StandBy, which show widget content without unlocking.

| Threat | Mitigation | Residual |
|---|---|---|
| T1 Apple, or anyone with access to Apple's servers, reads content | Content only in `encryptedValues`; no plaintext custom field; random record names | Metadata listed in §2 (sizes, counts, times, the app identity) |
| T2 iCloud account compromise (password and a trusted device) | The attacker gets iCloud Keychain and so can decrypt and read snapshots: accepted. Writes: the Mac reads nothing from the container, so nothing reaches the Mac. Forged snapshots: the phone verifies every envelope against the Mac's Ed25519 key, pinned on first sight; the Mac's private key is a non-synchronising Keychain item (`kSecAttrSynchronizable` false), never in iCloud Keychain | Before the first pin, a forger wins (trust on first use); both apps show the key fingerprint to compare. Deleting the zone is a denial of service |
| T3 Replay of an old genuine snapshot | A per-zone sequence in the signed envelope; the phone rejects a sequence lower than the last it accepted | A withheld update looks like a stale Mac (T6) |
| T4 Lost or stolen phone | Read-only: nothing on the phone can act on the home. Cache files use `completeUntilFirstUserAuthentication` (widgets must read while locked); optional "Require Face ID to open" (off by default) for the app | After first unlock, a locked phone shows widgets on StandBy and the cache is readable by a device-level exploit. The user turns publishing off on the Mac (zone deleted) or erases the phone with Find My |
| T5 A shared screen: HomeView shows widgets to anyone in the room, on by default | Widgets show only the panel the user picked; the Flow health widget shows counts and one Flow name; widget views mark values `.privacySensitive()`; the guide says that HomeView shows them | Whether HomeView honours `.privacySensitive()` or `disfavoredLocations` is unknown (S2) |
| T6 Stale data shown as current | Every view and widget shows the data's age; when the heartbeat is older than 3 × the cadence the phone says "Mac last seen at …" and greys values | None beyond the user's attention |
| T7 Secrets leaking into a snapshot | Allowlist of fields (§3), no SQL text, no credential names, redactor over every string, validator rejects unknown keys, redaction tests over fixtures | A secret typed into a user table and selected by a published panel, in a shape the redactor does not recognise |
| T8 Another app reading the container | Only apps signed by the same team with the container entitlement can open it | The owner's own team |
| T9 The phone as a path into the Mac | No write path exists: the Mac's `CloudSyncPublisher` has no fetch API, the phone's `CloudSyncReader` has no save API, `check-imports.sh` keeps each in its app | — |

Logging: the publisher logs counts, sizes and CloudKit error codes `.public`; names, home names and error text are
never logged. Diagnostics (ADR 0029) gain "iPhone publishing: on or off, dashboards published (count), last publish
time, last error code".

### 9. What this ADR asks of the PRD

PRD §2.4 says "No iOS app, no cloud sync", §16 puts the companion in phase 3, and the README and root `CLAUDE.md`
say nothing leaves the Mac unless a Flow says so. This ADR adds a **second, standing, user-enabled exception**: the
user's own iCloud, opt-in, read-only, encrypted content. This ADR does not edit the PRD; the exact sentences are in
"Owner approvals needed" below.

### 10. Out of scope (each needs its own ADR)

- Enabling or disabling Flows from the phone; answering approvals from the phone (ADR 0040 would need a phone
  channel); running a Flow from the phone (the "remote trigger" of PRD §16).
- App Intents and Siri, including widget buttons (interactive widgets on HomeView are undocumented).
- Editing on iPad or iPhone.
- Mac-to-phone notifications beyond what the Notify action and its channels already do (PRD §13, ADR 0010).
- Sharing with other household members (a `CKShare` zone), a LAN-only mode, a watchOS app.

## Consequences

### Positive

- Sereno can appear on HomeView, the lock screen, StandBy and the Home Screen through its iPhone widgets.
- The Mac keeps every engine invariant: one database, one runtime, no new listener, no inbound path.
- The pure dashboard pieces leave FlowUI, which makes them testable without the UI and reusable by both apps.
- Apple cannot read published content; the phone cannot change anything; a stolen account cannot forge a pinned Mac.

### Negative / risks

- A second exception to "nothing leaves the Mac", standing rather than per click, and a dependency on Apple's
  CloudKit and APNs for a feature (not for the engine).
- Freshness is 15 to 60 minutes and outside our control (WidgetKit budgets, silent-push throttling).
- Apple sees metadata (§2). Trust on first use for the signing key.
- A package split (FlowUICore) and a value-type move touch the dashboards code: a refactor wave with no user-visible
  change, guarded by the existing dashboard tests and perf bounds.
- Two more targets to sign, a CloudKit schema to deploy to Production before any TestFlight build, and an App Store
  review if the app is ever distributed beyond the owner (open question 5).
- HomeView facts are second-hand until the spikes run.

## Alternatives considered

Per decision, above: §1 (engine on the phone; read-write v1), §2 (LAN with Bonjour; the user's tunnel; shared or
public database; exposing MCP; iCloud Drive or key-value store), §3 (SQL on the phone; shaped points), §5
(event-driven publishing), §6 (CloudKit in FlowServices; FlowUI on the phone; publishing from `PanelRunner`), §7 (the
Catalyst target with an iPhone destination).

## Owner approvals needed

The quoted lines are paste-ready and may run past 120 columns, as in ADR 0040: the PRD's paragraphs are single long
lines. Nothing here is applied until Jorge approves it.

1. PRD §0, the sentence "Everything else (community library, iOS, cloud services) is phase 2+." becomes:
   `Everything else (community library, iOS, cloud services) is phase 2+, except a read-only iPhone companion with widgets, fed by encrypted snapshots in the user's own iCloud (ADR 0045).`
2. PRD §1, a new row after D13:
   `| D14 | iPhone companion, read-only: the Mac publishes opt-in, signed snapshots of chosen dashboards and of Flow health to the user's CloudKit private database in end-to-end-encrypted fields; the phone app and its small widgets only read them (ADR 0045, 2026-12-08). | HomeView shows only iPhone widgets; the Mac stays the only engine. |`
3. PRD §2.4, "No iOS app, no cloud sync, no accounts," becomes:
   `No iOS app beyond the read-only companion of ADR 0045, no cloud sync (the companion's snapshots are a one-way, opt-in publication, not sync), no accounts (the companion uses the user's own Apple Account; Sereno has none),`
4. PRD §5.1, in the package tree, after the `DocsKit` line:
   `├── FlowUICore      — SwiftUI pieces both apps draw: design tokens, dashboard panels, the Docs renderer (no FlowStore, no runtime; ADR 0045)`
   `├── CloudSync       — CloudKit only: a write-only publisher (Mac) and a read-only reader (iPhone) of companion snapshots (ADR 0045)`
   and after the tree's closing fence:
   `The iPhone companion (ADR 0045) is a separate iOS app and widget extension that link FlowEngine, FlowFormat, DocsKit, FlowUICore and CloudSync's reader only: never FlowStore, GRDB, DeviceKit, HomeKitAdapter, FlowServices or FlowUI.`
5. PRD §5.4, append to the paragraph:
   `The one standing path out of the Mac that no Flow asks for is the iPhone companion (ADR 0045): off by default, turned on in Settings › iPhone with Touch ID, it writes signed snapshots of the dashboards the user chose and of Flow health (names, statuses, times, redacted error messages) into a zone of the user's CloudKit private database, every value in end-to-end-encrypted fields; Apple sees record counts, sizes and times, not content. It never publishes SQL, raw tables, device events, secrets, credential names, webhook or approval details, or Run Command scripts; the Mac never reads from the container; turning it off deletes the zone.`
6. PRD §5.5, "Never written to SQLite, run logs, or exports." becomes:
   `Never written to SQLite, run logs, exports or iPhone snapshots; credential names are not published to the iPhone either (ADR 0045).`
7. PRD §16, **Phase 1**, a new item after 10:
   `11. iPhone companion, read-only (ADR 0045): dashboards, Flow health, recent runs and Docs on the phone, small widgets for HomeView and the Home Screen, through encrypted snapshots in the user's iCloud.`
8. PRD §16, **Phase 3**, "iOS companion (viewer, notifications, remote trigger)," becomes:
   `iOS companion writes (enable or disable a Flow, answer an approval, remote trigger) and phone notifications, each with its own ADR (the read-only viewer moved to phase 1, ADR 0045),`
9. PRD §17, append:
   `The iPhone companion of ADR 0045 is free and uses the user's own iCloud; it is not one of these cloud services.`
10. `README.md` "Security", the first bullet becomes:
    `- Everything stays on your Mac, in one local database. Nothing is sent anywhere unless a Flow you wrote says so (an HTTP Request action), or you turn on the iPhone companion, which puts encrypted copies of the dashboards you choose and of your Flows' health in your own iCloud. There is no telemetry and no sync.`
11. Root `CLAUDE.md`, first paragraph, "nothing leaves the Mac unless a Flow says so" becomes:
    `nothing leaves the Mac unless a Flow says so or the user turns on the read-only iPhone companion (ADR 0045)`

## Open questions for the owner

1. **Signing and pinning (§8 T2, T3).** Keep the Ed25519 envelope and trust-on-first-use pin in v1 (recommended:
   cheap, and the only defence against forged "all healthy" data after an account compromise), or drop it and rely
   on iCloud alone?
2. **Face ID to open the phone app**: offer the switch (recommended, off by default), make it default on, or leave
   it out? It cannot cover widgets.
3. **Default cadence**: 15 minutes (recommended) or 5? Five costs more writes and, on the phone, nothing better than
   WidgetKit's budget.
4. **Where the per-dashboard switch lives**: only Settings › iPhone (as decided above), or also a "Show on iPhone"
   item in the dashboard's "…" menu?
5. **Distribution**: development builds installed from Xcode on the owner's phone only (recommended for v1), or
   TestFlight (needs an App Store Connect record, the CloudKit schema in Production and beta review), or the App
   Store (review, a privacy label, and the §6.4.1 suitability judgment for HomeView)?
6. **Recent runs depth**: 50 runs and 300 characters of error message, or fewer?
7. **HomeView exposure**: if spike S2 finds no way to keep a widget off HomeView, ship the Flow health widget
   anyway, or only the panel widget whose content the user picks?

## Spikes (real iPhone and HomeView; wave 0 of the plan)

- **S1** HomeView: does a small widget of a development-signed app appear; its real refresh cadence; minimum iOS.
- **S2** HomeView and StandBy: are widgets shown with the phone locked, asleep, or away from home; are
  `.privacySensitive()` views redacted; does `disfavoredLocations` keep a widget off HomeView.
- **S3** CloudKit silent pushes: delivery rate and delay over 48 h, with the app in background, suspended and
  force-quit; `BGAppRefreshTask` frequency.
- **S4** `encryptedValues`: the real per-record limit for one encrypted `Data` field; behaviour on an account without
  iCloud Keychain or after "reset end-to-end encrypted data" (expected: undecryptable, the Mac must re-publish).
- **S5** A widget extension fetching CloudKit in its timeline provider within its time limit.
- **S6** Signing and environments: a development-signed Catalyst app and a development-signed iPhone app sharing one
  container in CloudKit's Development environment; what TestFlight requires.
- **S7** iOS Settings › Apple Account › iCloud: can the user see and delete Sereno's iCloud data from the phone
  (the cleanup path when the Mac is gone).

## Follow-ups

- **F1** A `D-NN` row and DESIGN section for the Settings › iPhone pane (switches, cadence, fingerprint, "Removing
  from iCloud…", "Reset iPhone pairing") before wave 3 builds it.
- **F2** `D-NN` rows for the phone app's screens and the two widgets before wave 4.
- **F3** A guide `docs/guides/iphone-companion.md` (what crosses, what Apple sees, HomeView shows widgets to the
  room).
- **F4** ADR 0016's import table and ADR 0031's Charts rule get dated notes when wave 1 lands.

## Related

ADR 0007 (HomeKit stays on the Mac), 0010 (notification channels; phone push stays out), 0016 (layering, amended by
§6 when built), 0017 (actors), 0019 (secrets never leave the Keychain), 0020 (loopback listeners, unchanged), 0021
(deployment floors), 0028 (host seam for the sink and the pane), 0029 (redactor, diagnostics), 0031 (dashboards,
panel caps), 0038 (Touch ID on turn-on), 0039 and 0044 (MCP stays loopback; it gains no companion tool), 0040 (the
tunnel alternative), 0041 (home names as user data), 0043 (Docs bundled on the phone). PRD §0, §1, §2.4, §5.1,
§5.4, §5.5, §13, §16, §17. `docs/plans/2026-12-08-iphone-companion.md`.
