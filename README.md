# APP_NAME

APP_NAME is a native Mac app that brings the node-graph automation automation model — a small,
fixed vocabulary of composable actions, JSON events flowing between them, a
visual node canvas, and shareable templates — to home automation, with
HomeKit as the first device backend. It exists because Apple's Home
automations and Shortcuts are shallow (limited conditions, no data
transforms, no HTTP in/out, no persistence, no debugging, no versioning),
while Home Assistant is powerful but heavy, YAML-centric, and not Mac-native.
APP_NAME is the power-user alternative to Shortcuts and the Home app: build
any automation on a visual canvas, react to and control HomeKit devices
reliably, and keep your own sensor data on your own Mac. It is open source
(Apache-2.0); the first user is the author.

## Status

> **Phase 0 — design.** This repository currently holds interactive HTML/CSS/JS
> mockups and a design spec, not a working app. There is no Swift code and
> nothing to build or run yet. See [`docs/PLAN.md`](docs/PLAN.md) for the
> current task-by-task status, and [`docs/PRD.md`](docs/PRD.md) for the full
> product spec driving this work.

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

As of this writing, `mockups/shared/` exists; the four page mockups above are
being built out page by page. Check `docs/PLAN.md` before assuming a given
file exists. Once signed off, the resulting design spec will live at
`docs/DESIGN.md` and becomes the source of truth for the Swift build.

## Why you must build from source

HomeKit on macOS only works inside Mac Catalyst apps, and Apple does not
allow the HomeKit entitlement in Developer ID (notarized) builds — only
development-signed builds, or a Mac App Store build, may request it. In
practice that means:

- APP_NAME will not ship as a notarized, drag-and-drop download for the
  foreseeable future.
- Everyone — the author included — runs a development-signed build, compiled
  locally with their own Apple Developer Team ID.
- Your Team ID goes in a gitignored `Local.xcconfig` (at `App/Local.xcconfig`
  once the Xcode project exists); an `App/Local.xcconfig.example` will show
  the expected shape, and `scripts/bootstrap.sh` will automate the one-time
  setup.
- A free Apple Developer account works, but development-signed builds must
  be re-signed every 7 days; a paid account ($99/year) removes that limit
  and is recommended if you plan to run APP_NAME continuously.
- A Mac App Store build (sandboxed, no re-signing) is a phase 3 decision and
  is not available today.

## Repository layout

```
APP_NAME/
├── README.md, LICENSE, CONTRIBUTING.md,          — exists
│   CODE_OF_CONDUCT.md, SECURITY.md, CHANGELOG.md
├── docs/            — PRD, PLAN, DESIGN.md (draft), ADRs,       — exists (PRD.md, PLAN.md,
│                       ARCHITECTURE.md, action/template reference    DESIGN.md draft)
├── mockups/         — Phase 0 HTML/JS                          — exists (shared/ design kit;
│                                                                   page mockups in progress)
├── App/             — Xcode project, Catalyst target,          — not yet (Phase 1)
│                       macOSBridge bundle, Local.xcconfig.example
├── Packages/        — FlowEngine, FlowStore, DeviceKit,        — not yet (Phase 1)
│                       FlowFormat, FlowUI (local SPM)
├── Fixtures/        — sample Flows, perf fixture,              — not yet (Phase 1)
│                       HomeKit simulator snapshots
├── scripts/         — bootstrap.sh, lint, release               — partial (mockup lint +
│                                                                   screenshot helper)
└── .github/         — CI, issue/PR templates, labels            — not yet (Phase 1)
```

## Roadmap

- **Phase 0 (now):** finalize the canvas UI/UX with HTML mockups; produce
  `docs/DESIGN.md`; gate — the author reviews and says "go" before any Swift.
- **Phase 1 — MVP:** Swift package skeleton and CI; FlowEngine (model,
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
