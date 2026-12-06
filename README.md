# Sereno

Sereno is a native Mac app that brings a simple automation model — a small,
fixed vocabulary of composable actions, JSON events flowing between them, a
visual node canvas, and shareable templates — to home automation, with
HomeKit as the first device backend. It exists because Apple's Home
automations and Shortcuts are shallow (limited conditions, no data
transforms, no HTTP in/out, no persistence, no debugging, no versioning),
while Home Assistant is powerful but heavy, YAML-centric, and not Mac-native.
Sereno is the power-user alternative to Shortcuts and the Home app: build
any automation on a visual canvas, react to and control HomeKit devices
reliably, and keep your own sensor data on your own Mac. It is open source
(Apache-2.0).

## Status

> **Version 0.5.0, pre-release.** Sereno runs every day on a real Home, but there is no tagged release yet, so expect
> rough edges and build from source. See [`docs/PLAN.md`](docs/PLAN.md) for task-by-task status,
> [`CHANGELOG.md`](CHANGELOG.md) for what changed, [`docs/DESIGN.md`](docs/DESIGN.md) for the UI spec, and
> [`docs/PRD.md`](docs/PRD.md) for the product spec. The template language is documented in
> [`docs/guides/templates.md`](docs/guides/templates.md).

What works today:

- **Flows** built from thirteen fixed action types: three triggers (Device Event, Schedule, Webhook) and ten actions
  (HTTP Request, Device Action, Condition, Transform, Delay, Store, Notify, Send to Flow, Approval, Run Command).
  Events are JSON; any config field can read upstream events with `{{ }}` templates.
- **HomeKit** with 49 standard device capabilities, plus custom capabilities: name a vendor characteristic HomeKit
  leaves unnamed and see that name everywhere ([ADR 0037](docs/adr/0037-custom-capability-aliases.md)).
- **Several homes.** A home picker chooses what the window shows; every Flow belongs to one home, and every home's
  enabled Flows keep running ([ADR 0041](docs/adr/0041-multiple-homes.md)).
- **Approval.** A Flow can stop and ask you, on this Mac or in a Slack, Discord or Teams channel, and carry on down
  its Approved or Denied branch when you answer ([ADR 0040](docs/adr/0040-approvals.md),
  [setup guide](docs/guides/approvals-setup.md)).
- **Run Command.** A Flow can run a script you placed in Sereno's scripts folder and approved with Touch ID
  ([ADR 0042](docs/adr/0042-run-command.md), [guide](docs/guides/run-command.md); see
  [Scripts and Run Command](#scripts-and-run-command) below).
- **The app.** A Flow canvas with an inspector and `{{ }}` autocomplete; runs, devices, data and dashboards views;
  export and import with a mapping sheet; a menu bar and launch at login.
- **Assistants.** A Claude skill that writes Flows and dashboards you paste in
  ([ADR 0036](docs/adr/0036-assistant-written-flows.md)), and a local MCP server an assistant can use to read your
  setup and save disabled Flows ([ADR 0039](docs/adr/0039-mcp-server-loopback-http.md)).
- **Touch ID** (or your Mac password) before the actions that matter most
  ([ADR 0038](docs/adr/0038-touch-id-confirmation.md)).

Not built yet: OAuth 2.0 credentials for non-HomeKit APIs (accepted in
[ADR 0035](docs/adr/0035-oauth2-credentials.md)), and restoring a backup. Every ADR linked above is Accepted.

Fan speed was confirmed on real hardware; window-covering, door and garage-door position writes are covered by
tests and the simulator only. If you have one, please confirm a position write works and tell us.

## Build & run in 5 minutes

### Prerequisites

- **macOS 26** or newer.
- **Xcode 26 or newer**, from the Mac App Store (CI builds and tests with Xcode 27.2 on GitHub's `xcode-27`
  runner; Xcode 26.x is no longer checked by CI). Launch it once so it finishes its
  first-run setup, and make sure the command line agrees with you about which
  Xcode is in charge: `xcode-select -p` should print a path inside
  `Xcode.app`, not `/Library/Developer/CommandLineTools`.
- **An Apple ID signed in under *Xcode › Settings… › Accounts***, and an "Apple Development" certificate (the
  *Manage Certificates…* button on that screen) created **before** you run `scripts/bootstrap.sh`. Without the
  certificate bootstrap writes an empty `DEVELOPMENT_TEAM`; put your Team ID in `App/Local.xcconfig` by hand.
  A free account (Xcode calls its team "Personal Team") builds and runs the app with
  `scripts/build-app.sh --without-homekit --open`; every HomeKit call then fails with a typed error, so Devices
  stays empty and device Flows fail. **HomeKit itself needs a paid membership** ($99/year): a free Personal Team
  is refused the `com.apple.developer.homekit` entitlement for a Mac Catalyst app (Xcode 26.4, verified
  2026-09-28), and free development signing also expires every 7 days.

### Steps

```bash
git clone <this repository>
cd sereno
scripts/bootstrap.sh          # check the toolchain, install missing xcodegen/swiftlint/swiftformat (asks first;
                              # --yes skips the prompts), write App/Local.xcconfig, generate the Xcode project
for p in FlowEngine FlowFormat FlowStore DeviceKit FlowServices FlowUI DocsKit; do (cd Packages/$p && swift test); done
                              # the first run needs network: GRDB is fetched
swiftformat --lint . && swiftlint --strict && scripts/check-imports.sh && shellcheck scripts/*.sh   # lint, as CI
scripts/build-app.sh --open                    # build the Catalyst app and launch it (paid team)
scripts/build-app.sh --without-homekit --open  # same, free Personal Team: no HomeKit entitlement
```

`bootstrap.sh` is idempotent — re-run it whenever you like; it never overwrites
an `App/Local.xcconfig` you already have. It reads your Team ID out of your
"Apple Development" codesigning identity and asks for a bundle identifier
prefix: any reverse-DNS string you control, defaulting to `com.example`. The
app's identifier becomes `<prefix>.sereno`, always lower case (set in `App/Config/Shared.xcconfig`).

The developer launch flags `--run-fixture <path>` and `--map-device <ref>=<id>` work in Debug builds only, and the
Flow they load stays off unless you also pass `--enable-fixture` (`App/CLAUDE.md`).

### What you should see

The Sereno window: a toolbar, a sidebar (Dashboards, Flows, Devices, Data, Credentials, and Settings pinned at the
bottom), and the canvas for the selected Flow. The first launch shows a HomeKit permission sheet. The skeleton
diagnostics window from slice 1 is still available behind a launch flag for checking the platform constraints (PRD
§3 C1): the interface idiom must be `mac`, not `pad`, or `TARGETED_DEVICE_FAMILY` lost its `6` and the app is a
scaled iPad app.

## Using the app

```bash
scripts/build-app.sh --open     # build the Catalyst app and launch it through LaunchServices
```

With a free Personal Team add `--without-homekit` (see Steps above); `App/DerivedData` is created by the first build.

- **Sidebar.** Dashboards (SQL panels over your tables and the device log, per home or across All homes with a `:home` parameter, drawn as line, bar, stat or table on a
  grid, with a time range from the last 15 minutes to 90 days), Flows (search, sort, tags, status dots), Devices
  (every HomeKit accessory with live state; select one to read or write its capabilities), Data (the tables your
  Flows write, a built-in read-only Device events table, plus a read-only SQL query mode), Credentials (names, kinds
  and which actions reference them; secret values are never shown) and Settings (theme, location, HomeKit,
  notifications, webhook server, approval channels, Commands, MCP, custom capabilities, retention, and the Device
  event log under Advanced: on by default, 30 days, 512 MB).
- **Canvas.** Add actions from the tray or the palette, drag from a port to connect, click an edge to select it
  and press ⌫ to delete it. Space or the middle button pans, scroll zooms, and below 35% zoom the canvas
  drops text to stay smooth. Auto-layout is ⇧⌥L. Press `?` for the full keyboard map.
- **⌘K** opens the command palette (actions, Flows, devices, commands). ⌘F finds a node in this Flow and ⌘⇧F
  searches across Flows.
- **Inspector.** Select a node to edit its configuration. Type `{{` in a template field for reference
  autocomplete, and use "Test this action" to run one action against a sample event without recording a run.
- **Runs drawer.** ⌘3 or the toolbar button opens it.
  Pick a run to see its steps and events, and to highlight the path it took on the
  canvas. "Re-run with this event" replays it, and "Copy run JSON" copies every step. A run paused at an Approval
  shows as Waiting, with a Cancel button; it survives quitting and relaunching Sereno.
- **Homes.** With more than one HomeKit home, a home picker chooses what the window shows. New, pasted and imported
  Flows go to the selected home; "Duplicate to home…" in a Flow's context menu copies one into another home.
  Dashboards are per home or across All homes.
- **Approval channels.** Settings › Approval channels sets where an Approval's question appears: this Mac's
  notifications, or a Slack, Discord or Teams channel whose buttons reach this Mac through a tunnel you run
  yourself (Tailscale Funnel or Cloudflare Tunnel). Each channel has a step-by-step setup guide in the app.
- **Custom capabilities.** Settings › Custom capabilities names the vendor characteristics HomeKit leaves
  unnamed (Eve's consumption, a status light), with a unit and a kind; the name shows on the device page, the Devices
  table, the pickers and the canvas, and a number or toggle can be treated as a standard capability. Names copy and
  paste as a `sereno.capability_aliases` file.
- **Import.** File › Import Flow… (⌘⇧I), or drop a `.flow.json` on the Flows list or the canvas. The mapping sheet
  matches the devices in the file to yours, shows which credentials are missing, and offers Replace or Import as
  copy when a Flow with the same slug exists. Imported Flows start disabled. Files over 10 MB are refused.
- **Export.** File › Export Flow… (⌘⇧E) writes one `.flow.json`. Settings › Advanced has "Export
  everything…" (a backup: all Flows, non-secret settings, credential names and kinds, and your table rows) and "Export
  diagnostics…" (app and system info, status, Flows, devices, recent run summaries and this launch's log). Neither
  contains a credential value, and the two files are redacted before they are written. Restoring a backup is
  not built yet; importing one only tells you what it contains.
- **Always-on.** Settings › General has Launch at login, Menu-bar mode, Show in Dock and Keep awake. With
  menu-bar mode on, a status item lists the state and offers Open Sereno, Run Flow ▸ (enabled Flows), Settings…
  and Quit Sereno, and closing the window leaves Flows running. Show in Dock can be turned off only while
  menu-bar mode is on. Keep awake stops idle sleep while Sereno runs; if the Mac sleeps anyway, a banner shows
  when it slept and woke; the banner hides when the Mac is set never to sleep on the current power source.
- **Where data lives.** Flows, run history, your tables and settings are in one SQLite file,
  `~/Library/Application Support/Sereno/app.sqlite`. Secrets are in the macOS Keychain, not in that file.
- **Paste a Flow.** With Flows showing and no Flow open, ⌘V with a whole `sereno.flow` document on the clipboard
  opens the same import sheet as File › Import. With a Flow open, ⌘V on the canvas pastes the actions into it.

To try the canvas on the 500-node performance fixture without touching your own Flows, run
`scripts/perf-canvas.sh --interactive`.

### Writing Flows with Claude

Sereno ships a Claude skill, `.claude/skills/sereno-flows/`, that teaches Claude to write a valid `sereno.flow`
document from a description ("turn the porch light on at sunset", "log humidity every 10 minutes"). Nothing in the
app calls a model: the skill runs in your own Claude, the document is plain JSON, and the app validates it, asks
which of your devices each reference means and opens it disabled, exactly as it does for an imported file.

- **From this repository.** Open the repo in Claude Code; the skill loads when you ask for a Flow. Claude can
  check its output before you paste with
  `swift run --package-path Packages/FlowFormat sereno-validate path/to/flow.json` (or `-` for stdin), which prints
  one `severity: path: message` line per finding and exits 0 when the Flow will import, 1 when it will not and 2
  when the input is not JSON.
- **With only the app installed.** Copy the folder to `~/.claude/skills/sereno-flows/` (the folder is
  self-contained: the action reference, the template reference and worked examples are inside it) and ask
  Claude for a Flow. Copy the JSON block it gives you, open Sereno on Flows with no Flow open, press ⌘V, review the
  import sheet, then read the Flow on the canvas and enable it.
- Claude references your devices by the names you give it (the sheet maps them to the real accessories) and
  credentials by name only; no secret ever appears in a Flow. It will not write a Flow that unlocks, opens or
  disarms anything without your explicit confirmation (ADR 0036).

Two things to know when building:

- Run `xcodegen generate --spec App/project.yml` after pulling or merging anything that adds a file under `App/`.
  The `.xcodeproj` is gitignored and `build-app.sh` does not regenerate it.
- Launch the app with `open`, not by exec'ing the binary from a shell. `scripts/build-app.sh --open` and
  `scripts/homekit-probe.sh` do this (`open -n`) because macOS attributes a directly exec'd Catalyst app to the
  terminal for privacy permissions, and the app aborts on its first HomeKit access.

### Scripts and Run Command

Run Command runs a script you wrote, never a command line a Flow contains. The gates, in order
([ADR 0042](docs/adr/0042-run-command.md); step by step in [`docs/guides/run-command.md`](docs/guides/run-command.md)):

- **One folder.** Only files in Sereno's scripts folder can run: Apple's user-scripts folder for the app,
  `~/Library/Application Scripts/<signing id>`. Sereno can list and run files there but cannot write to it, so a
  Flow, an imported document or an assistant can never create or change a script. A Flow stores the script's file
  name (a lowercase slug, no extension) and parameter values, never a path.
- **Your approval, per file hash.** Settings › Commands lists each script with its status. You approve one with
  Touch ID or your password after reading the whole file; Sereno records its SHA-256, and any change to the file
  stops its runs until you approve it again. Approvals stay on this Mac and are never exported or backed up.
- **No shell.** A script declares its parameters in `# sereno:` header lines (type, range, pattern, flag). Values
  are passed as a separate argument list, never through a shell; a value may not start with `-`, and secrets and
  credentials are refused as parameters.
- **Limits.** A timeout (1 to 3,600 seconds, default 120), 1 MiB of output, one run at a time per script, and every
  run in run history with its arguments and exit summary.

A script runs as you, outside Sereno's sandbox, so it can do anything you can: approve only what you have read.
It is started through `NSUserUnixTask` in the AppKit helper bundle, the one place in the codebase allowed to start
a process (`scripts/check-imports.sh` enforces it).

### MCP access

Sereno runs an MCP server on this Mac. With it on, an assistant that speaks MCP can read your devices, Flows, run
history and data tables, and save new Flows into Sereno. Every Flow it saves lands **disabled**: you read it on the
canvas and turn it on yourself. It cannot run a Flow, enable, disable or delete one, or touch a device, and secret
values never go through it. It can list your scripts (`list_commands`) but never read, approve, run or write one.
It can read Sereno's own Docs pages (`list_docs`, `read_doc`), so it answers from the guides of your version.
Any MCP client that supports HTTP servers with a header works, for example Claude Code or Cursor.

- **Turn it on.** Settings › MCP, switch "Allow MCP clients on this Mac" (Touch ID). It is off until you do this.
- **Connect your client.** The Connect group shows the URL, `http://127.0.0.1:8643/mcp`, with a Copy button. The
  client also needs the token, so the two other buttons copy it inside a ready-made setup (Touch ID):
  - "Copy for Claude Code" copies a command to paste in a terminal:
    `claude mcp add --transport http sereno http://127.0.0.1:8643/mcp --header "Authorization: Bearer <token>"`
  - "Copy JSON for other clients" copies a snippet for clients configured with an `mcpServers` file:

    ```json
    {
      "mcpServers": {
        "sereno": {
          "url": "http://127.0.0.1:8643/mcp",
          "headers": { "Authorization": "Bearer <token>" }
        }
      }
    }
    ```
- **Where the token lives.** Sereno keeps it in the Keychain. Your MCP client keeps its copy in its own
  configuration file, in plain text, which Sereno does not control. "Rotate" makes a new token and the old one stops
  working at once; do it if you think the token was shared.
- **Homes.** With more than one HomeKit home, the tools that list or save devices, Flows and runs take an optional
  `home` argument (a home id, or a name that matches exactly one home); without it they use the home selected in
  the app. Results say which home each device, Flow and run belongs to, and a Flow is saved into, and may use
  only the devices of, that one home.
- **Local only.** The server listens on this Mac's loopback address and nowhere else; nothing on your network can
  reach it. What the assistant then does with what it reads (it goes to whatever model your client uses) is your
  choice when you turn the switch on.

### First launch and HomeKit permission

The first launch triggers a one-time macOS prompt for Home access (PRD §3 C5). If you deny it, Sereno cannot ask again: re-enable
it under **System Settings › Privacy & Security › HomeKit** and relaunch.

### Other commands

```bash
scripts/build-app.sh --no-sign                # compile and link only; no Apple account needed (this is what CI runs)
scripts/build-app.sh --debuggable                # signed Debug build (carries get-task-allow); a signed build is Release by default
xcodegen generate --spec App/project.yml      # regenerate the project after editing App/project.yml
open App/Sereno.xcodeproj                   # work in Xcode
```

`App/Sereno.xcodeproj` is generated and gitignored. `App/project.yml` is the
source of truth — edit the YAML and regenerate, never the project file.

#### HomeKit probe

```bash
scripts/homekit-probe.sh                # signed build, launch the read-only HomeKit console, tail the log
scripts/homekit-probe.sh --allow-write  # additionally enable the confirmed "Write test..." button
```

The probe (`--homekit-probe`) lists authorization, health, every device with live state, and live events from the
real HomeKit adapter. It is read-only by default and the Write test button is hidden. With `--allow-write` (the app
flag is `--homekit-probe-allow-write`) the button opens a sheet that writes one value to a real accessory only after
you type the device name exactly (checkpoint (d)). "Try accessory setup (C3 spike)" calls `HMAccessorySetupManager`
on Catalyst 27 and logs the outcome; see `docs/research/2026-09-30-hmaccessorysetupmanager-catalyst-spike.md`. The
script launches the app through `open` (required for the HomeKit permission) and logs to
`/tmp/sereno-homekit-probe.log`.

### Troubleshooting

- **`Entitlement com.apple.developer.homekit not found and could not be included in profile`.** Two causes.
  With a paid team, the App ID exists in the portal without the HomeKit capability (this happens when your first
  build was `--without-homekit`): open developer.apple.com/account/resources/identifiers, select
  `<your prefix>.sereno`, tick **HomeKit**, save, and build again; automatic signing does not add the capability
  to an existing App ID. With a free Personal Team, HomeKit is a paid-membership capability: join the Apple
  Developer Program, or build with `scripts/build-app.sh --without-homekit`.
- **`No profiles for '<prefix>.sereno' were found`** or **`... doesn't support the HomeKit capability`.** Xcode has
  to register the App ID and issue a development profile carrying the HomeKit entitlement. Sign in under *Xcode ›
  Settings… › Accounts*, then re-run `scripts/build-app.sh`, which passes `-allowProvisioningUpdates` so Xcode can
  do that itself. If it still refuses, register the App ID by hand at developer.apple.com › Certificates,
  Identifiers & Profiles, tick **HomeKit**, and build again. A bundle identifier prefix someone else already
  claimed will also produce this: pick another one in `App/Local.xcconfig`.
- **`No Account for Team "ABCDE12345"`.** The `DEVELOPMENT_TEAM` in `App/Local.xcconfig` belongs to a team none of
  the Apple IDs in *Xcode › Settings… › Accounts* can see. Sign in with the right Apple ID, or set
  `DEVELOPMENT_TEAM` to a team ID that account actually has. Xcode shows the team IDs it knows under each
  account; `security find-certificate -p -c "Apple Development" | openssl x509 -noout -subject` (the `OU=` value)
  shows the one in your keychain, and the two have to agree.
- **Launch at login does nothing, or Sereno asks for approval.** Check System Settings › General › Login Items.
  A development build registers the path it was launched from, under `App/DerivedData`, so the login item points
  at your last build. If you move or rebuild the app elsewhere, turn Launch at login off and on again.
- **Diagnostics has no log for a crash.** The log in the diagnostics file covers only the current launch. Use
  Console.app, filtered on `sereno`, for earlier launches.
- **The Dock icon will not go away.** Show in Dock can be turned off only while Menu-bar mode is on, so Sereno
  stays reachable. Turn Menu-bar mode on first.
- **`xcodegen: command not found`.** `brew install xcodegen`, or re-run `scripts/bootstrap.sh`, which installs
  `xcodegen`, `swiftlint` and `swiftformat` together.
- **Wrong Xcode selected.** If `xcodebuild -version` prints an old version, or bootstrap complains about the
  Command Line Tools, point the toolchain at the right Xcode:
  `sudo xcode-select --switch /Applications/Xcode.app`.
- **`Command CodeSign failed` on `macOSBridge.bundle`.** The AppKit bundle is deliberately built unsigned and
  signed on copy with the app's identity. If you changed its signing settings in `App/project.yml`, put them back.
- **A rebuilt app shows the generic icon in the Dock or AltTab.** macOS caches the icon by the bundle folder's date;
  `scripts/build-app.sh` touches the folder after every build. If you built another way, run `touch` on `Sereno.app`.

## How to look at the mockups

The mockups are plain HTML + CSS + vanilla JS. There is no build step —
open a file directly in Safari or Chrome:

- `mockups/01-canvas.html` — the main editor: canvas, node rendering, edges,
  pan/zoom, selection, context menus, inspector panel
- `mockups/02-inspector-autocomplete.html` — the action config editor and
  `{{ }}` reference autocomplete
- `mockups/03-run-and-events.html` — run log, event viewer, test-run flow
- `mockups/04-flows-list-and-devices.html` — Flow list/sidebar, device
  browser, settings shell
- `mockups/05-device-capabilities.html` — device capabilities and their options
- `mockups/06-flow-device-config.html` — devices inside a Flow
- `mockups/07-table-filters.html` — Excel-style table filters
- `mockups/08-capability-mapper.html` — naming custom capabilities
- `mockups/09-inspector-redesign.html` — the current inspector layout
- `mockups/11-approvals.html` — the Approval action, waiting runs and approval channels
- `mockups/shared/` — shared tokens, node styling, theme toggle, and sample
  Flow/event/device data used by all of the above

The resulting design spec is
[`docs/DESIGN.md`](docs/DESIGN.md), which is the source of truth for the UI;
where a mockup and DESIGN.md disagree, DESIGN.md wins. Appendix A there is a
step-by-step review script.

## Why you must build from source

HomeKit on macOS only works inside Mac Catalyst apps, and Apple does not
allow the HomeKit entitlement in Developer ID (notarized) builds — only
development-signed builds, or a Mac App Store build, may request it. In
practice that means:

- Sereno will not ship as a notarized, drag-and-drop download for the
  foreseeable future.
- Everyone — the author included — runs a development-signed build, compiled
  locally with their own Apple Developer Team ID.
- Your Team ID goes in a gitignored `App/Local.xcconfig`.
  [`App/Local.xcconfig.example`](App/Local.xcconfig.example) shows the expected
  shape and where to find the Team ID, and `scripts/bootstrap.sh` writes the
  file for you as part of the one-time setup.
- A free Apple ID builds and runs the app without HomeKit
  (`scripts/build-app.sh --without-homekit`). HomeKit needs a paid Apple
  Developer membership ($99/year): a free Personal Team is refused the
  entitlement for a Mac Catalyst app (verified 2026-09-28 against Xcode 26.4),
  and free development signing expires every 7 days, so a paid account is what
  you want once Flows talk to real devices.
- A Mac App Store build (sandboxed, no re-signing) is a phase 3 decision and
  is not available today.

## Security

- Everything stays on your Mac, in one local database. Nothing is sent anywhere unless a Flow you wrote says so
  (an HTTP Request action). There is no telemetry and no cloud sync.
- Secrets live in the macOS Keychain and are referred to by name. They are never shown, logged or exported.
- Touch ID (or your Mac password) confirms the few actions that matter most: arming a Flow that writes to a lock,
  alarm or garage door, opening the webhook server to the network, exporting everything or diagnostics, deleting a
  credential, turning on the MCP server or copying its token, and approving a script for Run Command.
- The Webhook trigger listens on loopback only (127.0.0.1) unless you turn that off yourself.
- Flows cannot run shell commands or read and write files. The one way to run a program is Run Command, which runs
  only a script you placed in Sereno's scripts folder and approved by its hash (see
  [Scripts and Run Command](#scripts-and-run-command)). The only SQL a Flow or dashboard can run is read-only.
- The approvals listener (`127.0.0.1:8645`) and the MCP server (`127.0.0.1:8643`) listen on loopback only. Chat
  buttons reach the approvals listener through a tunnel you run, and every request's signature is checked.
- On: Hardened Runtime for the app and its AppKit helper bundle, and code signing with the developer's own
  Apple Developer certificate (`scripts/build-app.sh` verifies both after every signed build).
- Off: the App Sandbox and notarization. Apple does not allow the HomeKit entitlement in Developer ID builds, so a
  notarized download is not possible, and the sandbox is deferred (ADR 0018; the code is written to be
  sandbox-ready). What that means for you: build it from source and read it, or trust the signature of whoever
  built it for you.
- To report a vulnerability, see [`SECURITY.md`](SECURITY.md).

## Repository layout

```
sereno/
├── README.md, LICENSE, CONTRIBUTING.md,
│   CODE_OF_CONDUCT.md, SECURITY.md, CHANGELOG.md
├── CLAUDE.md, AGENTS.md                       — agent guides (one per directory)
├── docs/            — PRD, PLAN, DESIGN, DECISIONS, TEMPLATE, ADRs, guides, research, brand
├── mockups/         — HTML/JS mockups the UI was designed from + shared/ kit
├── App/             — project.yml (XcodeGen spec), Catalyst app sources, macOSBridge AppKit bundle,
│                      Config/*.xcconfig, Local.xcconfig.example; the .xcodeproj is generated, never
│                      committed, and DerivedData is created by a build
├── Packages/        — FlowEngine, FlowFormat, FlowStore, DeviceKit, FlowServices, FlowUI, DocsKit
│                      (six local SPM packages)
├── .claude/skills/  — sereno-flows, the Claude skill that writes Flows and dashboards
├── Fixtures/        — sample Flows, runner and perf fixtures, device snapshots for the simulator
├── scripts/         — bootstrap, build-app, check-imports, coverage-gate, perf-canvas, mockup tools
│                      (each has a header; see scripts/CLAUDE.md)
└── .github/         — CI, dependabot, issue/PR templates, labels
```

## Roadmap

- **Phase 0 (done):** finalize the canvas UI/UX with HTML mockups; produce
  `docs/DESIGN.md`; gate — the author reviews and says "go" before any Swift.
- **Phase 1 (now) — MVP:** Swift package skeleton and CI; FlowEngine (model,
  template language, runner, scheduler) and FlowFormat; HomeKitAdapter; the
  actions (eleven planned, thirteen built: ADR 0040 added Approval and ADR
  0042 Run Command); the canvas UI ported from the mockups; export/import;
  dogfooding on a real Home. Built ahead of plan: dashboards (ADR 0031),
  the MCP server (ADR 0039: loopback HTTP inside the app, not local stdio)
  and multiple homes (ADR 0041).
- **Phase 2:** persisted timers, a community `.flow.json` library, a Home
  Assistant adapter.
- **Phase 3:** iOS companion, Mac App Store build, Matter adapter.
- **Later, not MVP:** open-core business model — the app stays free and
  local forever; optional paid cloud services (remote access, push, sync).

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md) for how changes land (fork, branch, pull request, CI, review, squash
merge), commit conventions and the ADR process. New action or trigger types need an accepted ADR first. Report
security issues privately as described in [`SECURITY.md`](SECURITY.md), never in a public issue.

## License

Apache License 2.0. See [`LICENSE`](LICENSE).
