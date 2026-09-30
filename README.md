# Sereno

Sereno is a native Mac app that brings the node-graph automation automation model — a small,
fixed vocabulary of composable actions, JSON events flowing between them, a
visual node canvas, and shareable templates — to home automation, with
HomeKit as the first device backend. It exists because Apple's Home
automations and Shortcuts are shallow (limited conditions, no data
transforms, no HTTP in/out, no persistence, no debugging, no versioning),
while Home Assistant is powerful but heavy, YAML-centric, and not Mac-native.
Sereno is the power-user alternative to Shortcuts and the Home app: build
any automation on a visual canvas, react to and control HomeKit devices
reliably, and keep your own sensor data on your own Mac. It is open source
(Apache-2.0); the first user is the author.

## Status

> **Phase 1 — in progress.** Phase 0 (the mockups and the design spec) is done.
> What is landing now is scaffolding: the local Swift package skeleton, the Mac
> Catalyst app shell, and CI. The app builds and opens a window, and that window
> reports on itself — there is no canvas, no engine, and no HomeKit reading yet.
> Nothing here is usable. See [`docs/PLAN.md`](docs/PLAN.md) for task-by-task
> status, [`docs/DESIGN.md`](docs/DESIGN.md) for the UI spec the Swift build
> ports, and [`docs/PRD.md`](docs/PRD.md) for the full product spec. The template language is
> documented in [`docs/TEMPLATE.md`](docs/TEMPLATE.md).
>
> Since then, slice 2 shipped the template language (parser, renderer and edit-time validation in
> `FlowEngine`) and settled how the canvas is drawn (one `CALayer` per node, ADR 0015). Slice 3 is in
> progress: the Flow runner, the scheduler and run history. Still nothing you can use end to end.

## Build & run in 5 minutes

### Prerequisites

- **macOS 26** or newer.
- **Xcode 26.x**, from the Mac App Store. Launch it once so it finishes its
  first-run setup, and make sure the command line agrees with you about which
  Xcode is in charge: `xcode-select -p` should print a path inside
  `Xcode.app`, not `/Library/Developer/CommandLineTools`.
- **An Apple ID signed in under *Xcode › Settings… › Accounts***. A free account
  (Xcode calls its team "Personal Team") is enough to build and run the app with
  `scripts/build-app.sh --without-homekit --open`; every HomeKit call then fails
  with a typed error, which is fine until the HomeKit adapter lands. **HomeKit
  itself needs a paid membership** ($99/year): a free Personal Team is refused
  the `com.apple.developer.homekit` entitlement for a Mac Catalyst app (Xcode
  26.4, verified 2026-09-28), and free development signing also expires every
  7 days.

### Steps

```bash
git clone <this repository>
cd Sereno
scripts/bootstrap.sh          # check the toolchain, write App/Local.xcconfig, generate the Xcode project
scripts/build-app.sh --open                    # build the Catalyst app and launch it (paid team)
scripts/build-app.sh --without-homekit --open  # same, free Personal Team: no HomeKit entitlement
```

`bootstrap.sh` is idempotent — re-run it whenever you like; it never overwrites
an `App/Local.xcconfig` you already have. It reads your Team ID out of your
"Apple Development" codesigning identity and asks for a bundle identifier
prefix: any reverse-DNS string you control, defaulting to `com.example`. The
app's identifier becomes `<prefix>.sereno` (bundle
identifiers can't contain one, which is why it isn't spelled `Sereno`).

### What you should see

A window titled **Sereno — Phase 1 skeleton** listing what the app found out
about itself at launch. In a correct build:

| Row | Expected |
|-----|----------|
| Interface idiom | `mac` — Catalyst is running with the Mac idiom, not scaling an iPad layout |
| Catalyst interface | `Optimize for Mac (UIDeviceFamily 6)` |
| macOSBridge | `loaded`, with a version — the AppKit bundle in `Contents/PlugIns` opened inside the Catalyst process |
| FlowUI module | `FlowUI` — the local SPM packages are linked |
| Device backend | `homekit` — `DeviceKit/HomeKitAdapter` is linked |
| Bundle identifier | `<your prefix>.sereno` |

The first two rows are the ones worth checking: they are the runtime proof of
the platform constraint the whole app is built around (PRD §3 C1). If the idiom
says `pad`, `TARGETED_DEVICE_FAMILY` lost its `6` and the app is a scaled iPad
app, not a Mac app.

That window is the entire app today.

### First launch and HomeKit permission

Nothing asks for HomeKit yet — the skeleton never touches a device. Once
device reading lands, the first attempt triggers a one-time macOS prompt for
Home access (PRD §3 C5). If you deny it, Sereno cannot ask again: re-enable
it under **System Settings › Privacy & Security › HomeKit** and relaunch.

### Other commands

```bash
scripts/build-app.sh --no-sign                # compile and link only; no Apple account needed (this is what CI runs)
scripts/build-app.sh --configuration Release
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

- **`Entitlement com.apple.developer.homekit not found and could not be included
  in profile`** with a paid team: the App ID exists in the portal without the
  HomeKit capability (this happens when your first build was
  `--without-homekit`). Open developer.apple.com/account/resources/identifiers,
  select `<your prefix>.sereno`, tick **HomeKit**, save, and build again.
  Automatic signing does not add the capability to an existing App ID.

**`No profiles for '<prefix>.sereno' were found`** or **`... doesn't support
the HomeKit capability`** — Xcode has to register the App ID and issue a
development profile carrying the HomeKit entitlement. Sign in under *Xcode ›
Settings… › Accounts*, then re-run `scripts/build-app.sh`, which passes
`-allowProvisioningUpdates` so Xcode can do that itself. If it still refuses,
register the App ID by hand at developer.apple.com › Certificates, Identifiers
& Profiles, tick **HomeKit**, and build again. A bundle identifier prefix
someone else already claimed will also produce this — pick another one in
`App/Local.xcconfig`.

**`Entitlement com.apple.developer.homekit not found and could not be included
in profile`** — your team is a free Personal Team. HomeKit is a paid-membership
capability. Join the Apple Developer Program, or use
`scripts/build-app.sh --no-sign` to compile without running.

**`No Account for Team "ABCDE12345"`** — the `DEVELOPMENT_TEAM` in
`App/Local.xcconfig` belongs to a team none of the Apple IDs in *Xcode ›
Settings… › Accounts* can see. Sign in with the right Apple ID, or set
`DEVELOPMENT_TEAM` to a team ID that account actually has. Xcode shows the team
IDs it knows under each account; `security find-certificate -p -c "Apple Development" | openssl x509 -noout -subject` (the `OU=` value)
shows the one in your keychain, and the two have to agree.

**`xcodegen: command not found`** — `brew install xcodegen`, or re-run
`scripts/bootstrap.sh`, which installs `xcodegen`, `swiftlint` and
`swiftformat` together.

**Wrong Xcode selected** — if `xcodebuild -version` prints an old version, or
bootstrap complains about the Command Line Tools, point the toolchain at the
right Xcode: `sudo xcode-select --switch /Applications/Xcode.app`.

**`Command CodeSign failed` on `macOSBridge.bundle`** — the AppKit bundle is
deliberately built unsigned and signed on copy with the app's identity. If you
changed its signing settings in `App/project.yml`, put them back.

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
- `mockups/shared/` — shared tokens, node styling, theme toggle, and sample
  Flow/event/device data used by all of the above

All four mockups are complete. The resulting design spec is
[`docs/DESIGN.md`](docs/DESIGN.md), which becomes the source of truth for the
Swift build once signed off; Appendix A there is a step-by-step review script.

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

## Repository layout

```
Sereno/
├── README.md, LICENSE, CONTRIBUTING.md,          — exists
│   CODE_OF_CONDUCT.md, SECURITY.md, CHANGELOG.md
├── docs/            — PRD, PLAN, DESIGN.md, DECISIONS.md, ADRs, — exists (ARCHITECTURE.md and
│                       ARCHITECTURE.md, action/template reference    references come in Phase 1)
├── mockups/         — Phase 0 HTML/JS                          — exists (4 mockups + shared/ kit)
├── App/             — project.yml (XcodeGen spec), Catalyst    — exists (app shell; the
│                       app sources, macOSBridge AppKit bundle,      .xcodeproj is generated,
│                       Config/*.xcconfig, Local.xcconfig.example    never committed)
├── Packages/        — FlowEngine, FlowStore, DeviceKit,        — exists (five local SPM
│                       FlowFormat, FlowUI (local SPM)               packages, near-empty)
├── Fixtures/        — sample Flows, perf fixture,              — not yet (Phase 1)
│                       HomeKit simulator snapshots
├── scripts/         — bootstrap.sh, build-app.sh, lint          — exists (setup + build +
│                                                                   mockup lint/screenshot)
└── .github/         — CI, issue/PR templates, labels            — landing in this slice
```

## Roadmap

- **Phase 0 (done):** finalize the canvas UI/UX with HTML mockups; produce
  `docs/DESIGN.md`; gate — the author reviews and says "go" before any Swift.
- **Phase 1 (now) — MVP:** Swift package skeleton and CI; FlowEngine (model,
  template language, runner, scheduler) and FlowFormat; HomeKitAdapter; the
  11 actions; the canvas UI ported from the mockups; export/import; dogfood
  the author's sensor pipeline for two weeks.
- **Phase 2:** local-stdio MCP server, persisted timers, a community
  `.flow.json` library, dashboards over Store tables, a Home Assistant
  adapter.
- **Phase 3:** iOS companion, Mac App Store build, Matter adapter.
- **Later, not MVP:** open-core business model — the app stays free and
  local forever; optional paid cloud services (remote access, push, sync).

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md) for how to propose changes, branch
naming, commit conventions, and the ADR process — especially relevant during
Phase 0, when most contributions are feedback on the mockups.

## License

Apache License 2.0. See [`LICENSE`](LICENSE).
