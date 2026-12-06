# 0041. Multiple homes: a home picker, Flows owned by one home, "Duplicate to home…", per-home dashboards

- Status: Accepted (Jorge, 2026-11-30, open-question recommendations included)
- Date: 2026-11-30
- Deciders: Jorge Castro (owner); written by Claude Opus 5.5 from the owner's approved design (2026-11-30)
- PRD: §6, §6.1, §7.1 T1, §7.2 A2, A8, §9.1, §10, §12, §16; ADR 0005, 0016, 0020, 0022, 0023, 0024, 0025, 0029,
  0030, 0031, 0032, 0033, 0036, 0039, 0040; D-157 to D-161 (Accepted with this ADR)

## Context

### 1. What the app does with several homes today

ADR 0025 §2 enumerates every home `HMHomeManager` exposes and merges their accessories into one flat device list
("Only the primary home" was rejected so no accessory is lost). Nothing downstream knows a home exists:

- `HomeKitBridge.snapshot()` returns accessories and one `homeName` string, the homes' names joined with ", ";
  `HomeKitHealth.homeName` shows that string in Settings › HomeKit. `HAPAccessorySnapshot` and `Device`
  (`Packages/DeviceKit/Sources/DeviceKit/Device.swift`) have `room` but no home.
- `flows.slug` is `UNIQUE` across the database (`V001EngineTables.flows`, PRD §9.1); `Flow.slug` is "unique across
  Flows"; `FlowProvider.flow(slug:)` and Send to Flow's `target_flow` resolve a slug against the whole library.
- A Device Event `device_id: "any"` (ADR 0032 §2) and a Device Action `get` with `"any"` (ADR 0033 §1) match every
  device of every home.
- `devices_cache`, `device_state_log`, `builtin_device_events`, `builtin_flow_runs` and `builtin_flows` have no
  home column; panel SQL may bind only `:from`, `:to`, `:bucket_seconds` (`PanelQueryParameters.names`).
- MCP tools (ADR 0039) list every device and Flow; `list_devices` filters by room only.
- Solar schedules use the one location in Settings › General (`location.latitude` / `location.longitude`,
  `ScheduleLocationProvider`, ADR 0024).

With one home this is invisible. With two (a main home and a "Beach House", say) the Devices list mixes them,
"Living Room Lamp" appears twice with nothing to tell the rows apart, a Flow cannot exist under the same name in both
homes, and an `"any"` motion trigger written for one home fires on the other.

### 2. Owner decisions carried in (2026-11-30; settled)

A home picker like Apple's Home app; the selection scopes what is **shown**, never what **runs**; every Flow belongs
to exactly one home, with slugs unique per home; a "Duplicate to home…" command built on the existing import sheet;
credentials, approval channels, Settings, the webhook listener and user tables stay global; templates gain the home;
dashboards get a Home setting (one home or All homes); MCP tools take an optional home; existing Flows are assigned to
their devices' home. A "same Flow in every home" command is out of scope for now.

## Decision

Sereno learns HomeKit's homes as first-class values. Every device carries its home; every Flow is owned by exactly one
home (`flows.home_id`), and slugs are unique per home. A home picker at the top of the sidebar chooses which home the
Devices, Flows, runs and Dashboards sections **show**; every home's enabled Flows keep running whatever is selected.
Device pickers, `"any"`, Send to Flow and paste/import are scoped to the Flow's (or the selected) home; credentials,
approval channels, Settings, the webhook listener and user tables are global. "Duplicate to home…" copies a Flow into
another home through the import mapping sheet. Dashboards are bound to one home (`:home` in panel SQL) or to All homes.
With one home nothing in the UI changes.

### 1. Home identity: `HomeID`, the `homes` table, devices carry their home

- **Id.** A home's stable id is HomeKit's `HMHome.uniqueIdentifier` as a string, wrapped in `HomeID` (a new
  `Sendable, Hashable, Codable` string type in `FlowEngine/Model`, beside `FlowID`, so FlowEngine and FlowFormat can
  name it without HomeKit, ADR 0016). The name is display data and never a key: two homes may share a name (a shared
  home from another person is often called "Home" too) and a home can be renamed.
- **DeviceKit.** `HAPAccessorySnapshot` gains `homeID` and `homeName`, filled by `HomeKitBridge.snapshot()` from the
  home it walks (an accessory belongs to one home; the bridge's de-duplication by accessory UUID stays).
  `Device` gains `home: HomeRef?` (`HomeRef { id: HomeID, name: String }`, DeviceKit), `nil` for a backend without
  homes. `DeviceID` does not change (`homekit:<accessory-UUID>:<service-UUID>` is already unique across homes).
  `DeviceHub` publishes `homes: [HomeInfo]` (`id`, `name`, `isPrimary`, `isAdministrator?`, device count) from the
  session; `HomeKitHealth.homeName` becomes `homes: [HomeRef]` and Settings › HomeKit lists them. The trigger event
  and Device Action output (`DeviceJSON.summary`) gain `"home"` (the name; §5). `SimulatedBackend` gets two invented
  homes so every rule below is testable under `swift test`.
- **Store.** Migration `v013_homes` adds `homes(id TEXT PRIMARY KEY, name TEXT NOT NULL, is_primary INTEGER NOT
  NULL DEFAULT 0, removed_at TEXT, updated_at TEXT NOT NULL)`, a cache like `devices_cache`: it lets the UI, the
  views and MCP name a home while HomeKit is not connected, and it is how a home that disappears is noticed
  (`removed_at`, open question 5). `devices_cache` gains `home_id TEXT` (NULL until the hub next reports the
  device). `homes` is an engine table: the query guard refuses it by name and the views below read it.
- **Primary.** "The primary home" means `HMHomeManager.primaryHome` when HomeKit reports one (its availability on
  Catalyst 26 is unverified this session), else the first home by name. It is only a default (§2, §10).

### 2. The picker and what the selection scopes

The selection is one `HomeID`, stored in the settings table (`homes.selected`, `SettingsKeys`) so it survives a
relaunch and MCP can read it (§8). It defaults to the primary home. It decides what the UI shows and where new
things go; it never arms, disarms, pauses or reorders anything in the runtime.

| Scoped to the selected home | Global (all homes, no picker effect) |
|---|---|
| Devices section and device pages | Credentials |
| Flows list; new Flow; paste / import of a Flow | Approval channels (ADR 0040 §4) |
| Runs drawer and every run list | Settings (all panes) |
| Dashboards list (that home's plus All-homes ones, §7) | The webhook listener and its paths (§3) |
| ⌘K palette results for Flows and devices | Data section: user tables and built-in views (views gain a home column, §7) |

Opening something that belongs to another home (a run link, a notification click, a palette hit, an MCP-saved Flow
announced by ADR 0039's refresh) switches the selection to that home first, so the window never shows a Flow under
the wrong home. With exactly one home the picker is hidden and the selection is that home; with none (HomeKit not
authorized, or only the simulator without homes) the app behaves as today with no home anywhere. Look, position,
keys and the "missing home" row are D-157 and D-158.

### 3. Every Flow belongs to one home

- **Schema.** `flows.home_id TEXT REFERENCES homes(id)` (NULL = unassigned: no homes known yet, §10). SQLite cannot
  drop the column-level `UNIQUE` on `slug`, so `v013_homes` rebuilds `flows` by SQLite's table-rebuild procedure and
  replaces the constraint with `CREATE UNIQUE INDEX idx_flows_home_slug ON flows(coalesce(home_id, ''), slug)`
  (the `coalesce` keeps two unassigned Flows from sharing a slug, which plain `UNIQUE(home_id, slug)` would allow
  because NULLs are distinct). `builtin_flow_runs` and `builtin_flows` are recreated in the same migration (they
  read `flows`; `V010FlowRunsViews.views(reading:)` stays the one source for the migration and the query guard).
- **Engine.** `Flow` gains `homeID: HomeID?`. `FlowProvider.flow(slug:)` becomes `flow(slug:in:)`;
  `FlowRepository.flow(slug:)` likewise; `FlowValidationContext.flowSlugs` holds the slugs of the Flow's own home.
  Send to Flow resolves `target_flow` in the caller's home only, so `notify_all` in Home A and `notify_all` in
  Beach House are two Flows and a call never crosses homes (`unknown_flow` otherwise, as today).
- **New Flows** (new, paste, import, MCP) get the selected home, or the home MCP names (§8).
- **A Flow's home does not change.** There is no "Move to home"; moving is Duplicate to home (§6) then delete. This
  keeps run history, pending approvals (ADR 0040 §3) and dashboards that filter by home consistent without
  rewriting them. Only the migration (§10) sets a home on a Flow that has none.
- **Webhook paths stay globally unique**: there is one listener (ADR 0020) and `/hooks/<path>` carries no home.
  `WebhookServer` already refuses a duplicate at registration (`duplicatePath`); this ADR adds the edit-time check
  `webhook_path_taken` (`FlowIssue`, error) against every home's Webhook triggers, in the inspector, paste, import,
  Duplicate and MCP, so two homes' Flows can never silently fight over a path.

### 4. Devices are per home

- Every device picker in the inspector (Device Event, Device Action, Store's device fields, the D-95 Get state
  picker) offers only the Flow's home's devices. The Devices section shows only the selected home's.
- `"any"` means any device **in the Flow's home**: `DeviceTriggerRegistration` gains `homeID`, and
  `DeviceEventSource` matches an `"any"` registration only against devices of that home; the Device Action `get`
  list form does the same at run time. `set` still rejects `"any"` (ADR 0033 §1, unchanged). A Flow with no home
  (no homes known) keeps today's meaning, all devices.
- A Flow that names a device of another home (only possible from the migration, §10, or a hand-edited document) is
  not stopped: the device keeps working and `Flow.validate` reports `device_in_other_home` (warning) on the step, so
  a running automation never breaks on upgrade. Paste, import and Duplicate cannot produce one (the mapping sheet
  offers only the target home's devices); MCP `create_or_update_flow` refuses it (§8).
- Paste and import map devices into the selected home; the import sheet's ranking (`ImportDeviceRow`) is fed only
  that home's devices.

### 5. Templates

`flow` gains `home` (the name) and `home_id` (the id); the device object in `trigger.device` and in Device Action
output gains `home` (the name). Shapes: `{{ flow.home }}` → `"Beach House"`, `{{ flow.home_id }}` →
`"6A1C…"`, `{{ trigger.device.home }}` → `"Beach House"`. All three are `null` on a Flow with no home.

Why expose the id: names change and repeat, so a Store that keeps rows per home, or a dashboard that joins a user
table with a built-in view, needs a stable key to write (`{{ flow.home_id }}`) and to compare with `home_id` and
`:home` (§7). Why not on the device: a device's home is always the Flow's home (§4), so `trigger.device.home_id`
would duplicate `flow.home_id`; `trigger.device.home` is kept because a message reads naturally with it. The PRD
§6.1 context line and `TemplateValidation`'s known `flow` keys, `ShapeLeaf.device` (`ConfigReader`) and
`docs/TEMPLATE.md` change together. Templates render what the Flow writes, so a home name leaves the Mac only when
a Flow says so (PRD §5).

### 6. "Duplicate to home…"

A Flow's context menu (Flows list and canvas header) gains **Duplicate to home…**, hidden with one home.

1. Pick the target home (a short list of the other homes). The source Flow is turned into a `FlowDocument` in memory
   by `FlowExporter`'s device-ref step (`device_refs` with type, capabilities and hint). It does **not** go through
   `SecretRedactor`: nothing leaves the Mac and no file is written, and credentials are referenced by name already
   (ADR 0019), so redaction would only strip values the owner typed on purpose.
2. The existing import sheet opens (`ImportSheet`, `FlowImportPlan`) with a target-home header ("Duplicate to Beach
   House"). **Mapping** shows one row per device ref: "Living Room Lamp → pick a light in Beach House". A row is
   pre-picked when exactly one device in the target home matches the source device's type, room name and device name
   (case-insensitive); otherwise the candidates are ranked by type and capabilities like an import, with nothing
   pre-picked. Save stays disabled until every row has a device or is explicitly left unmapped (import's rule).
3. **Same slug in the target home**: the import conflict section, Replace / Import as copy, default Import as copy
   (ADR 0029 §1, unchanged). Replace never replaces an enabled Flow without D-134's "What it does" being shown.
4. **Webhook trigger**: the sheet asks for a new path, pre-filled `<path>-<home slug>` (the home name through
   `Slug`), and checks it against every home (§3).
5. **Send to Flow** keeps its slug and so targets the same-slug Flow in the target home; a target missing there is
   flagged in the sheet ("Beach House has no Flow `notify_all`") and stays an `unknown_flow` warning after save.
   `"any"` needs no row: it now means any device in the target home (§4).
6. Credentials and approval channels are global and carry over unchanged; the sheet's credential rows are all
   present by construction.
7. The copy is saved **disabled**, gets a new `FlowID`, keeps no link to the source, has no run history, and opens on
   the canvas with the selection switched to the target home.

A later "same Flow in several homes" is the same sheet with a multi-select of target homes and one mapping block per
home; nothing here prevents it.

### 7. Dashboards and the built-in views

- **Views.** `builtin_device_events` gains `home_id` and `home` (through `devices_cache.home_id` → `homes`);
  `builtin_flow_runs` and `builtin_flows` gain `home_id` and `home` (through `flows.home_id`). No home column is
  added to `device_state_log` or `runs`: HomeKit moves an accessory between homes only by removing and re-adding it
  (new UUIDs), and a Flow never changes home (§3), so the join is exact and nothing needs a backfill. The views keep
  ADR 0031's read-only contract; `homes` joins `UserTables.builtinViewTables` / `viewOnlyTables` as the guard needs.
- **The Home setting.** `dashboards.home_id TEXT NULL` (`v013_homes`): a HomeID is a one-home dashboard, NULL is
  **All homes**. Existing dashboards become All homes, which is exactly what they show today. Dashboard slugs stay
  globally unique (a dashboard may span homes).
- **`:home`.** `PanelQueryParameters.names` gains `:home`, bound to the dashboard's home id, or NULL on an All-homes
  dashboard. Panels filter with `WHERE home_id = :home`; the samples (`Dashboard+Samples`) and the skill use
  `(:home IS NULL OR home_id = :home)` so one panel works in both kinds. All-homes panels can `GROUP BY home`.
  The filter is on `home_id`, not on the name, for the reasons in §1 (repeated and changing names). User tables have
  no home column of their own; a Flow that wants one writes `{{ flow.home_id }}` (and `{{ flow.home }}` for display).
- **The Dashboards list** shows the selected home's dashboards and the All-homes ones, the latter tagged "All homes"
  (D-160). A new dashboard defaults to the selected home.

### 8. MCP (ADR 0039)

`list_devices`, `list_flows`, `get_flow`, `validate_flow`, `create_or_update_flow` and `list_runs` take an optional
`home` argument (a home id, or a name that matches exactly one home; an ambiguous name is an error listing the
candidates' ids and names). Without it the tool uses the app's selected home (`homes.selected`). Results carry
`home: { id, name }` on every device, Flow and run. `runtime_status` gains `homes: [{ id, name, selected, devices,
flows, enabled_flows }]`, so an assistant can discover the homes without an eleventh tool. `create_or_update_flow`
saves into the resolved home, resolves `target_flow` and device ids there, and refuses `device_in_other_home` and
`webhook_path_taken`. `query_table`, `get_run` and `list_credentials` take no home (the views carry the column;
credentials are global). ADR 0039's limits are unchanged: read and author only, a saved Flow is disabled, an
enabled Flow is never replaced, no run, enable or delete.

### 9. Documents and the skill

- **`sereno.flow` gets no home field** and stays `format_version` 1. A Flow document describes a Flow, and a Flow
  moving to another home is exactly an import with a mapping; a home hint would add a user-data string to every
  export for no decision the importer cannot make from the selected home. Device hints keep their current redaction
  (`SecretRedactor`), and nothing new is written.
- **`requires.app_min_version`**: a Flow whose templates read `flow.home`, `flow.home_id` or `trigger.device.home`
  declares `FlowFormat.multiHomeAppMinVersion` = `"0.4.0"` (wins over the 0.3.0 approvals floor), so an older build
  says "needs a newer Sereno" instead of rendering nulls. The `"any"` scoping needs no bump: an older build reads
  `"any"` as all devices, which is today's meaning.
- **`sereno.dashboard`** goes to `format_version` 2 with an optional `home_scope: "home" | "all"` (never a name or
  id); the import sheet gets a Home row defaulting to the selected home for `"home"`, All homes otherwise.
  `DashboardValidator` / `DashboardSQL` accept `:home`.
- **Backups**: see open question 4.
- **Skill** (`.claude/skills/sereno-flows/references/`, ADR 0036): `templates.md` (the three keys), `actions.md`
  (`"any"` is per home; webhook paths unique across homes), `dashboards.md` and `queries.md` (`home_id`, `:home`,
  the `IS NULL` idiom), MCP notes on `home`. Updated in wave 5, not in this change.

### 10. Migration: assigning existing Flows to a home

`v013_homes` only changes the schema; HomeKit's homes are not known when migrations run. A one-time **home
assignment pass** (`HomeAssignment`, FlowServices, a pure function over Flows, devices and homes plus a runner that
writes the result) runs the first time the hub reports homes after the upgrade, and on any later launch while a Flow
has no home. Rules, in order, each a test:

1. Count the Flow's concrete device ids (Device Event, Device Action, Store device fields) by their device's home;
   ids the hub does not know are ignored.
2. All in one home → that home.
3. Several homes → the home with the most of them; a tie goes to the primary home, then to the first by name. The
   Flow is flagged `device_in_other_home` on each foreign step (§4) and keeps running unchanged.
4. No concrete device (only `"any"`, or Schedule/Webhook only): if every Flow that calls it through Send to Flow is
   already in one home, that home (so callers and callees stay together); otherwise the primary home.
5. A Flow that calls another (Send to Flow) and ends in a different home from its target gets `unknown_flow` on the
   step at validation; the pass lists it in its summary.

`"any"` Flows assigned to one home stop seeing the other homes' devices; with one home nothing changes. The pass
writes one summary to the app log (counts only: Flows assigned, mixed, "any" narrowed; no names or ids) and, when
more than one home exists, a one-time notice in the Flows list naming the Flows that are mixed or narrowed (D-161).
Runs, device events and approvals need no backfill (§7). Existing dashboards become All homes (§7).

### 11. Security and privacy

- **No new network surface.** No listener, port, tunnel or outbound call is added; the webhook listener stays one
  loopback listener (ADR 0020) and the approvals listener is untouched (ADR 0040).
- **Home ids and names are user data.** They never appear in `os_log` output except as `.private`, never in the
  assignment summary, crash or diagnostics documents (ADR 0029 §2 diagnostics gains a home *count* only), and never
  in an export (§9). The repository, fixtures and tests use invented names only ("Home A", "Beach House").
- **Nothing crosses homes by accident.** Send to Flow, `"any"` and every picker are home-scoped; a cross-home
  device reference survives only from the migration and is flagged. The selection cannot stop a Flow, so switching
  homes in the UI can never disarm a security automation in the other home.
- **MCP** gains a selector, not a capability: it can name a home it could already see (every device and Flow was
  listed before), and ADR 0039's write limits stand.

## Consequences

### Positive

- The UI matches the owner's mental model and Apple's Home app; same-named devices and Flows in two homes stop being
  ambiguous.
- The same automation can live in two homes as two independent Flows with the same name and slug.
- `"any"` triggers become safe in a multi-home setup; dashboards can be per home or compare homes.
- Single-home users see no change; the migration is a no-op for them apart from the schema.

### Negative / risks

- `v013_homes` rebuilds `flows` (a table rebuild, with views dropped and recreated) on every user's database; it
  needs the CI fixture-database migration test (PRD §9.2) with Flows, runs, approvals and dashboards present.
- Assignment is a heuristic for mixed and device-less Flows; it is flagged, not silent, but it may pick the wrong
  home for a schedule-only Flow, which the owner fixes with Duplicate + delete.
- `"any"` narrows on upgrade for multi-home users: a behaviour change the notice must make visible.
- A slug no longer identifies a Flow; every API that took a slug (FlowProvider, FlowRepository, MCP `get_flow`,
  `list_runs`, the runs drawer links) must carry the home. Missing one is a cross-home bug; the tests in wave 1 and 4
  pin each.
- `HMHome.uniqueIdentifier` is assumed stable on this Mac across launches (the same assumption `DeviceID` already
  makes for accessories); whether it is the same on another Mac of the same Apple account is unverified, which
  matters only for backups (open question 4).

## Implementation plan (waves; one `p1/<task>` branch each; the packages named give the exclusive file lists)

1. **Engine and store** (FlowEngine Model, Template, Config, Dashboard; FlowStore Migrations, repositories, query
   guard). `HomeID`; `Flow.homeID`; `FlowProvider.flow(slug:in:)`; `FlowValidationContext` per home,
   `device_in_other_home`, `webhook_path_taken`; template `flow.home` / `home_id`, `ShapeLeaf.device` `home`;
   `v013_homes` (homes, the `flows` rebuild and unique index, `devices_cache.home_id`, `dashboards.home_id`, the
   recreated views); `FlowRepository`, `DashboardRepository`, `SettingsKeys` `homes.selected`;
   `PanelQueryParameters` `:home`; the fixture-database migration test.
2. **DeviceKit** (core, HomeKitAdapter, SimulatedBackend). `HAPAccessorySnapshot.homeID` / `homeName`,
   `HomeKitBridge.snapshot()`, `Device.home`, `HomeRef`, `DeviceHub.homes`, `HomeKitHealth.homes`,
   `DeviceTriggerRegistration.homeID` and `"any"` matching, `DeviceJSON.summary` `home`, Device Action `get` `"any"`
   per home; `SimulatedBackend` with two invented homes.
3. **Runtime** (FlowServices Runtime, Webhook). The `HomeAssignment` pass and its summary; `homes` cache writes;
   Send to Flow scoped to the home; the webhook path check across homes; `RuntimeStatus.homes`.
4. **UI** (FlowUI Shell, App, Import, Inspector, Devices, Runs, Settings; no App/ change expected). The home picker
   (D-157); selection scoping and cross-home navigation (D-158); Duplicate to home on `ImportSheet` /
   `FlowImportPlan` (D-159); per-home pickers and the inspector's home line (D-161); the migration notice;
   Settings › HomeKit homes list.
5. **Dashboards, MCP, documents, skill** (FlowUI Dashboards, FlowServices MCP, FlowFormat,
   `.claude/skills/sereno-flows/`, `docs/TEMPLATE.md`). The dashboard Home setting and list tags (D-160) and samples
   with `:home`; the MCP `home` argument and results; `sereno.dashboard` v2 and `multiHomeAppMinVersion`; skill
   references; the PRD sentences below once approved.
6. **QA** (every package's tests; the owner's hands-on). A fixture database from the current release through
   `v013_homes`; a two-home simulator pass (same slug in both homes, `"any"` isolation, Send to Flow isolation, a
   webhook path clash, a Duplicate round trip, dashboards per home and All homes, MCP's default home).

Waves 1 and 2 can run in parallel (wave 2 only needs `HomeID`, which wave 1 lands first as its own small commit);
3 needs 1 and 2; 4 and 5 need 3.

## Open questions (owner decides; recommendation each)

1. **Sunrise / sunset location per home.** Today one location in Settings › General serves every solar schedule.
   HomeKit's public API gives no home location (unverified this session). *Recommendation:* an optional location per
   home in Settings › General ("Beach House: use its own location"), falling back to the global one; solar
   schedules use their Flow's home's location. Until then a Beach House sunset Flow fires at the main home's sunset.
2. **Shared homes where the user is not an administrator.** HomeKit may refuse some writes or configuration in a
   shared home (`HMHomeAccessControl.isAdministrator`, behaviour per accessory unverified). *Recommendation:* a small
   "Shared" tag on that home in the picker, no blocking; write failures surface as today's Device Action errors.
3. **Runtime status, health and menu-bar counts.** *Recommendation:* the menu bar and the status item count all
   homes (everything runs regardless of selection, and a hidden failure is worse than a busy count); Settings ›
   HomeKit and `runtime_status` break the counts down per home.
4. **Backups.** *Recommendation:* one backup holds every home; `sereno.backup` v5 adds `homes: [{ ref, name }]` and a
   home ref per Flow and dashboard (names, never HomeKit ids, which may differ on another Mac); restore maps each
   home by name with a picker when a name is missing or repeated.
5. **A home removed from HomeKit.** *Recommendation:* keep its Flows and dashboards, leave `enabled` as it is (an
   iCloud hiccup can hide a home for minutes, and disabling would silently lose the owner's choice), set
   `homes.removed_at`, and show the home in the picker under "Missing homes" with its Flows marked "Home missing".
   Device steps fail as unknown devices; Schedule and Webhook Flows keep running. From there the owner can Duplicate
   to an existing home or delete. If the home returns with the same id, the mark clears.
6. **Notification and approval text naming the home.** *Recommendation:* the Mac's own notifications (ADR 0010,
   D-148's Mac case) add the home name to the subtitle when more than one home exists, because two same-named Flows
   are otherwise indistinguishable and the text never leaves the Mac; Slack, Discord and Teams messages never add it
   automatically (text leaves the Mac only when the Flow says so, PRD §5), and a Flow that wants it writes
   `{{ flow.home }}` in its title.

## Alternatives considered

- **Linked Flows synced across homes** (one edit updates every home's copy). Rejected: devices differ per home, so a
  sync needs a per-home mapping that every edit must re-run; a failed mapping would leave homes silently out of step;
  and a linked change could arm an automation in a home the owner was not looking at. Duplicate keeps each copy
  independent and reviewed. A multi-select of target homes covers the "set up everywhere" case later.
- **One global Flow with a device set per home.** Rejected: every config field that names a device becomes a map,
  the inspector, templates, run history and dashboards all need a "which home was this run" dimension, and
  ADR 0005's twelve action types would grow implicit per-home variants. Two simple Flows are easier to read and test.
- **The selection pauses other homes' Flows** (only the shown home runs). Rejected by the owner: a picker that
  disarms a leak or lock automation in the home you are not looking at is a safety bug, and it makes "what runs"
  depend on window state, which the menu-bar mode (ADR 0028) cannot even show.
- **Homes as tags or folders on Flows.** Rejected: a tag cannot make slugs unique per home or scope `"any"`, Send to
  Flow and the pickers; it would be a filter only.
- **Filter dashboards by home name** (`WHERE home = :home`). Rejected in favour of `home_id`: names repeat across
  shared homes and change on rename, which would silently empty or merge a panel. The views still expose `home` for
  display and grouping.
- **Store a home column on `device_state_log` and `runs`.** Rejected: a join is exact (§7) and avoids a write per
  event and a backfill.

## PRD sentences this ADR needs (approved and applied 2026-12-06)

Applied 2026-12-06 (owner's approval, Jorge, 2026-12-06): each of the five items below is applied as written. In
§9.1 the `devices_cache` and `dashboards` lines gained `home_id` at the end of their column lists, and `homes` is a
new line.

- §6 Flow row: "A directed graph of Actions. Belongs to one home. Has a name, slug (unique within its home),
  description, enabled flag, version (integer, bumps on save), tags."
- §6 Device row: "A DAL entity with a stable ID, name, home, room, type, and a set of typed **Capabilities** …"
- §6.1 context: `"flow": { "name", "slug", "home", "home_id", "run_id", "started_at" }`.
- §9.1: `flows(id, home_id, slug, name, …, UNIQUE(home_id, slug))`; `homes(id, name, is_primary, removed_at,
  updated_at)`; `devices_cache(…, home_id)`; `dashboards(…, home_id NULL = all homes)`.
- §12: "Devices carry the HomeKit home they belong to; the app shows one home at a time and runs every home's
  Flows."

## Related

ADR 0025 §2 (all homes enumerated; this ADR keeps that and adds the home to each device), 0029 and 0036 (the import
sheet that Duplicate reuses), 0031 and 0032 (dashboards and panel parameters), 0022 (template context), 0020 (one
webhook listener), 0039 (MCP), 0040 (global approval channels, pending approvals unaffected), 0024 (solar location,
open question 1); D-157 to D-161.

## Notes

- 2026-11-30 (QA round 1, waves 1–2): `FlowRepository.assignHomes` leaves a Flow unassigned, and out of its result,
  when its slug is already taken in the target home (a Flow made there while this one had no home), instead of
  failing the whole pass on `idx_flows_home_slug` at every launch; the §10 runner should list such a Flow in its
  summary (count only). `HomeRepository.upsert` treats several homes flagged primary as none flagged, as
  `HomeInfo.primary(of:)` does, so the store and the hub agree on the primary home. `DeviceEventSource` asks the hub
  for the home of a device it has not learned yet on that device's first change, so an `"any"` trigger scoped to a
  home does not miss changes between a backend's connect and the next reconcile.
- 2026-11-30 (QA round 2, wave 3): the home sync runs one pass at a time (`AppRuntime.syncHomes` chains them):
  the hub's home report, the connect task, `reloadFlows()` and editor saves could start two interleaved passes, and
  the second counted every Flow the first had just assigned as a slug clash, so the notice listed them falsely; a
  Flow is now a slug clash only while it is still stored without a home. A generated Webhook secret's plain name
  `webhook.<flow>.<action>` now belongs to one home, recorded in `settings` (`webhook.secret_owner.<name>`, a home
  key, never exported): the oldest Flow with the slug claims it (at registration, and at every home sync for Flows
  that are off), and every other home's Flow keeps `.<home key>` for good, so deleting the owning Flow no longer
  hands its secret to another home's Flow with the same slug. `env.sunrise` / `env.sunset` use the Flow's home's
  effective location, as its solar schedules do: `RunEnvironment.environment(at:home:)`, defaulting to
  `environment(at:)` for environments written before homes.
- 2026-12-01 (final QA, implementation item 6): the assignment pass now waits for the devices as well as the homes
  (`devicesConnected`, set once `hub.connectAll()` returns): HomeKit announces its homes on the first enumeration,
  before the hub has fetched the devices, and a pass at that moment counted no device of any home and sent every
  Flow to the primary home for good (a Flow's home never changes, §3). With one home this was invisible. The PRD
  §9.2 fixture-database test now exists end to end: `Fixtures/databases/pre-homes-v012.sql` (written by a runtime
  without homes, checked to be exactly v012 in FlowStore) is opened by FlowServices' `HomesUpgradeTests` with the
  two-home simulator and with one home. Settled while building, recorded here: "the primary home" is the home
  HomeKit flags primary (`HMHome.isPrimary`; `HMHomeManager.primaryHome` is deprecated), else the first by name;
  D-160's Home popup lives on the Add sheet and in the Dashboards list row's Home submenu (there is no dashboard
  settings sheet), so a dashboard may change home while a Flow may not; QA round 3 (dashboards follow the picker,
  runs listed per home in the query, sample panels filter by `:home`) needed no change here. Known, accepted: a
  waiting Mac question re-posted at the first launch after the upgrade may lack the home subtitle (it is re-posted
  before the pass runs; only with more than one home); backup v5 restore maps homes by name in the runtime only,
  there is no restore UI yet.
