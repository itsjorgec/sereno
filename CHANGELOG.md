# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
once it has a first release.

## [Unreleased]

### Added — 2026-12-17 (webhook secrets: copy, never reveal; ADR 0047, D-181)

- ADR 0047 Accepted (owner, 2026-12-17), rewritten from "shown once" to "copy any time, never reveal"; D-181 Accepted.
  Under a Webhook trigger's empty Secret field the inspector shows `•••••••` with **Copy** and **Rotate**. Copy asks
  for Touch ID (or the Mac password) on every press, whatever the Touch ID setting says, then puts the generated
  secret on the clipboard local only (no Universal Clipboard), expiring after 2 minutes, marked concealed and
  transient; Sereno clears it itself after 2 minutes if it still holds the item. Rotate confirms, asks Touch ID,
  stores a new value (the old one gets `401` at once), copies it, and re-arms an open test listener session (its list
  stays). A user-chosen credential gets neither button. No reveal, no log of the value, no MCP path.
- The test listener's secret help line spans the section's width (it sat in the control column with an empty label
  area beside it), and for a generated secret reads "Copy the secret above and send it as the X-Sereno-Secret header,
  or add ?secret= to the address."

### Added — 2026-12-15 (webhook test listener, ADR 0046, D-180)

- The Webhook trigger's inspector has a **Test requests** group: Listen arms the trigger's path for ten minutes (even
  while the Flow is off, or before it is saved) and lists each request, newest first, with Sereno's answer and the
  true reason for a refusal: Captured, Ran (an enabled Flow runs as usual, with Open run), Wrong secret, No secret,
  Wrong method, Not JSON, Too large, Headers too large, Malformed, Rate limited. The selected request shows its Body
  (the JSON tree), Headers and Query, with credentials masked; Copy JSON and ⌘C copy it masked. The address to post
  to has Copy; on a loopback-only server a warning links Settings › Webhook server. "Listen 10 more minutes" appears in
  the last minute; Stop, Listen again and Clear; the list stays after a stop until the Flow closes. Requests to paths
  nothing uses show as one "Also N requests to …" line. Edits of Path, Methods or Secret re-arm the session; another
  Flow owning the path refuses (or stops) it with that Flow's name. While listening, the trigger node's footer reads
  "Listening · 6 min left · 4 requests". VoiceOver announces each request.
- "Use as sample event" makes a captured request SAMPLE EVENT (and the input of "Test this action" on the step right
  after the trigger) for the open Flow, in memory only, with "Use last run" to go back; a refused request with a JSON
  body offers "Use body as sample event".
- Captures live in memory only: never the database, logs, backups, exports, diagnostics or MCP. The listener never
  changes the bind address or port; a captured request on a disabled Flow answers `200 {"captured": true}` and runs
  nothing.
- Webhook response standard (ADR 0046 §10): every error answer of `/hooks/*` is an RFC 9457
  `application/problem+json` body (`type`, `title`, `status`, sorted, no whitespace), the same bytes for an unknown
  path, a missing secret and a wrong secret; a `detail` only after a correct secret. Status codes, `Allow` and
  `Retry-After` stay; `429`'s `Retry-After` is the seconds until the rate window admits the sender again. A caller that
  read `error` from a `400`, `500` or `504` body reads `detail` now.
- Docs: mockup 13 says "Answered 401." (the 401 now carries the problem body); ADR 0046 §10's `Retry-After` row
  describes what the server sends, with a dated note.

### Docs — 2026-12-15 (webhook test listener accepted; show-once secrets proposed)

- ADR 0046 Accepted with the owner's answers: test requests run an enabled Flow; a capture on a disabled Flow
  answers `200 {"captured": true}`; a chosen sample is not kept across relaunches; the "requests to other paths" line
  stays; ten minutes, newest 20, the existing rate limit shown as "Rate limited". D-180 Accepted. PRD §7.1 T3 gains
  the approved test-listener bullet.
- Webhook response standard (ADR 0046 §10, amends ADR 0020; PRD §7.1 T3 "Responses"): status codes unchanged; every
  error answer carries an RFC 9457 `application/problem+json` body instead of an empty one or `{"error": …}`, the same
  bytes for an unknown path, a missing secret and a wrong secret; `429` keeps `Retry-After`, `405` keeps `Allow`.
- ADR 0047 (Proposed) and D-181 (Proposed): a webhook secret Sereno generates is shown once in the trigger's
  inspector with Copy (local-only clipboard, two-minute expiry) and "Copy it now; Sereno won't show it again.";
  "Rotate secret" replaces it at once after a confirm. No reveal, no MCP path. ADR 0019 carries a dated note.

### Docs — 2026-12-14 (webhook test listener proposed)

- ADR 0046 (Proposed), D-180 (Proposed) and mockup 13: a Listen button on the Webhook trigger's inspector arms its
  path for ten minutes, even while the Flow is off, and lists each request with Sereno's answer and the true reason
  for a refusal (wrong secret, wrong method, too large, rate limited; the caller still gets the same empty `401`).
  Captures stay in memory with credentials masked, run nothing on a disabled Flow, never reach MCP, and one can
  become the inspector's sample event. The PRD sentence and six questions await the owner.

### Docs — 2026-12-08 (iPhone companion proposed)

- ADR 0045 (Proposed): a read-only iPhone companion and small widgets (for HomeView, which shows only iPhone
  widgets), fed by signed snapshots the Mac publishes, off by default, into the user's CloudKit private database in
  end-to-end-encrypted fields. The Mac stays the only engine and reads nothing back. Wave plan and hardware spikes in
  `docs/plans/2026-12-08-iphone-companion.md`; PRD and README sentences await the owner's approval.

### Changed — 2026-12-07 (disabled Flows in the Flows list, D-179)

- A disabled Flow's row in the Flows list shows an outlined "Disabled" pill after its name, and its status dot is a
  grey ring whatever the last run was, so a green dot no longer reads as "enabled". Every dot has a tooltip and
  spoken label ("Last run succeeded 9 min ago", "Last run failed …", "Never run"), and VoiceOver reads "disabled".

### Fixed — 2026-12-07 (⌘? opens Docs)

- ⌘? (Help › Sereno Help) opens the Docs section again (D-172). Sereno Help is now the system's own Help item
  (`showHelp:`), which the app delegate relays to Docs; the custom ⌘? key command that replaced it never fired,
  because macOS gives ⇧⌘/ to "Show Help menu" unless the standard Help item owns it. The bare `?` still opens the
  keyboard map.

### Fixed — 2026-12-07 (Run Command after an in-place rebuild)

- Run Command no longer fails every run with `command_unknown` ("No script … in Sereno's scripts folder.") after the
  app is rebuilt in place while it runs. The macOSBridge now resolves the Application Scripts folder once, at load,
  instead of asking Foundation on every call; that lookup re-reads the code signature from disk and fails for the
  rest of the process's life once the universal binary is replaced. Only a relaunch used to recover.

### Added — 2026-12-06 (MCP dashboards and capability aliases, ADR 0044)

- Six MCP tools (nineteen in all): `list_dashboards`, `get_dashboard` (a `sereno.dashboard` document, redacted like
  File › Export…), `validate_dashboard` (the paste checks plus a dry run of every panel's SQL through the read-only
  panel query path; at most 100 panels), `create_or_update_dashboard`, `list_capability_aliases` and
  `create_or_update_capability_alias`.
- An assistant creates dashboards with a fresh id and replaces only a dashboard it created that nobody has saved in
  the app since; any other is refused with "delete or rename it in Sereno". Migration v015 adds
  `dashboards.mcp_saved_at` for that rule; every save in the app clears it.
- An assistant may add capability aliases (Writable always off) but cannot change one an enabled Flow uses, or a
  Writable one. Nothing is deleted over MCP. No `get_settings` (ADR 0044 §7).

### Added — 2026-12-06 (in-app Docs, ADR 0043; D-171 to D-178)

- A Docs section in the sidebar (Help › Sereno Help, ⌘?): 23 pages bundled from `docs/guides/`, a page list with
  search, callouts, code with Copy, tables and images, Learn more links from the inspector, and example cards with
  Copy and Open in Sereno (the ⌘V import sheet, marked "From Sereno Docs").
- `DocsKit`, a Foundation-only package: front matter, Markdown to a block tree, links and anchors, the search index,
  and the drift tests that keep the pages valid.
- MCP tools `list_docs` and `read_doc`: read-only access to the same pages.

### Changed — 2026-12-06 (guides)

- The template language guide moved from `docs/TEMPLATE.md` to `docs/guides/templates.md`; `docs/TEMPLATE.md` is a
  pointer.
- `docs/guides/approvals-setup.md`: each step's Open, Copy, Save as credential, Required and Sereno lines are a
  nested list, so they render as separate lines (no wording change).

### Docs — 2026-12-06 (in-app Help proposed)

- ADR 0043 (Proposed): the Markdown guides under `docs/guides/` become the app's Help, bundled at build time and
  drawn natively in a Sereno Help window (⌘?) with search, "Learn more" links, runnable examples and two read-only
  MCP tools; UI rules D-171 to D-176 (Proposed). The onboarding PRD is now "Help, onboarding and guided tutorials",
  with Help as its first wave and ten questions for the owner (H1 to H10).

### Docs — 2026-12-06 (owner acceptances)

- ADRs 0035 to 0039 are Accepted (OAuth 2.0 credentials, ADR 0035, is approved to build and not built yet). The ADR
  index now shows ADR 0041 as Accepted and ADR 0005 as amended by ADRs 0040 and 0042 (thirteen types).
- Every Proposed UI rule in `docs/DECISIONS.md` (52 rows, D-62 to D-162) is Accepted; the earlier status text stays
  in each row.
- `docs/PRD.md`: the Approval action is §7.2 A9 (so A8, A9, A10 run in order), with `ignore_flow_writes`, waiting
  runs, the approvals tables, the `sereno.approval` notification category and the tunnel paragraph (ADR 0040);
  Flows and devices belong to a home (ADR 0041); the MCP server is local Streamable HTTP on port 8643 inside the
  app (ADR 0039), with the listener ports 8642 webhook, 8643 MCP, 8644 OAuth redirect and 8645 approvals; an
  action is one of 13 types; §18 questions 1, 2, 3 and 5 are marked resolved.

### Changed — 2026-12-06 (Data grid headers, D-170)

- Data grid column headers show the column name only: the type tag beside the title is gone (open tables, built-in
  tables, query results, dashboard table panels), so a number column's name no longer truncates to make room for
  it. The type is the first line of the column's header menu ("Number column") and still shows in the Columns
  popover.

### Added — 2026-12-05 (Run Command, ADR 0042)

- Run Command, a thirteenth action that runs a script you put in Sereno's scripts folder (Apple's user-scripts
  folder for the app, `~/Library/Application Scripts/<signing id>`). Sereno can list and run scripts there but
  cannot write to the folder, so it never creates or changes one. Only a file in that folder can run, never a path
  a Flow names. The Flow stores the file name (a lowercase slug with no extension), plus `params`.
- Scripts start with a `#!` line and a full interpreter path (not `/usr/bin/env`) and describe themselves with
  `# sereno:` header lines: `name`, `description`, `output` (`json`, `text` or `none`), `timeout` (1 to 3,600
  seconds, default 120), `param` (string, integer, number, boolean or enum, with `required`, `default`, `min`,
  `max`, `flag` and `pattern`) and `help`. Arguments are passed as an argument list, never through a shell, and a
  value never starts with `-`.
- Settings › Commands: the scripts folder with Open Scripts Folder, a copyable Terminal setup for an example, and
  one row per script with its status (Ready, Needs approval, Changed since approval, Not executable, Invalid,
  Running, Still running), Test run, Reveal in Finder and Revoke approval. A script is approved with Touch ID or
  your password after you read the whole file; any change to the file stops its runs until you approve it again.
  Approvals stay on this Mac and are not exported or backed up.
- The inspector lists approved scripts and builds a parameter form from the header; run history shows the
  arguments and an exit summary; the import sheet reports which scripts a document needs and whether they are
  Ready; the canvas node warns when a script is missing, unapproved or changed.
- Limits: 1 MiB of output (a JSON script's output becomes the step's `output`), the last 8 KiB of error output, one
  run at a time per script, and no secrets or credentials in parameters. Sereno cannot stop a script that
  outlives its timeout; the row shows "Still running" until it exits.
- An assistant connected over MCP gets a read-only `list_commands` tool (eleven tools in all). It cannot approve,
  run or write a script. The sereno-flows skill documents `run_command` and the header so an assistant can draft
  a script for you to place and approve.
- Guide: `docs/guides/run-command.md`, with the Ookla speed test as the worked example.

### Added — 2026-11-30 (multiple homes, Flow format 0.4.0)

- Multiple HomeKit homes (ADR 0041). A home picker chooses what the window shows; every home's enabled Flows keep
  running whatever is selected. With one home nothing looks different. Every Flow belongs to exactly one home and
  slugs are unique per home, so two homes can each have a `porch_light`. New, pasted and imported Flows go to the
  selected home; the `sereno.flow` document has no home field and stays `format_version` 1.
- Device Event and Device Action `"any"` mean any device in the Flow's home. Send to Flow finds its target in the
  caller's home only (`unknown_flow` otherwise). Webhook paths stay unique across all homes: a clash is the error
  `webhook_path_taken`. A step naming a device of another home is the warning `device_in_other_home` (only after
  the upgrade or from a hand-edited document).
- Duplicate to home… (Flow context menu, hidden with one home) copies a Flow into another home through the import
  mapping sheet; the copy is saved disabled. There is no move: duplicate, then delete.
- Settings › General: the sunrise and sunset location is set per home. Settings › HomeKit lists your homes with
  per-home device and Flow counts. With more than one home, Mac notifications carry the home name as the subtitle.
- Dashboards have a Home setting: one home, or All homes (existing dashboards became All homes; a new one defaults
  to the selected home). The Dashboards list shows the selected home's dashboards plus the All-homes ones, tagged
  "All homes". A panel's SQL may use `:home` (the dashboard's home id, or NULL on an All-homes dashboard):
  `(:home IS NULL OR home_id = :home)` works on both. Any parameter other than `:from`, `:to`, `:bucket_seconds`
  and `:home` is now an error in `sereno-validate` and fails the panel. The Data tab's query mode binds none.
- Templates: `{{ flow.home }}` (name), `{{ flow.home_id }}` (stable id) and `{{ trigger.device.home }}` (name),
  all null on a Flow with no home. A Flow that reads one declares `requires.app_min_version: "0.4.0"`.
- `builtin_device_events`, `builtin_flow_runs` and `builtin_flows` gain two last columns, `home_id` and `home`
  (the name). The `homes` table itself is refused by the query guard: read homes through the views.
- MCP: `list_devices`, `list_flows`, `get_flow`, `validate_flow`, `create_or_update_flow` and `list_runs` take an
  optional `home` (an id, or a name that matches exactly one home; without it, the selected home). Results carry
  `home: { id, name }`, and `runtime_status` lists the homes with their device and Flow counts.
  `create_or_update_flow` saves into the resolved home and refuses a device of another home or a webhook path
  another Flow uses. The sereno-flows skill documents all of it, with a new example, `door-opened-while-away-home`.
- Formats: `sereno.dashboard` is `format_version` 2 with an optional `home_scope` (`"home"` or `"all"`; version 1
  files still import); `sereno.backup` is `format_version` 5 with `homes`, `flow_homes` and `dashboard_homes`
  (home names only, never HomeKit ids). The app version is 0.4.0.
- On upgrade, each existing Flow is assigned to the home of its devices, with a one-time notice.

### Added — 2026-11-30 (approvals, Flow format 0.3.0)

- A twelfth action, Approval: a Flow can stop and ask you a question, and carry on down its Approved or Denied
  branch when you answer. The run waits (shown as Waiting in the Runs drawer, with a Cancel button) and holds no
  runtime slot; it survives quitting and relaunching Sereno. A timeout answers for you (Denied unless you chose
  Approved, which shows a warning). Only a person can answer: never another Flow, a template, the HTTP Request
  action or an assistant over MCP (ADR 0040; D-142 to D-145, Proposed).
- Settings › Approval channels: where the question appears. This Mac's notifications (Approve and Deny buttons that
  need an unlocked Mac), a Slack channel, a Discord channel or a Microsoft Teams channel. Slack, Discord and Teams
  buttons reach this Mac through a public address you provide with your own tunnel (Tailscale Funnel, or Cloudflare
  Tunnel for Slack and Discord); Sereno never opens a public port, never runs the tunnel, checks every request's
  signature, and sends nothing until a Flow asks a question. Teams needs Tailscale Funnel and your Microsoft tenant
  id. Each channel has a "Show me how" setup guide and a "Check reachability" button (D-146, D-147, D-148).
- Device Event trigger: a new "Ignore changes made by Flows" switch, so a Flow that turns a light on does not start
  the Flow that watches that light (D-144).
- Backups carry approval channels (backup format version 4); open questions are never exported. The sereno-flows
  skill and `sereno-validate` know the Approval action.

### Added — 2026-11-23 (tables)

- Right-click a cell in any table that filters (Devices, Credentials, Data, Dashboards, Custom capabilities, an open
  Data table) for "Filter for “…”" or "Exclude “…”" at the top of the menu: the table narrows to that value, or
  leaves it out, with an ordinary filter chip (D-141). A cell with several values, such as a device's controls,
  offers one "Filter for" line per value.

### Fixed — 2026-11-18 (settings)

- Settings › Advanced › Device event log › Excluded capabilities now shows the name you gave a characteristic in Custom capabilities, in the picker and on the chips (D-140). A Hidden one is still listed there, marked Hidden, so you can stop it being logged.

### Added — 2026-11-17 (mcp)

- An MCP switch in Settings: an assistant on this Mac (Claude Code, Cursor or any MCP client) can connect to
  Sereno, read the devices, Flows, runs and tables, and write new Flows. A Flow it writes always lands disabled;
  the assistant never runs a Flow, enables one, deletes one or writes to a device. Settings › MCP shows the URL and
  copies either the Claude Code command or a JSON snippet for other clients.
- The connection is loopback only (this Mac, nothing on the network) behind a token kept in the Keychain; Touch ID
  guards turning it on, showing and copying the token, and Rotate. ADR 0039, D-139.
- The `sereno-flows` skill learned to use the server when it is connected (devices from the app, validation before
  saving).

### Fixed — 2026-11-17 (late connect)

- A Flow triggered by a device whose backend connected late could miss the first change.

### Fixed — 2026-11-17 (redactor)

- Exporting a backup or diagnostics with a very long text value could hang the app for seconds; the secret
  redactor now takes time in step with the text's length (1 MB in well under a second), dense `key=value` text
  stays fast, and an auth token right after a non-Latin character (`漢Bearer …`) is masked again.

### Changed — 2026-11-16 (inspector)

- The owner's words: "for http requests, I like the postman like, option A. but only for http requests, I don't
  like this option for device events. I still like 'alt b' for device actions just cleaned up." So every node's
  inspector is the cleaned-up form: the name, then "Device Action · hall_lights_on auto" on one line, no type
  description, no CONFIGURATION heading, hairlines between groups. A problem shows once, under its field, with the
  field outlined; the red banner that repeated it is gone, and a problem with no field (a node no trigger reaches)
  is one thin line with "Show on canvas ›". An empty Headers or Query section is one line "none · Add ⋯"; a filled
  one is compact key · value rows with "+ Add key", and Raw JSON / Copy JSON / Paste / Clear live in its ⋯ menu.
- The HTTP Request node reads like a request: Method and URL on one line, then tabs Params · Headers · Body · Auth ·
  Settings (⌘⌥← / ⌘⌥→ switch them). Params and Headers are a grid with a tick box per row: an unticked row stays in
  the editor while the Flow is open but is not sent or saved. Auth picks a saved credential and writes the
  Authorization header (Bearer or Basic) or a query parameter for you. On error, Retry and Timeout move into
  Settings. A small "2 problems" pill in the header lists what is wrong and jumps to it.

### Added — 2026-11-16 (held for)

- A Device Event trigger can now wait for a state to last: "Held for" (for example 10 minutes) fires the Flow once
  the condition has held that long, and not again until it stops and starts again. "Toilet light off for 10 minutes
  → read the fan → if it is on, turn it off" is now one run per real ten-minute-off instead of a run per light-off
  plus a Delay. Turning the light back on before then cancels the wait. The Flow sees when the wait started
  (`held_since`) and how long it was (`held_for_seconds`); the canvas reads "… becomes Off for 10 min".

### Fixed — 2026-11-16 (fast on/off)

- A light switched on and off within a second could stay "on" in Sereno and never fire its off trigger. Sereno now
  re-reads an accessory shortly after each change (about 1.5 s), so the off is logged and fires its trigger, late
  by that much at most.

### Fixed — 2026-11-16 (app icon after a rebuild)

- The rebuilt app showed the generic icon in the Dock, AltTab and notifications until the bundle folder's date
  changed; the build script now refreshes it.

### Added — 2026-11-16 (custom capabilities: which devices use one)

- Each row of Settings › Custom capabilities now opens, with the arrow before its name or → / ←, to a small table of
  the devices that report that characteristic: device, room and its current value (with the name's unit or label,
  or the raw value when it has no name yet). Double-click a device, or press ↩, to open its page; Back returns to the
  list with the same rows still open. Rows stay open while you sort, search or filter, until the window closes.

### Fixed — 2026-11-16 (error messages carry no values)

- A refused Device Action write no longer puts the refused value in the run step's error ("The value is not valid for
  brightness."), and exporting capability aliases logs how many unreadable stored rows it left out (a count only).

### Added — 2026-11-16 (custom capabilities)

- You can now give a name to the vendor characteristics Sereno shows as "Characteristic E9A1C40D" (Eve's consumption,
  a status light, a display mode). Settings › Custom capabilities lists every one your devices report; name it
  once, with a unit and what kind of value it is (on/off, number, text or a list of labelled values), and the name
  shows on every device that has it: the device page, the Devices table, the pickers, the canvas and the Device
  events table. If the vendor's number is really a temperature, or its switch is really an on/off, you can have it
  treated as that standard capability, so a Flow uses it by the standard name. Nothing is written to a device until
  you turn Writable on for that characteristic, and a characteristic HomeKit marks read only never is. Your names
  travel in "Export everything" (backup `format_version` 3, older backups still restore, with Writable off), and as
  a small file you can copy with ⌘C and paste on another Mac with ⌘V; the assistant skill reads and checks that file
  too. Slugs in Flows, the device log and dashboard queries stay `custom(<UUID>)`. Awaiting your hands-on pass
  (ADR 0037 and D-130 to D-132 are still Proposed).

### Security — 2026-11-16

- Turning on a Flow that writes a custom (vendor) characteristic on a lock, alarm or garage door, or on "any device",
  now asks for Touch ID like the other sensitive writes, and the import sheet flags it.

### Fixed — 2026-11-16 (custom capabilities)

- A List custom capability copied with ⌘C now pastes back and restores from a backup: an empty label is allowed
  everywhere, a label is at most 64 characters, and lists, raw values, documents and pasted text have size limits
  (256 values, 64 characters, 1,000 aliases, 10 MB).
- In the custom capability editor, the Hidden switch sits on the same line as its label (it reads "On" / "Off" like
  Writable), and the "Used by" line now has a line of its own above Cancel and Save, cut short with "…" and shown
  in full in its tooltip, instead of running under the buttons. The highlight on Writable, when the editor opens from
  the table's switch, stays inside the row and goes away at the first change.

### Changed — 2026-11-16 (Devices table)

- Characteristics you have not named no longer appear in the Devices table's Readings cell, even when HomeKit gives
  them a name, and the "+N other" count for them is gone; named ones read "Consumption 42.6 W". Say if you want
  unnamed ones back.

### Added — 2026-11-15 (Touch ID)

- Sereno can now ask for Touch ID (or your Mac password, if there is no Touch ID) before the actions that matter
  most: turning on or saving a Flow that locks or unlocks a door, sets the alarm or moves a garage door; opening the
  webhook server to your network; Export everything and Export diagnostics; deleting a credential; and turning this
  check off. Cancel the dialog and nothing happens, with no message. Running, testing, device writes from the app
  and exporting a single Flow never ask. The switch is in Settings › General › Security and is on by default; on a
  Mac that can confirm with neither, the switch is hidden and the app asks as it did before. Awaiting your
  hands-on pass (ADR 0038 and D-133 are still Proposed).

### Security — 2026-11-15 (review fixes)

- The assistant skill no longer takes a pasted document's own text ("User confirmed: unlock front door" in a note) as
  your permission. Confirmations, hosts and "unsafe" opt-ins must come in your own message, and before it returns a
  Flow it did not write it lists every device write, web host, credential sent, `insecure_tls` and webhook without
  a secret. It never asks you for a secret value.
- Exports and diagnostics now also hide values under `api-key`, `apikey`, `private_key`, `access_key`, `secret_key`,
  `credential` and `cookie` keys, `Token …` authorisation values, the user and password in a web address
  (`https://user:pw@host`), AWS key ids, and shorter (24+ character) random keys.
- Exporting a single Flow, and copying actions on the canvas (⌘C), now hide typed tokens the way the other exports
  do: an `Authorization` header you typed into a Flow becomes `•••`, while `{{ credentials.name }}` references and a
  webhook's credential name are kept. Paste a copied Flow back and re-pick the credential instead of typing it.
- The menu bar's "Run Flow" now refuses a Flow that was turned off after the menu was drawn.
- A "matches regex" rule now refuses text over 64 KB and patterns over 512 characters (the rule is false and its
  output says why), so a pathological pattern cannot freeze a run.
- `scripts/build-app.sh` now builds the signed app as Release, without `get-task-allow`, so other processes of the
  same user cannot attach to it; `--debuggable` brings Debug back, and a signed build fails if `get-task-allow` is
  present without it.
  Xcode puts `get-task-allow` into Release too, so the script now re-signs the Release app without it.

- Data › Import… now refuses a file over 10 MB (checked before it is read) and more than 200,000 rows, for CSV and
  JSON, with the same "The file is … MB; the limit is …" message as Add table from CSV; the write itself also stops
  at the row limit.
- A Store action can no longer fill a table with generated columns: after 128 per table, new keys stay in the row's
  JSON (still readable with `json_extract`) and the Store keeps working instead of failing at SQLite's 2,000-column
  limit.
- Exported CSV cells that are text and start with `=`, `+`, `-`, `@`, a tab or a return get a leading `'`, so
  Excel or Numbers shows them as text instead of running them. Importing that file again keeps the `'`.
- Index names for a table's columns now join the parts with `__` (`__` is no longer allowed inside a table or column
  name), so table `a` with column `b_c` and table `a_b` with column `c` cannot take the same index name. Existing
  indexes keep their names; no migration.
- Data queries refuse every `pragma_*` function, not a fixed list of them.

- The import sheet now says what a Flow will do before you import it, read from its actions rather than from what
  the file claims about itself: a new "What it does" section lists the devices it writes to (with the capability),
  the addresses it calls (marked "insecure TLS" when certificate checks are off), which credentials it sends to
  which address, its webhook addresses (and when Sereno will generate the missing secret), and any device named by
  a raw id. Lock, garage door and security system writes, insecure calls and raw ids are shown in the warning
  colour (D-134, Proposed).
- A Flow file that names a device by its raw id instead of a device reference now gets a warning in the import
  sheet and from `sereno-validate`: import cannot ask which of your devices it means, and the Flow would use that
  device if it is in this Home. The file still imports, disabled.
- Error messages, alerts and the import sheet no longer show a file's own text at any length: a wrong `format`, an
  unknown key, a bad device reference name, a device type or a capability is cut to 64 characters, and a device
  row shows at most eight capabilities, then "+N".
- Pasting on the canvas (⌘V) now refuses clipboard text over 10 MB before reading it, as pasting a Flow on the Flows
  list and File › Import… already did.

- A Flow that passes outside text into a web request (a webhook body, a feed title, a device name another Home member
  set, a CSV cell) can no longer be tricked into sending one of your saved credentials: text that merely reads
  `$credential:slack_token` is now sent as that text. `{{ credentials.name }}`, and a `$credential:name` you typed
  into the request yourself, still send the secret. Each run gets its own random marker for its credentials, so a
  marker copied from another run does not work either.
- A web request that is redirected to a different site, port or from https to http is no longer followed: the Flow
  gets the redirect answer itself, as when "follow redirects" is off. Before, custom headers such as an `X-Api-Key`
  went along to the new address. Redirects within the same site are still followed.

- The webhook server no longer stops answering after its 32nd call. It used to accept 32 connections in its whole
  life and then leave every later caller waiting until it gave up; now it serves up to 32 at once, for as long as
  it runs, and a caller beyond that is turned away at once instead of left hanging.
- With the webhook server open to the local network, broken or oversized requests now count against the
  60-a-minute limit too, and once a device is over the limit everything it sends gets "429 Too Many Requests".
- The developer launch options that load a Flow from a file (`--run-fixture`, `--map-device`) exist only in
  developer (Debug) builds, so another program on the Mac can no longer start the app with a Flow of its own
  choosing. Even there the loaded Flow stays off unless `--enable-fixture` is given too.
- The runtime gains a "run only if it is on" command for "Run Flow" in the menu bar, so a Flow turned off since
  the menu was built can be refused; the menu bar switches to it in a follow-up change. The Run button in the
  editor still runs a Flow that is off, as before.
- The webhook Secret field's help no longer says that leaving it empty lets anyone call the webhook. It never did:
  "Leave empty and Sereno generates one, named webhook.<flow>.<trigger>, in Credentials." The assistant skill says
  the same.

### Security — 2026-11-15 (hardened runtime)

- Sereno and its AppKit helper bundle now run with the Hardened Runtime, with no exception entitlements.
- The app declares the location entitlement the Hardened Runtime requires for "Use my location" (sunrise and sunset
  schedules); without it macOS would silently refuse the request.
- `scripts/build-app.sh` now verifies the signature (`codesign --verify --deep --strict`), checks the runtime flag on
  both bundles and prints the entitlements; any failure stops the build.
- README gains a Security section; SECURITY.md gains a contact placeholder; ADR 0018 records the entitlement audit.

### Added — 2026-11-15 (the assistant skill writes Data-tab queries)

- The `sereno-flows` skill now also answers "how many times did my lamp turn on each day?" with one read-only SQL
  query to paste into Data › Query, with ten worked examples over the device log, run history and user tables
  (`references/queries.md`), and offers to turn it into a dashboard panel (ADR 0036 note).

### Security — 2026-11-15 (webhook server hardening)

- A webhook caller can no longer find out which webhook addresses exist: a wrong address, a missing or wrong secret,
  and a wrong method without the secret all get the same "401 Unauthorized" answer. "Method not allowed" is only
  said to a caller who knows the secret. Before, an unknown address answered "404 Not Found".
- With the webhook server open to the local network, each device on the network can call it at most 60 times a
  minute; beyond that it gets "429 Too Many Requests" and no Flow runs. Calls from this Mac are never limited.
- A request with more than 100 header lines is refused. A body over 1 MB is still refused before it is read, and a
  caller that stops halfway is still disconnected after 10 seconds.
- The webhook log line now also says whether the call came from this Mac; it still never holds the secret,
  headers or body.

### Fixed — 2026-11-15 (HomeKit last event, webhook port)

- Settings › HomeKit no longer says "No events yet" while devices are reporting: "Last event" now counts every
  notification HomeKit sends, including a sensor repeating the value it already had (before, only a real change
  counted, while "Last seen" counted both).
- Saving or editing a Flow with a Webhook trigger no longer makes the listener stop and start again on the same port
  too fast, which logged "Address already in use" and could leave the webhook marked failed. Starting the listener
  twice is now harmless, and a restart waits for the old socket to close.

### Fixed — 2026-11-15 (popup heights in footers)

- The Data table's "Rows per page" popup was 24 pt next to the 28 pt Prev and Next buttons; it is now 28 pt. A popup in
  a toolbar, header or footer row takes the row's control height.

### Fixed — 2026-11-15 (schedule time zone)

- A scheduled Flow with the default time zone ("System") never fired: the scheduler refused it, so the trigger was
  never armed. "System" and an empty time zone now mean this Mac's zone, as the inspector says. The Flow's schedule
  also now refuses, while you edit it, an interval over 366 days or a sunrise/sunset offset over 1440 minutes,
  which the scheduler already refused.

### Fixed — 2026-11-15 (date picker time fields)

- The hour and minute fields in the date picker's calendar are sized from their font, so the digits no longer show as
  "…" or cut off ("2:").

### Changed — 2026-11-15 (the window remembers its size; the Flow fits a resized window, D-126)

- Sereno reopens its window at the size and place it had when you quit, and in full screen if it was in full
  screen. The first launch still opens at the default size.
- When you open a Flow it is fitted to the window, and it now stays fitted when you make the window bigger or
  smaller, go full screen, or show or hide a side pane. Once you zoom or scroll the canvas yourself, resizing keeps
  your zoom and keeps the middle of the view in the middle. Fit to screen (⌘0) makes the canvas follow the window
  again.

### Changed — 2026-11-15 (a Flow's slug follows its name, D-128; copy buttons confirm in place, D-129)

- Renaming a Flow now renames its slug too, as long as the slug was the one its old name produced and no Send to Flow
  action points at it and it has no webhook secret named after it. A Flow created as "Untitled Flow" and renamed
  "ISP Power Cycle" is now `isp_power_cycle`. When the slug is kept, Flow settings says why under it ("Slug kept:
  referenced by <Flow>"). Runs and history are not affected. On the next launch, Flows still carrying
  `untitled_flow` under another name get their proper slug once.
- "Copy JSON", "Copy run JSON", "Copy accessory details" and the device ID copy button show a green check and
  "Copied" for two seconds instead of a toast. Menu items still toast.

### Added — 2026-11-15 (import and export dashboards, D-127)

- Dashboards move like Flows. With a dashboard open, File › Export… (⌘⇧E) saves it as a `.dashboard.json` file.
  File › Import… (⌘⇧I) opens either a Flow or a dashboard file, and on the Dashboards list page ⌘V imports a
  dashboard copied as JSON (for example one the Claude skill wrote).
- The import sheet shows the dashboard's name, how many panels it has and which tables they read. It warns about a
  table you do not have yet, and it will not import a dashboard whose SQL reads anything but your own tables and the
  built-in views. When a dashboard with the same slug exists, choose Replace or Import as copy. An imported
  dashboard keeps its time range and opens straight away.
- Settings › Advanced › Export everything… now includes every dashboard. Older backup files still open.
- The Claude skill can now write dashboards too, and `sereno-validate` checks the tables a panel reads.

### Changed — 2026-11-15 (menu titles)

- The File menu's "Import Flow…" and "Export Flow…" are now "Import…" and "Export…", since they also handle
  dashboards. The shortcuts are unchanged.

### Changed — 2026-11-15 (dashboards: move and resize panels at any time, D-125)

- There is no "Edit layout" mode any more. Point at a dashboard panel and its drag handle (top left) and resize
  corner (bottom right) appear; drag the handle to move the panel and the corner to resize it. The selected panel
  always shows both. A click anywhere else on a panel still just selects it, and a double click opens it.
- The arrow keys move the selected panel and Shift-arrows resize it whenever the dashboard has the keyboard.
- The dashboard toolbar is now Refresh, the time range and Add panel; the "Edit layout" button, the View menu's Edit
  Layout item and ⌘⌥E are gone. The three toolbar controls are now the same height.

### Added — 2026-11-15 (Flow runs and Flows as built-in tables; the Automation health dashboard)

- Data has two more read-only built-in tables beside Device events: "Flow runs", one row per run (which Flow, its
  trigger, status, start and finish, duration, steps, retries, the step that failed and the error), and "Flows", one
  row per Flow (enabled, trigger type, last run, runs and failures in the last 24 hours). They never show a step's
  input or output, an action's settings or a Flow's description. Dashboard SQL can read them as `builtin_flow_runs`
  and `builtin_flows`; the run tables behind them stay off limits. The Data overview lists both with the Built-in
  pill, each with its own row count and oldest and newest dates, and an empty one says "No Flow has run yet." or
  "No Flows yet.".
- Dashboard panels over these tables refresh when a run finishes, at most once every 10 seconds.
- An "Automation health" dashboard ships with the app (D-124), next to Home: failure rate, schedule Flows that have
  not run for a day, runs per day by Flow, run duration by Flow and the last 20 failures, over the last 7 days. It is
  added once; it is yours to edit, rename or delete, and a deleted one does not come back.

### Changed — 2026-11-14 (dashboards: panel menu keys, D-123)

- The "…" menu on a dashboard panel is now the app's own menu, drawn like the table column menus, and shows a key
  beside each item: with the menu open, press E to edit the panel, D to duplicate it or Delete to delete it (no ⌘
  needed); ↑ ↓ and Return pick an item and Escape closes the menu. The letters do nothing while the menu is closed.

### Changed — 2026-11-14 (dashboards: coarser buckets, calmer device-log refresh, D-119 notes)

- A line or bar chart grouped by time (`:bucket_seconds`) that would be cut at 1,000 rows, such as humidity by
  room over a week, now redraws with larger time buckets instead of dropping its newest points; the card's footer
  says which, for example "2-h buckets", and the panel editor's preview shows the same line. Only the first refresh
  pays for the extra queries, and everything stays inside the 2-second panel limit.
- Panels over the device log refresh at most once every 10 seconds while the Home is reporting, instead of about
  every second. Refresh, changing the time range, saving a panel and opening a dashboard still update at once.

### Added — 2026-11-14 (Flows written by Claude, ADR 0036; paste on the Flows list, D-122)

- A Claude skill, `.claude/skills/sereno-flows/`, teaches Claude to write a valid Flow document from a description.
  It references your devices by name (the import sheet maps them), never writes a secret, and will not write a Flow
  that unlocks, opens or disarms anything without your explicit confirmation. Copy the folder to
  `~/.claude/skills/` to use it with only the app installed; nothing in the app calls a model.
- `swift run --package-path Packages/FlowFormat sereno-validate <file | ->` checks a `sereno.flow` or
  `sereno.dashboard` document the way the import does: one `severity: path: message` line per finding, exit 0 when
  it will import, 1 when it will not, 2 when the input is not JSON.
- With Flows showing and no Flow open, ⌘V with a whole Flow document on the clipboard opens the import sheet over
  it; Import saves the Flow disabled, selects and opens it. A canvas fragment or plain text does nothing, as before.

### Changed — 2026-11-14 (custom time range picker, D-121; preset titles, D-119)

- Custom… in a dashboard's time range opens a sheet whose From and To fields are the app's own: type a date and time
  ("Nov 6, 2026, 11:27 PM", or just a date, which keeps the time), or click the calendar button for a month calendar
  in the app's colours with Today, the arrow keys to move by day, week or month, and hour and minute fields. Text
  that is not a date is put back with a short red border. The sheet says times are in the Mac's time zone and why
  Apply is off when From is not before To.
- The time range titles are shorter: Last 1h, 24h, 7d, 30d, 60d and 90d (minutes stay "Last 15 min", "Last 30 min"),
  in the toolbar button and the menu.

### Fixed — 2026-11-14 (dashboard responsiveness)

- A dashboard left open no longer redraws its charts every second or two while the Home reports device events: a
  refresh that brings back the same rows only updates "Updated … ago".
- Moving the pointer over a line chart moves the guide and callout without redrawing the lines.
- A panel's refresh redraws that panel only; results are prepared off the main thread; a sorted table panel no longer
  re-sorts while a column is resized; typing SQL in the panel editor no longer redraws the preview chart.

### Added — 2026-11-14 (chart hover, legend, series by column, D-120)

- Line and bar panels show the exact value under the pointer: a line gets a guide, a dot on each line and a small
  callout with the time and every series' value (highest first); a bar lights up its category with the same
  callout.
- Charts with several series have their own legend under the plot; click a name to hide or show that series.
- Line and bar panels have a "Series by" option (None or a text column): a line draws one line per value, a bar
  draws side-by-side bars per category. The humidity sample's "Humidity by room over time" uses it for rooms.
- ⌘D duplicates the selected dashboard panel.

### Changed — 2026-11-14 (table rows drawn, D-120)

- A table panel draws at most 200 rows ("first 200 of N rows" in its footer), and so does the panel editor's Rows
  grid ("Showing 200 of N rows"); the SQL help line suggests LIMIT for fewer.

### Fixed — 2026-11-14 (panel editor preview, D-66)

- The panel editor's Preview draws the chosen visualization (stat, table, bar or line) exactly as the card will, and
  redraws when you change the visualization or an option without running the query again; a Chart · Rows control
  next to the row count shows the raw result.

### Changed — 2026-11-13 (time range insert, D-119; dashboard toolbar, D-63)

- "Use dashboard time range" reads the query instead of typing at the cursor: `AND <column> BETWEEN :from AND :to`
  at the end of the WHERE (a top-level OR is put in parentheses), else a new `WHERE …` after the FROM, on its own line
  in a multi-line query, keeping a trailing `;` or newline; a query it cannot place (no FROM, WITH, UNION) still gets
  it at the cursor, a line under the row says where it went, and the cursor lands after it. The open dashboard's
  toolbar reads Refresh, Edit layout, time range, Add panel.

### Added — 2026-11-12 (dashboard time range, D-119)

- Each dashboard has a time range picker in its toolbar, next to "Add panel": Last 15 min, 30 min, 1 h, 24 h, 7 d,
  30 d, 60 d or 90 d, or Custom… with a start and end date and time. The choice is saved with the dashboard right
  away (it is not an undoable edit and Edit layout need not be on); a new dashboard starts on Last 24 h, and every
  panel re-runs when the range changes.
- A panel follows the range only when its SQL says so, with `:from` and `:to` (for example
  `observed_at BETWEEN :from AND :to`); `:bucket_seconds` gives a bucket size that suits the span for grouping line
  charts. Nothing is added to a query behind your back: a panel that does not use the range says "No time range" in
  its footer and in the editor preview. A panel query that uses any other `:name` or a `?` fails with a clear message.
- The panel editor has a Time range row under the SQL: pick or type the time column and "Use dashboard time range"
  inserts the `BETWEEN :from AND :to` clause where the cursor is.
- "Add humidity panels" now adds panels that follow the time range ("Average humidity", "Humidity by room",
  "Humidity by room over time") instead of a fixed last 7 days.
- `sereno.dashboard` files carry `time_range` as `{"preset": "24h"}` or `{"from": …, "to": …}`; the import check
  refuses any other shape.

### Changed — 2026-11-09 (Set to uses the device's range, D-115)

- In the Flow editor, a Device Action's "Set to" slider uses the device's own range and step, as the device page
  does: a fan that takes 25 % steps snaps to them with a tick at each, and a thermostat's set-point reads in °F to
  its step (69.5 °F) while the Flow still stores °C. With several devices it uses the range they all share; with
  "Any device" or a device that reports no range it keeps its usual bounds.
- "Set to" shows temperatures in the Mac's unit (°F where the locale uses it) for every thermostat, as the Devices
  view does; Flows still store, template and export °C.

### Note — 2026-11-09 (capability set v2, hardware status)

- Fan speed was confirmed on real hardware. Window-covering, door and garage-door position writes are covered by
  tests and the simulator only (the owner has none); see `docs/research/2026-11-07-capability-set-v2-hardware.md`.

### Fixed — 2026-11-07 (capability set v2 on real hardware, D-114, D-115)

- A write from the device page is checked against the value the device was actually sent (rounded to its step), so
  a fan set to 30 % that goes to 25 % reads "Verified · 25%", and the slider moves to 25 %. A device that rounds on
  its own now reads "Rounded to 25% by the device" in normal text instead of an orange "Not verified"; a device that
  ignores the write still reads "Not verified".
- Sliders on the device page use the device's own range and step: a fan that takes 25 / 50 / 75 / 100 % steps in
  25s with a tick at each, and a thermostat shows its set-point to its step (69.5 °F, not 69.4 °F).

### Added — 2026-11-06 (capability set v2, ADR 0034)

- 29 new capabilities, so Sereno names what Apple Home names: fans (fan speed, direction, oscillate, fan mode),
  climate (target temperature, thermostat mode and state, heating and cooling thresholds, target humidity,
  humidifier and dehumidifier thresholds, humidifier mode and state), coverings (position, percent open, position
  state, obstruction), the security system, carbon monoxide (alarm and level), CO2 detected, tampered, fault, low
  battery, in use (valves) and air quality (PM2.5, PM10, VOC).
- 14 of them can be set from a Flow, so 20 capabilities are settable now instead of 6. A fan's speed can be set (it
  could only be watched before), and so can a thermostat's target and mode, a blind's position and a security
  system's arming state. A speed is rounded to the step the device accepts (a 3-speed fan takes 33, 67, 100).
- A carbon monoxide alarm shows as "CO detected" / "Clear" with its own glyph instead of "Other characteristic".
- A characteristic HomeKit marks read-only on one device shows "Read only" on that device and a Device Action to it
  fails with "read only on this device" instead of a HomeKit error. A heater-cooler's mode offers Heat, Cool and
  Auto; turn it off with On / Off. The security system offers Home, Away, Night and Off; "Triggered" is report-only.
- Temperatures show in the Mac's unit (70.3 °F in the US) on the Devices page and in notification text, with the
  unit always printed. Flows still store, compare and write °C, and the Set to field shows °C.
- New device types: Air Purifier, Heater-Cooler, Valve (also irrigation and faucets) and Security System; Wi-Fi
  routers and satellites no longer show as unknown devices.
- One-time rewrite on first launch: stored "Other characteristic" references (Flows, saved versions, the device
  event history, the history exclusions) to a characteristic that now has its own name are renamed to it, for
  example a fan's `custom(…)` rotation speed becomes Fan speed. Devices that were unknown (heater-coolers, air
  purifiers, valves, security systems) are rewritten the first time they show up on this version. Dashboard panels
  and saved queries that filter on `custom(…)` for a moved characteristic are not rewritten: edit them to the new
  name. Going back to an older Sereno after this is not supported.
- Exporting a Flow that uses a new capability marks it as needing Sereno 0.2.0, and importing a Flow that needs a
  newer Sereno is refused with a clear message before the mapping sheet; older files import as before.
- A write the device snapped to its step (a fan speed of 50 on a 3-speed fan) now counts as verified.
- A Flow open in the editor adopts the one-time rename of its moved capabilities without an undo step.
- The sample Home gains a bedroom fan (direction read-only), a hallway thermostat, a study blind, a home security
  system and a kitchen CO sensor.

### Changed — 2026-11-06

- Header menu value lists (review F): every listed value selects exactly its rows when ticked (Device events JSON
  objects and arrays, text in a date column, integers past 2^53); the value search on numbers reads the label shown;
  "between" an instant and the day it falls on keeps that day whole on the day's side; the quick search folds Unicode
  case ("é" finds "École"). CI runs the date suites again under `TZ=America/Chicago` and `TZ=Pacific/Auckland`.
- Searching a header menu's value list is cheaper: the list groups first and searches the grouped values, so a day
  search ("nov") on 40,000 rows takes about 19 ms instead of 150, and number lists key each distinct value once.
- Date filters "before", "after" and "between" read a bare date as the user's local day ("before 6 Nov" is earlier
  than 6 Nov local, "between 1 Nov and 6 Nov" includes all of 6 Nov), accept the header menu's typed day forms in
  the Filter editor and read as days on their chips; a full timestamp is an instant, as before.
- A header menu opened with the pointer gives the keyboard back to its section table when it closes (↑ ↓ at once).
- Mockup 07 (Excel-style header menus) corrected and decision D-106 recorded: option B, the menu right-aligned to its
  header button, sort rows flush left.
- Credentials is drawn by `SectionGrid`, the app's own section table (D-106), in the same look and with the same
  sort, row menu, double-click / ↩ to edit, usage popover and empty states; columns resize from a header's edge
  (double-click resets). Devices, the Data overview and the Dashboards list followed the same day (next entries).
- The Data overview and the Dashboards list are drawn by `SectionGrid` (D-106) with the same columns, sort, row
  menus, filters and empty states; one click on a row opens it (↩ the selected one); dragged widths and the
  selection are kept for the window.
- Devices is drawn by `SectionGrid` (D-106) with every behaviour it had; one click on a row now opens its page (D-85;
  the system table opened on a double click on the Mac), and dragged column widths are kept for the window's life.
- An open Data table has Excel-style header menus (D-106): sort, a condition, and a checklist of the column's values
  with row counts under the other filters (200 shown, search for more); new conditions "is any of", "is none of",
  "today", "last 30 days"; chips reopen their column's menu. The Filter editor offers the checklist too.
- Devices, Credentials, the Data overview and the Dashboards list have the same header menus on every column (D-106);
  Devices' Controls and Readings tick by capability name, and ticking exactly one leads the cells as a Capability
  filter does (D-104). Their Filter editors offer the checklist; a chip reopens its column's menu.
- Header menus (D-106), second pass: days are the user's local days ("Today", the day checklist and its search by
  what is shown, From / To as a new "on" condition of whole days); From / To read `2026-11-6` and the locale's
  `11/6/2026` and say why a date is refused; other filters on the column are kept on Apply and named; ticks are
  exact for look-alike Unicode; a late value list never replaces a newer one; focus goes back on close.
- The confirming button of every delete confirmation is red (D-105): Data (table, rows) and Dashboards (dashboard)
  sheets join Credentials; `DangerButtonStyle` moves to `Controls/Buttons.swift`.
- Every section table filters like an open Data table (D-103): Devices, Credentials, the Data overview and the
  Dashboards list have a Filter button, conditions by column type and removable "Where" chips, ANDed with the search.
- The Devices bar drops its Room, Type and Capability menus; Filter covers them (D-104). A Capability filter naming
  one capability leads the Controls / Readings cells; a filter no longer changes the sort.

- The Data grid and the dashboard table panel look like the Devices table (D-102): accent header titles with a
  chevron on the sorted column, 28 pt rows of body text, light inset separators, no column lines; a header click now
  sorts query results and table panels too (in memory, NULL last).
- One table for every section (D-102): Credentials, the Data overview and the Dashboards list are now the same system
  table as Devices (header, sort chevron, rows, selection, a row opens the way a Devices row does), and every column
  sorts on a header click, ascending first, again to reverse; Credentials sort for the first time (Name by default).
  (Later the same day, D-106 replaced the system table with `SectionGrid` in the same look; entries above.)

### Fixed — 2026-11-06

- Header menus (D-106): "Search values" folds case in Unicode as the quick search does ("é" finds "É" and "École", in SQL
  and in memory); a value read cancelled by further typing no longer shows "Could not list this column’s values."; the
  bare "?" no longer opens the keyboard map while a section search, the Data table search or a header menu takes typing.
- Header menus (review of D-106): ⌫ and ↩ typed in a Data table's header menu can no longer delete or open rows; Apply
  during a value search waits for that search's answer; a capped search refuses Apply instead of dropping rows; a menu
  opened over another starts from its own column; the menu never covers its header (the list shrinks to the room left)
  and closes on a window resize, a sideways scroll or its column leaving.
- Smaller header-menu fixes: a capped list no longer shows ticked values past the cap as 0 rows, the Filter editor drops
  a list when its operator changes, and a failed value list says so in product words.
- A Data table showing 500 rows (Device events with new rows arriving) stays smooth: hovering, scrolling sideways,
  selecting and a live reload now redraw only the rows that changed, and a reload that found nothing new redraws nothing.
- Credentials sheets (Add, Edit, Replace secret, Delete), Test action, the shortcuts help and the first-launch HomeKit
  sheet fit their content instead of floating in a page-sized system sheet; the delete text matches the Data one.
- Device log runtime tests no longer flake under load: they wait for the post-connect device refresh (now counted
  in the recorder's stats as `devicesRefreshed`), whose flush could write rows a test meant to keep buffered.

### Added — slice 8 follow-ups (2026-11-04)

- Add table from a CSV file (D-74, 8.22): RFC 4180 decode, column types inferred (number, boolean, date, text;
  blanks as NULL), a 20-row preview and a bulk insert in one transaction.
- Larger panel editor sheet, 960 × 720, with a ten-row SQL editor and a taller preview (8.21, D-66 amended).
- Data overview is one flat list with a Built-in pill for built-in tables (D-75).
- UI pass consistency batch: Add device is the primary Add button, relative times in Settings › HomeKit, a
  one-line "Open HomeKit privacy settings…" button, exclusion picker sections disambiguated, a credentials count
  that reads "No credentials" / "1 credential" / "N credentials".

### Changed — 2026-11-05

- Device and capability pickers scroll without skipping: the pointer's highlight no longer scrolls the list or
  redraws it (two rows redraw), the list is computed once per search or Home change, a live reading redraws only its
  row, and a row's readings are measured once. Device picker keys (D-88): Space ticks while a search is typed once
  a row was reached with ↑ ↓ (else it types a space); → / ← open and close "Other accessories" from its header.
- Back and Forward across the window (D-101): arrows after the sidebar toggle in every section, ⌘[ / ⌘], View › Back /
  Forward and a mouse's side buttons; a device page's previous / next move to ⇧⌘[ / ⇧⌘]. Devices and Data keep their
  place while the window is open.
- An open device page updates "Changed … ago" when the device event log writes new rows (a change made while Sereno
  was not running shows without reopening the page); leaving Devices and returning no longer risks a second event feed.

- Device Action "Set to" (D-91, D-48): its own line; segments for on/off and two-way states, a slider with the
  device's value now marked, a hue strip for colour, and a `{{ }}` button that switches to a template and back,
  saying what it must produce and what it gives with the last event. "Fires when" is wired in (D-92): its own
  choices, two number fields for a range, and one sentence with the device's name and its value now.
- A Device Event's Threshold and Value get the `{{ }}` button of "Set to": the number field swaps for a template field
  and back, a stored template opens in it, and the sentence reads it as written; "is between" has none (owner, 2026-11-05).
- The Capability field opens a list instead of a menu (D-89): Controls, Readings, Other, each row glyph · name · live
  value; in a Device Action what cannot be set is listed dimmed with the reason; counts for several devices and "Any
  device"; a footer with the identifier. An unnamed characteristic reads "Characteristic 1B1515F2" everywhere.
- Under the Capability field, "Now *value* · changed *when*" follows the device live while the inspector is open (D-90);
  a trigger's condition resets to "It changes" when a new capability no longer fits it.
- One rule for a new capability, whether chosen in the list or picked because the device changed: a trigger's
  condition that no longer fits resets to "It changes", one that fits stays, a value that no longer suits is cleared,
  and one Undo restores it all. The "Set to" mark and the "Fires when" sentence follow the same live reading as "Now".
- Settings › Advanced uses the word "Other" for characteristics with no standard capability (D-83, D-89): an unnamed one
  reads "Characteristic 1B1515F2" (first 8 characters of its id), replacing "Vendor characteristic …" and "Apple
  characteristic …"; the hint under Excluded capabilities says "Other characteristics".
- A device opens as a full page in place of the Devices table (D-85): "Devices › name", "N of M" with previous and
  next (⌘[ ⌘]), Controls / Readings / Other characteristics rows with a menu each, Used in Flows and Details; Esc
  returns to the table as it was left. The sliding detail panel is gone; "Other accessories" remembers open/closed.
- The Device field reads glyph, name and room on one line (the type added when two devices in one room share a
  name), with a line under it only for unreachable, no longer in this Home, an import's open device ("Choose a
  device", never "Unmapped") or loading; its picker is a 360 pt list of rooms with each device's readings, live,
  dimming in a Device Action what has nothing to set, with Suggested and "Other accessories" groups (D-87, D-88, D-94).
- Device nodes on the canvas read as a sentence with the device's name, the capability's name and the formatted
  value ("Dining Lights · Brightness → 40%"); they follow renames and never show a device identifier (D-93).
- The device page reads the device event log (D-85): "Changed 2 min ago" / "No change recorded" per capability;
  "Leave out of the device event log…" (asks first: it applies on every device) and "View history in Data", which opens
  Device events filtered to that device (by id, chips by name) and capability, newest first.
- The Runs & events drawer shows only in Flows; the sidebar "Runs" row switches to Flows first, and the selected run
  is not kept across a section switch (D-76).
- The toolbar's Flow chooser shows only while the sidebar is collapsed (D-77).
- Every section list page has one header row, `SectionListHeader`: title, search, filters, count, actions, Add
  button; Dashboards gains a search (D-78).
- The Device Event trigger's "Fires when" offers only the conditions that fit the capability, in its words (Motion
  / Clear, It becomes Secured, rises above, Single press …), with Threshold or Range in the unit and one sentence
  saying when the Flow starts; a saved condition that does not fit stays as saved and is marked (D-92).
- Device node text fits the node by measured width: the device name shortens in the middle so the capability and
  value stay whole, hovering a shortened node shows the full line, "Choose a device" / "Missing device" are drawn in
  the warning colour, and VoiceOver reads the full line with the warning in words (D-93).
- Docs: D-85, D-88, D-92, D-95 and D-101 brought in line with what was built, DESIGN §7, §8 and §10, TEMPLATE (`item`
  in a Store row, trigger thresholds), ADR 0030 note, PLAN slice 8b and follow-ups, and the package guides.

### Added — 2026-11-05

- Device Action form: a Mode row, Set state · Get state (ADR 0033 §5). Get state hides Set to, Transition and Verify,
  offers "Any device" and every capability, says what a device that does not answer does, and reads
  "Get · Humidity · Any device" on the canvas; Store gains an optional "For each" row whose Row offers `item`.
- Store `each` (ADR 0033 §4): one row per element of an array, with `item` bound to the element, all rows in one
  transaction (up to 1 000, else `each_too_long`); the output adds `row_ids` and `count`. Without `each`, nothing changes.
- Docs: decisions D-80 to D-86 recorded for the Devices readings table (columns, readings, unreachable chip, "Other"
  wording, Other accessories group, drill-down detail, Capability filter); D-79 is superseded by D-80.
- Docs: D-85 accepted (the device detail is a full page); decisions D-87 to D-96 recorded for device configuration
  inside a Flow (Device field and pickers, "Set to", "Fires when", canvas text, "Choose a device") and for live
  sliders; D-95 stays Proposed until ADR 0033.
- Data layer for "Changed … ago" (D-85, D-90): the newest logged change per capability, per device or for several
  devices in one indexed read (migration v008), and "Leave out of the device event log" through the runtime.
- Docs: DESIGN §2, §3, §7, §8, §10 and §13 describe what was built (readings table, device page, device configuration in
  a Flow, canvas node text, new tokens); DECISIONS amends D-81, D-85, D-88, D-89, D-93, D-96 and adds D-97 to D-100;
  PLAN ticks the merged work and lists the follow-ups; the package guides are brought up to date.
- Docs: DESIGN §3, §8 and §10, DECISIONS (D-88, D-91, D-93, D-94, D-96 to D-98 status notes), PLAN follow-ups and the
  FlowUI, Canvas, FlowStore and FlowServices guides describe the review fixes (writes after leaving Devices, one
  capability rule, empty Home, canvas text beside a run's duration, `queryPlan` as test-only SPI).
- Device page Details shows Manufacturer, Model and Firmware when HomeKit reports them (no row when it does not); a
  firmware update refreshes them. They stay on the page: never logged, stored, exported or put in a Flow event.
- Docs: ADR 0033 accepted (Device Action `get`, Store `each`) with its failure policy changed: one device asked for
  and not answering fails the action, a list gives that reading a null value and an error, never the last known value;
  PRD §7.1 T1, §7.2 A2 and A6 edited to match; PLAN slice 8b started.
- Device Action "Get state", engine side (ADR 0033 §1–§3, 8b.1): `mode: "get"` reads a capability live from one
  device (fails the step like a failed write) or from several or `"any"` (one `readings[]` event; a device that does
  not answer within 5 s gives a `null` value with its `error`, never the last value); a get never writes.
- "Humidity sampler" sample Flow (ADR 0033 §7): every 30 minutes reads every humidity sensor and stores one row per
  sensor in `humidity` (NULL for one that does not answer). `item` validates in a Store row with `each`; Test uses a
  live sample after a get, from the values the hub holds (no read); a Device Event threshold that refers to other
  values (`{{ env.limit }}`) now warns `trigger_value_reference`, since it is worked out before any event exists.

### Fixed — 2026-11-05

- A Store (or Add table from CSV) that failed after creating a table, a column or the upsert index no longer breaks
  every later write to that table until a relaunch: a failed user-table write now clears GRDB's schema cache.
- Device picker: a search that matches only "Other accessories" then ↩ chooses the first match (the header is no
  stop while a search holds it open); ← stays with the search caret unless the arrow keys reached the row; rows
  sliding under a resting pointer after typing no longer take the highlight.
- A trigger's Threshold or Value no longer keeps its `{{ }}` state, or brings back a number remembered under another
  capability (60 % as 60 °C), after the capability changes.
- Back and Forward stand down while a Credentials sheet (add, edit, replace secret, delete) is open (D-101).
- Back and Forward (D-101): returning to Data shows rows written while it was hidden, and a table deleted meanwhile
  returns to the overview; a slow page never lands under another table; a table left in query mode comes back with
  its SQL text and no stale result, and leaving query mode shows its rows; the Test action sheet, Delete Flow and
  Delete panel confirmations turn the arrows off; reopening Flows no longer clears Forward; a device that left the
  Home while Devices was hidden falls back to the table with Forward kept; leaving Devices or Data closes their
  sheets; a Data field focused when ⌘[ left no longer turns off the grid's ⌘C, ↩ and ⌫.
- A mouse's side buttons drive the newest window's Back / Forward, not the key window's (D-101).
- With HomeKit access refused, the first-launch permission sheet now shows and stays: the hub no longer replaces the
  backend's "not authorized" with "disconnected" when the refused connect throws, so the pill reads "Not authorized"
  and Devices says Sereno has no access, instead of "Reconnecting…" / "not connected".
- "Changed … ago" is right after Sereno was not running: the first reading of each device after launch (or once it
  is reachable) is compared with the last logged value, and a difference is logged as a change observed then. Log only:
  it never fires a trigger or starts a Flow; buttons, excluded capabilities and a switched-off log are left alone.
- "Changed … ago", after review: only values read in this run are compared, so a device unreachable at launch is
  not caught up from HomeKit's cached value when it comes back (its time moves with its first live change); a change
  seen while the log was off or the capability excluded is caught up when the log or the capability is turned back
  on; a change arriving just after the connect is logged once, not twice; its log lines carry no stored value.
- Device Action "Get state": a device with no value for the capability is a failed reading (`no_value`), never a
  success with an empty value; a Test run on the declared shape no longer sees every reading as failed.
- The canvas knows when the Home has answered, not just when it has devices: with an empty Home or HomeKit access
  refused, a node whose device is gone now reads "Missing device" (same rule as the inspector, `HomeAnswer`).
- "View history in Data" uses the device-log index for the capability too (the page and count queries seek device, kind
  and capability), and overlapping device-log settings reloads leave the newest exclusions in force.
- A switch or choice on the device page that is waiting behind another write is no longer dropped when you leave
  Devices: the final value you chose is always sent (D-96).
- Flow inspector: a Device Action's "Set to" is cleared when a new capability cannot take it (On to Brightness), a
  device pick keeps the capability when the devices share none and picks Controls first, colour temperature leaves a
  template at 2000 K, "changed … ago" survives a reload, an empty Home or denied HomeKit ends "Loading devices…",
  the trigger's value row no longer swaps its field while typed over, and picker rows are buttons to VoiceOver.
- Device sliders (brightness, colour temperature, position, hue/saturation) follow the drag: the value shows at
  once, writes go latest-wins with one in flight, release sends the final value, and no control is locked while a
  write is verified (D-96).
- Device sliders, after review: writes keep the 100 ms spacing across drags; a released value is still sent when
  you leave Devices right after; a value set after coming back to a device whose earlier write failed is still
  sent; the shown value no longer sticks when the device confirms during the read-back; "Record again" in the
  device event log is no longer undone by a refresh; write failures log no accessory ids.
- A Device Event trigger on a button fires on every press, including a repeat of the same press; "Only if changed"
  and the `changed` condition no longer drop it (ADR 0025 §3).
- Settings › Advanced saves only the exclusions you changed in that pane, applied to the current list, so a capability
  left out from the device page in another window is no longer undone.
- A button press missed while the app slept or a trigger was stopped no longer fires late when Sereno catches up after
  a wake or reconnect (ADR 0025 §3).
- Test waits on the manual clock fail instead of hanging: `ManualClock.waitForSleeper` returns `false` when its task
  is cancelled, and FlowEngine and FlowServices tests bound every clock, recorder and task wait to 5 s.
- Devices capability chips never truncate: as many full chips as fit, then "+N"; hover shows all (D-79). The column
  widths are `DesignTokens.Metrics` tokens.
- One Esc cancels the Add table, Rename table, Add dashboard and credential sheets from any field, including the
  secret field; Return confirms through `\.submitAction`.
- SQL suggestions open below the caret line instead of covering it.
- The Data table view grid is pinned top-leading with the second column in full, and the "Table" segment in the
  Visualization control is no longer truncated.
- While a run is shown on the canvas, a device node's line is fitted beside the duration label: the device name
  shortens, the capability and value stay whole, and hover shows the full line (D-93). The canvas's subtitle width
  cache is main-actor state with no lock.

### Changed — 2026-11-04

- User tables grow: a generated column and index are added the first time a top-level scalar key arrives in a
  later row, not only from the first row (PRD §9.3 updated).
- Table panel content is pinned top-leading instead of centred in the card body.

### Fixed — 2026-11-04

- One Esc closes the command palette (`EscapeAwareTextField`); the focused field swallowed the first press.
- The SQL autocomplete popover no longer collapses to a strip in the panel editor sheet.
- CSV columns and preview rendered empty in the Add table sheet; sheet lists now have explicit heights and share
  `WindowMetrics`.

### Added — slice 8 wave 1 (2026-10-31)

- Dashboards section ([ADR 0031](docs/adr/0031-dashboards.md), D-63 to D-67, D-72, D-73): a list page above Flows
  (add, rename, duplicate, delete), and a dashboard grid of panels, each a read-only SQL query drawn as a stat,
  table, bar or line chart (Swift Charts). Edit layout (⌘⌥E) drags and resizes on a 12-column grid with keyboard
  moves and undo (D-64); the panel editor sheet has a preview (⌘↩) and SQL autocomplete (D-66); panels refresh
  per panel on a timer, on Refresh (⌘⌥R) and live when the device event log flushes; queries stop after 2 s and
  are limited to an allowlist of read-only SQL. Dashboards reopens the last open dashboard (D-72).
- Per-table retention for user tables: "Retention…" in the Data tab, a Retention column, applied at launch and by
  Prune now, which now covers user tables ([ADR 0032](docs/adr/0032-sensor-history-rollups.md), D-68). Migration
  `v006_dashboards`.
- Device Event trigger accepts "Any device" (ADR 0032 §2); bundled `Fixtures/samples/humidity-history.flow.json`
  (D-69).
- Settings › Advanced: an exclusions row and picker with HomeKit characteristic names (D-62, D-71).
- Every section's primary action is one "Add <noun>" button: Add dashboard, Add panel, Add Flow, Add table,
  Add credential (D-73).
- `sereno.dashboard` document (`DashboardDocument`, `DashboardValidator`); not yet in the menu or the backup.
- `scripts/check-imports.sh` allows `import Charts` only in `FlowUI`.
- D-62 to D-73 are Proposed; ADRs 0031 and 0032 are Accepted.

### Added — slices 7d/8a close (2026-10-31)

- Settings › Advanced: device event log exclusions are picked from capability chips with display names (D-62).
- Esc closes the ⌘K palette on Catalyst.
- D-57 to D-61 accepted after the owner's hands-on pass.

### Added — Phase 1 slice 8a, device event log and slice 7d (2026-10-30)

- Device event log (ADR 0030): migration `v005_device_log`, `DeviceLogRepository`, and `DeviceEventRecorder`, which
  writes every device event to `device_state_log` (flush every 1 s or 200 rows) and keeps `devices_cache` current.
  Defaults: on, 30 days, 512 MiB, no excluded capabilities (`device_log.*` settings).
- Data tab: a read-only "Built-in" group with "Device events" (observed at, device, room, capability, value,
  previous, kind), with filters, export and query mode (D-57).
- Settings › Advanced: "Device event log" group (switch, days, MB, excluded capabilities).
- Diagnostics carry a `device_log` block (rows, bytes, dropped, oldest, newest, enabled); never row contents.
- A toolbar toggle for the runs & events drawer, next to the sidebar and inspector ones (⌘3; D-58).
- ⌘K palette rows for actions lead with the action's icon tile (D-59).

- Sleep banner reads the active power source's sleep timer through the bridge and hides when idle sleep is prevented
  or Keep awake is on (D-61, ADR 0028 §5 note; SPI, see PLAN).

### Changed — Phase 1 slice 8a and 7d

- Inline labels are leading-aligned in the shared 96 pt column app-wide: inspector forms, footer, Settings, Credentials, Import (D-60).
- Query mode binds arguments (`UserTables.query(sql:arguments:)`) and admits `builtin_device_events`.
- "Prune now" also prunes the device log (`AppRuntime.pruneAll()`).

### Added — Phase 1 slice 7c, hands-on fixes (2026-10-29)

- Toolbar toggles for the sidebar and the inspector (`sidebar.leading` / `sidebar.trailing`) with "Hide/Show …
  (⌘1/⌘2)" tooltips (D-49).
- Column and row resize cursors on the pane handles: the macOSBridge gains `setCursor` (MacBridgeProtocol v3) and
  `ResizeHandle` asks for the cursor while hovering or dragging (D-28, ADR 0028 §3).
- Tooltips on every action in the tray and the Add Action palette: "Notify — Sends a local macOS notification."
  (D-51).

### Changed — Phase 1 slice 7c

- D-43 to D-56 are Accepted after Jorge's 7c retest (2026-10-30).
- `scripts/build-app.sh` unregisters a build made inside `.claude/worktrees/` from LaunchServices, so duplicate
  registrations of `com.jorgecastro.sereno` stop breaking the notification icon; `--register` skips it.
- ADR 0030 (device event log) is Accepted with defaults on / 30 days / 512 MB.
- The runs drawer toggles on ⌘3, next to ⌘1 (sidebar) and ⌘2 (inspector); ⌘J is gone (D-55).
- The tray hover card appears the moment the pointer enters a tile (D-53); system tooltips use a 250 ms delay.
- Every template field uses the stacked label, so Notify's Title and Body share one left edge (D-48).
- The inspector footer resizes as one block from above "Test this action" while a result shows; the height is
  remembered as `ui.inspector.footerHeight` (D-50).
- The inspector reloads its device list when HomeKit connects, so a Flow opened in the first seconds after launch no
  longer shows raw device ids with "not in this Home" (7c.7).
- The inspector never grows past its pane: long ids elide in the middle, the form is clamped to the pane width and the
  footer is leading-aligned in every action type (D-54).
- ⌘K palette rows highlight under the pointer, sharing the ↑↓ highlight (D-56); "Open Energy settings" opens the
  Battery pane on macOS 26.

### Added — Phase 1 slice 7b, polish (2026-10-02)

- Configuration forms audited for all 11 action types against one checklist (D-47): sentence-case labels, help
  lines, example placeholders, units and ranges, option names with the raw value as secondary text, field order,
  sentence error messages in the row and the banner. Device Action gets a value control chosen by the capability
  (switch, number with unit and range, popup, H/S/B, or a template); Condition operators read as names; Schedule
  shows a readable summary ("Weekdays at 07:00", "At sunset, 15 min after").
- Capabilities read as names everywhere (`On / off`, `Color temperature`, `CO₂`); vendor characteristics read
  "Vendor characteristic · XXXXXXXX" and sit last (D-43). `Capability.displayName` and `CapabilityValueFormatter`
  live in DeviceKit.
- Device Event payload carries `capability_name`, `value_text` and `previous_value_text` ("On", "72%", "21.3 °C");
  `format_date` without a pattern gives the local month, day and time ("Oct 2 at 11:31 PM"); "Create Flow from
  this device" now adds a Notify whose text reads "Lamp is now on" (D-44).
- "Test this action" on a trigger with no recorded run uses a live sample: the device's current value, the next
  schedule fire, or an example webhook request (D-45).
- An imported Flow's unmapped device shows as "Unmapped: <ref>" with a one-click path to choose a device (D-46).
- App icon: the "Flow" mark (three nodes on one edge, the last one lit) for Mac and iOS sizes; the menu-bar status
  item uses the same mark as a template and follows the system appearance. Candidates and masters in `docs/brand/`.

### Added — Phase 1 slice 7 (2026-10-01)

- Import (ADR 0029 §1, D-39): File › Import Flow… (⌘⇧I), dropping a `.flow.json` on the Flows list or the
  canvas, and "Import…" on the empty state open the mapping sheet: devices ranked by type and capabilities,
  credentials present or missing, a diff and a Replace / Import as copy choice when the slug already exists, and
  the validation issues (errors block the import). Imported Flows are saved disabled. Files over 10 MB are
  refused. A `sereno.backup` file is recognised and reported with its Flow count; restoring it is not built yet.
  Underneath: `FlowDiff` in FlowFormat and `AppRuntime.importFlow(_:replacing:)` (replace keeps the Flow id and
  bumps the version; a copy gets a unique slug).
- Export everything (ADR 0029 §2): Settings › Advanced › "Export everything…" writes a `sereno.backup` v1 file
  with every Flow, the non-secret settings, credential names and kinds, and the rows of your tables. Credential
  values are never read into it.
- Export diagnostics (ADR 0029 §3–4): Settings › Advanced › "Export diagnostics…" writes a `sereno.diagnostics`
  v1 file with app and system info, runtime status, settings (location reduced to set or unset), every Flow, the
  device list, the last 50 run summaries without payloads, and this launch's `sereno.*` log (at most 10 000
  entries or 5 MB; earlier launches are not included). Both files pass through `SecretRedactor`; tests assert no
  credential value survives.
- Always-on (ADR 0028, D-40–D-42): Settings › General › Startup has "Launch at login" (`SMAppService`, with an
  approval note and an "Open Login Items…" button), "Menu-bar mode" and "Show in Dock" (needs menu-bar mode on).
  Menu-bar mode adds a status item whose menu shows a summary line, Open Sereno, Run Flow ▸ (enabled Flows),
  Settings… and Quit Sereno; the process keeps running with no windows. Settings › General › Power has "Keep
  awake" (an idle-sleep assertion, off by default). Real sleep and wake notifications now drive the runtime's
  wake, and the sleep banner shows the last "Your Mac slept 02:14 → 07:03" pair and hides while keep awake is
  on. The App reaches the bridge through a `HostServices` seam; the bridge protocol grew optional members and a
  delegate.
- ⌘K and ⌘⇧F work with no Flow open (Flows, Devices and Commands groups; Actions and find-in-Flow need a Flow).
- FlowStore: migration v004 adds `meta_user_tables` and `meta_user_table_columns` (declared column types such
  as `datetime` survive; `UserTableInfo.createdAt`), `RunRepository` pages with a `RunCursor` and filters by
  several statuses, and `RuntimeEvent.executionStarted` fires when an action starts.
- Docs: ADR 0028, ADR 0029, D-39 to D-42 (proposed).
- Runs drawer pages with the `(started_at, id)` cursor and folds `executionStarted` / `executionFinished` /
  `runFinished` events into the loaded rows (no per-second store re-read); the Data overview's "Created" column
  reads `meta_user_tables`.

### Changed

- `PaletteLauncher.shared` is gone; the palette hangs off `AppModel.palette`. Canvas options and centre requests
  are `EditorDocument` properties instead of notifications.

### Added — Phase 1 slice 6 (2026-09-30 → 2026-10-01)

- The UI (ADR 0027), in `FlowUI`: `AppShellView(runtime:)` with toolbar, sidebar (Flows list with search, sort,
  tags and status dots; Devices; Data; Credentials; Settings), inspector and runs drawer, resizable panes with
  persisted sizes, and `EditorDocument` as the single writer of a `Flow` (snapshot undo with coalescing,
  autosave after 1 s through `FlowRepository.save` and `AppRuntime.apply`). First-launch permission sheet and
  sleep banner.
- Canvas: one `CALayer` per node (ADR 0015) with scene diffing, pan, zoom, fit and 100%, select, marquee,
  drag with snap and alignment guides, connect drag, splice, inline rename, context menus, minimap, action tray,
  run overlay (live dashed edges, node badges and durations), VoiceOver elements, and level-of-detail below 35%
  zoom (no text, port labels or shadows; text layers attached lazily). Click an edge to select it, ⌫ deletes it
  (D-38). Auto-layout (⇧⌥L), layered top-down, undoable.
- Inspector: a CONFIGURATION form generated from one `ActionSchemas` entry per action type, `TemplateEditor`
  with atomic `{{ }}` pills (resolved, off-path and unknown styles) and `ReferenceAutocomplete` (roots, tree
  drill-in, filters after `|`, "declared shape" fallback), JSON editor, rules editor with live verdicts against
  the sample event, slug rename with reference updates, validation banner, sample event tree, "Test this
  action" with a resizable result section, bulk actions on multi-select, and Flow settings when nothing is
  selected.
- Runs drawer: Runs, Steps and Event panes, filters (status, date, action type), scope (open Flow or all
  Flows), paging, live updates, "Re-run with this event", "Run from <action>" labels, "Copy run JSON" and a
  per-step Copy JSON. `RunPathHighlighter` turns the selected run into a canvas overlay.
- Devices: table with search, Room and Type filters and live updates; detail panel with per-capability
  controls and verified writes ("Verifying…" until a notification or a 1 s read-back confirms) for the
  writable capabilities; "Create Flow from this device"; an Add device sheet that opens Home.app.
- Settings: General (theme, location by time-zone prefill, manual coordinates or "Use my location" with a 20 s
  timeout, sunrise and sunset preview), HomeKit, Notifications (authorization, test notification), Webhook
  server (bind, port, base URL, "Applying…" state) and Advanced (retention, size cap, "Prune now", maximum
  concurrent runs).
- Data tab: tables overview, grid with filters, multi-sort, resizable and reorderable columns, row detail,
  CSV/JSON import and export, and a read-only Query mode with schema-aware SQL autocomplete.
- Credentials: table with the Flows that reference each credential, new, edit, replace and delete sheets. The
  secret is write-only and never rendered.
- Command palette (⌘K; ⌘F finds in this Flow, ⌘⇧F across Flows), a menu bar built with `UIMenuBuilder`, and a
  keyboard help overlay (`?`).
- Engine and runtime: `FlowValidationContext` and `Flow.validate(context:)` with three new warnings
  (`location_required`, `unknown_credential`, `unknown_flow`); `AppRuntime.runFlow`, `rerun` and `testAction`
  (single executor, not recorded as a run, per D-20); `runFlow(flowID:from:)` runs a re-rooted copy and stamps
  the synthetic event with `run_from`; `reconfigureWebhook`, `pruneNow` and `payloadBytes`; Flow create,
  delete and duplicate; `AppRuntime.events()` over `RuntimeEventBus`; notification authorization requested at
  `start()` and one `threadIdentifier` per Notify action so parallel notifications do not stack as one.
- FlowStore read-only query and transfer API: `UserTables.query(sql:limit:)` on a read-only connection with a
  `SELECT`-only guard limited to `user_*` tables, schema, filtered, sorted and paged rows, row deletion, table
  rename, `promoteColumn`, and CSV/JSON import and export with type inference.
- `scripts/perf-canvas.sh --interactive` opens the 500-node fixture for trying the canvas by hand.
- Docs: ADR 0027 (shell state, runtime seam and canvas contract), the ADR 0015 follow-up outcome (level-of-detail
  landed; nine re-measure runs in `docs/research/2026-09-30-canvas-lod-remeasure.md`; "120 Hz-smooth" is
  measured as frames over 16.67 ms at 1% or less, option (a)), and D-38.
- Tests at the close of slice 6: FlowEngine 309, FlowFormat 30, FlowStore 118, DeviceKit 119, FlowServices 122,
  FlowUI 653.

### Fixed — Phase 1 slice 6

- Hands-on round 1 and following: wheel zoom was far too fast (wheel sensitivity retuned to 0.0011 with a
  ±10% per-event clamp, pinch damped), a port drag turned into a marquee three times out of four (the intent is
  now decided from the exact press point and the port target is at least 24 view points), space and
  middle-button pan did not work (the canvas takes focus on hover and draws its own hand cursor, since Catalyst
  has no hand pointer style), the autocomplete popover was too small and its rows froze after a `→` drill-in,
  "Use my location" stayed disabled after a request that never completed, Webhook Apply looked hung, and
  trigger tests used the synthetic "Run now" event instead of the newest real run.
- Selecting an edge no longer opens an empty inspector panel (D-38).

### Added — Phase 1 slice 5 (2026-09-30)

- `FlowServices`, a sixth package (ADR 0026) for the executors that need system frameworks, behind
  testable seams: `HTTPRequestExecutor` over `URLSessionTransport` (credentials resolved only at send time
  in header values, query values and string bodies; separate strict and insecure-TLS sessions; header
  injection guard; 10 MB response cap), `WebhookServer` over `NWListener` (loopback `127.0.0.1:8642` by
  default, hand-parsed HTTP/1.1 with body and header caps, constant-time secret check, `202`/`wait` modes,
  32-connection cap), `NotifyExecutor` with `MacNotificationChannel`, `KeychainSecretStore` per ADR 0019,
  and `AppRuntime`, the composition of engine, stores, device hub, scheduler, listener and executors that
  the app starts at launch.
- FlowStore migration v003: credential metadata (`kind`, `created_at`, `last_used_at`, `note`) and a
  `CredentialRepository` with the delete guard's reference scan.
- Device Action verify tuning: an early read-back at 1 s while still listening for the notification, and
  `confirmed_by` in the emitted event.

### Added — Phase 1 slice 4 (2026-09-30)

- `HomeKitAdapter` (ADR 0025): a `@MainActor` bridge owns `HMHomeManager` and every HomeKit delegate; the
  actor drives a pure `HomeKitSession` state machine and `HomeKitStateTracker`, enumerates every home,
  subscribes to characteristic notifications, tracks reachability, re-subscribes on reload and wake,
  reconciles missed transitions by diff, and maps HomeKit errors to `DeviceError`. Verified read-only on a
  real Home (2 homes, 63 accessories → 90 devices, 214 subscriptions).
- `HomeKitMapping`: complete HAP service and characteristic tables, value normalisation both ways
  (mireds/kelvin, HAP enums, `{h, s, b}` colour), `custom(UUID)` for every unmapped readable characteristic,
  informational services hidden. `HomeKitHealth` snapshot for the health pill and Settings › HomeKit.
- Device Event trigger (`DeviceEventSource`: seven conditions, debounce, `only_if_changed`, reconcile) and
  Device Action executor (write, verify by notification or read-back within 5 s, `verified` flag,
  `latency_ms`), both tested on the simulated backend with a manual clock.
- `--homekit-probe` diagnostics mode (read-only by default; a confirmed write path behind
  `--homekit-probe-allow-write` for checkpoint (d)), `scripts/homekit-probe.sh`, and the PRD §3 C3
  `HMAccessorySetupManager` spike button.

### Fixed

- A Catalyst app exec'd directly from a shell is attributed by TCC to the terminal and aborts on its first
  HomeKit access; every script now launches the app through LaunchServices.

### Added — Phase 1 slice 3 (2026-09-30)

- Runner (ADR 0023): `RunCoordinator`, one `FlowRunner` actor per Flow, a global limiter of 8 concurrent
  runs, event-tree execution (an action with two incoming edges runs once per event; no joins), PRD §6.1
  context assembly with opaque `$credential:` placeholders, `on_error` stop/continue/retry with bounded
  backoff, per-action timeouts (Delay exempt), cancellation, and run records through the `RunStore`
  protocol. Pure executors for Condition (13 operators, D-17 semantics), Transform (build/extract/pick),
  Delay and Send to Flow (wait/fire-and-forget, depth 8, cycle detection).
- Scheduler (ADR 0024): `Scheduler` actor with a hand-written five-field cron parser (100% line coverage,
  gated in CI), interval, daily_at, NOAA sunrise/sunset from the location in settings, time zone and DST
  rules, `days_of_week`, catch-up of at most one missed occurrence, and an injectable clock (`ManualClock`
  for tests).
- Typed configs for all 11 action types under `FlowEngine/Config` with `invalid_config` findings in
  `Flow.validate()`, declared output shapes for the autocomplete, and a shared duration grammar
  (`30s`, `5m`, `2h`, `1h30m`, seconds).
- FlowStore: migration v002 (run tree columns and runs-drawer indexes), `FlowRepository` (save/load,
  `flow_versions` kept to 50), `RunRepository` (records, queries, launch recovery to `aborted`/`app_restart`,
  retention by age and size, 256 KB payload truncation), the Store action executor (insert/upsert with
  `key_fields`), and typed settings keys (concurrency, retention, location).
- `JSONValue` decoding is capped at 64 nested levels (security follow-up from slice 2). Ten runner fixtures
  under `Fixtures/runner/`.

### Added — Phase 1 slice 2 (2026-09-30; checkpoint (c) passed the same day)

- `FlowEngine/Template`: the PRD §8 template language as a hand-written lexer, parser and
  evaluator (ADR 0022) — `{{ }}` delimiters, paths with bracket keys, literals, the operator set
  with D-17 comparison semantics, all 22 filters, typed whole-field values, `null` for unknown
  paths, `TemplateError` with UTF-16 positions, a 32-deep nesting cap and a 128-deep AST cap.
  Edit-time API: `Template.references`, `Template.validate` with `TemplateScope`
  (unresolved / off-path / unknown-path issues), `Template.renaming`. Every file under
  `Template/` is at 100% line coverage, enforced by `scripts/coverage-gate.sh` in CI.
- `Flow.validate()` now reports template issues (`template_syntax`, `unresolved_reference`,
  `off_path_reference`) with the config field path and source range, and `reserved_slug` for
  actions slugged `true`, `false`, `null` or `item`; `Slug.derive` never produces those.
  `Flow.renamingAction` rewrites references through the parser. `FlowImporter` rejects a
  document on errors only; warnings import with the Flow disabled.
- `docs/TEMPLATE.md`: the user-facing language reference (every example run through the engine).
- Canvas rendering decided (ADR 0015, PRD §11.11): both candidates were built behind one
  `CanvasScene`/`CanvasViewport`/`CanvasRenderer` contract and measured by a scripted harness
  (`--perf-canvas <renderer>` launch path, `scripts/perf-canvas.sh`, `CanvasPerfReport` JSON,
  reports under `docs/research/canvas-perf/`). The `CALayer`-per-node `LayerTreeRenderer` stays as
  the seed of the canvas components; the single custom-drawn-layer prototype was deleted after
  measurement (`docs/research/2026-09-30-canvas-rendering-prototype.md`). The placeholder root
  view has an interactive "Canvas prototype" section.

### Changed

- The app is named **Sereno** (2026-09-30); the `APP_NAME` placeholder is gone from
  code, docs, fixtures, mockups and the export format (`sereno.flow`).

### Added — Phase 1 slice 1 (2026-09-28)

- Five local Swift packages under `Packages/` (Swift 6 language mode, strict
  concurrency, Swift Testing): `FlowEngine` (`JSONValue`, `Slug`, the 11
  `ActionType`s, `Action`/`Edge`/`Flow`, graph queries, delete-with-reconnect,
  slug rename, `Flow.validate()`), `FlowStore` (GRDB 7.11.1, `AppDatabase` in
  WAL mode, migration v001 with the PRD §9.1 tables, Store-action user tables
  with generated, indexed columns and "Promote to column", schema-dump
  regression fixture), `DeviceKit` (`DeviceBackend` DAL per PRD §12,
  `Capability` with value kinds, `DeviceHub` actor with multi-subscriber
  events, HAP service table, guarded `HomeKitAdapter` stub, fixture-driven
  `SimulatedBackend`), `FlowUI` (`DesignTokens` mirroring DESIGN.md §2, a
  33-colorset light/dark Asset Catalog, placeholder `RootView` token gallery).
- `App/`: XcodeGen-generated Mac Catalyst app with the `.mac` idiom
  (`TARGETED_DEVICE_FAMILY` 6), the HomeKit entitlement, a runtime-loaded
  `macOSBridge` AppKit bundle, an xcconfig chain with a gitignored
  `Local.xcconfig` for the Team ID, `scripts/bootstrap.sh` and
  `scripts/build-app.sh`.
- `.github/`: CI on `macos-26` (`swift test` per package, unsigned `xcodebuild`,
  SwiftLint/SwiftFormat, mockup lint, `scripts/check-imports.sh` enforcing the
  PRD §5.1 import rules), issue and PR templates, `labels.yml` with a sync
  workflow, `scripts/seed-component-issues.sh` for the DESIGN.md §12 components.
- `Fixtures/`: `sample-flow.flow.json` (the 10-step sample Flow with symbolic
  device and credential references), `devices.json` (14 simulated devices),
  `perf-500x800.flow.json` generated by `scripts/flow-fixtures.py`; JSON Schema
  `flow.v1.schema.json` for the `.flow.json` format.
- ADRs 0016–0021 (package layering and the HomeKit-import rule, actor
  concurrency model, sandbox readiness, Keychain-only secrets, Webhook trigger in
  MVP, build tooling); ADR 0014 accepted (GRDB.swift).
- README "Build & run in 5 minutes"; CONTRIBUTING rewritten for Phase 1.

### Added — Phase 0

- Product Requirements Document (`docs/PRD.md`) covering scope, architecture,
  the 11-action specification, the template language, data model, export
  format, canvas UI/UX spec, and roadmap.
- Phase 0 design kit (`mockups/shared/`): design tokens, node styling, theme
  toggle, and sample Flow/event/device data shared across the interactive
  HTML mockups.
- Four interactive mockups (`mockups/01`–`04`): canvas editor, inspector with
  `{{ }}` autocomplete, runs and events drawer, Flows list / devices / data /
  settings.
- `docs/DESIGN.md`: the design specification derived from the mockups.
- ADRs 0001–0013 recording the PRD decision table; 0014–0015 proposed.
- `docs/research/`: HomeKit / Catalyst constraint re-verification (2026-09-19).
- `scripts/lint-mockups.py` and `scripts/screenshot-mockup.sh` for mockup review.
