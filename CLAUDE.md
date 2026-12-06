# Sereno — guidance for coding agents

Sereno is a native Mac app (Mac Catalyst, SwiftUI) that runs node-graph automation Flows over HomeKit: a Flow is
a graph of thirteen fixed action types, events are JSON, templates use `{{ }}`, everything lives in one local
SQLite database, and nothing leaves the Mac unless a Flow says so. This file is the map. Every package, the app
directory and the busiest folders inside them have their own `CLAUDE.md` with the detail for that part; read the one
for the directory you are in (the full list is in `docs/CLAUDE.md`).

## Where the truth lives

| Question | Read |
|---|---|
| What the product is and must never do | `docs/PRD.md` (§5 constraints, §7 the actions; ADR 0042 adds a 13th) |
| Why an architectural choice was made | `docs/adr/` (index in `docs/adr/README.md`) |
| The ADRs to read first | `0016` layering, `0017` concurrency, `0022` templates, `0023` runner, `0027` shell, `0028` host |
| How the UI must look and behave | `docs/DESIGN.md` (tokens §2, canvas §3–§5, inspector §8, keyboard map) |
| A UI rule that is not in DESIGN yet | `docs/DECISIONS.md` (`D-NN` rows; add a row, never delete one) |
| What is being built now, and the working rules | `docs/PLAN.md` ("Start here", "Working rules", slice tables) |
| Template filters and grammar | `docs/guides/templates.md` |
| What changed | `CHANGELOG.md` |
| How to build, sign, lint, name branches | `README.md` "Build & run", `CONTRIBUTING.md` |

## Repository map

```
Packages/FlowEngine    pure Swift: Flow model, JSON values, template language, graph, executors' contracts,
                       Run Command's script header and argument rules (Command/)
Packages/FlowFormat    pure Swift: sereno.flow / dashboard / backup documents, validator, importer, redaction;
                       the sereno-validate command (ADR 0036)
Packages/DocsKit       pure Swift (Foundation only): the Docs pages under docs/guides/ (bundled): front matter,
                       Markdown block model, links and anchors, search, drift tests (ADR 0043)
Packages/FlowStore     GRDB over one SQLite file: Flows, runs, credentials metadata, user tables, migrations
Packages/DeviceKit     device model and hub; HomeKitAdapter (the only HomeKit import); SimulatedBackend
Packages/FlowServices  the runtime (AppRuntime, runner, scheduler), HTTP, webhook, notify, secrets, diagnostics,
                       approvals, Run Command's catalog and executor (Commands/), the MCP server (its
                       `list_docs` / `read_doc` read the bundled Docs through DocsKit, ADR 0043 §8; dashboards
                       and capability aliases, ADR 0044)
Packages/FlowUI        every SwiftUI view: shell, canvas (UIKit/CALayer), inspector, runs, dashboards, devices, data,
                       credentials, settings
App/Sereno             the thin Catalyst host: composition root, HostServices, RuntimeHost, menu bar
App/macOSBridge        a plain AppKit bundle loaded at runtime: status item, sleep/wake, keep-awake, cursors,
                       the scripts folder (list, read, run through `NSUserUnixTask`)
App/Shared             MacBridgeProtocol.swift, compiled into both targets
Fixtures/              sample Flows and events used by tests and the simulator (map: Fixtures/README.md)
.claude/skills/        sereno-flows: the Claude skill that writes Flow documents (ADR 0036; ships to users)
scripts/               build-app.sh, check-imports.sh, coverage-gate.sh, perf-canvas.sh, bootstrap.sh
docs/, mockups/        documentation (above) and the Phase 0 HTML mockups the UI was designed from
```

Every directory with its own `CLAUDE.md` is listed in `docs/CLAUDE.md` ("Agent guides"), so the right file is two
hops away: this map, then that list.

## Layering (enforced by `scripts/check-imports.sh`, ADR 0016)

- `FlowEngine`, `FlowFormat` and `DocsKit` import nothing but Foundation. No UI, no HomeKit, no GRDB, no Combine;
  `DocsKit` depends on no other package (its tests use FlowFormat to validate page examples).
- Only `Packages/DeviceKit/Sources/HomeKitAdapter` may `import HomeKit`; only `App/` may import `HomeKitAdapter`.
- Only `FlowUI` (and `App/`) may import SwiftUI, UIKit or AppKit. `FlowUI` never imports HomeKit, AppKit,
  ServiceManagement or GRDB; it reaches the host through the `HostServices` protocol (ADR 0028).
- `FlowServices` may use Network, UserNotifications and Security, never GRDB directly (go through FlowStore). It
  depends on DocsKit for the MCP Docs tools only.
- No process creation anywhere (`Process`, `NSTask`, `posix_spawn`, `system(`, AppleScript tasks). The single
  exception is `NSUserUnixTask` in `App/macOSBridge/ScriptsFolder.swift`, for Run Command (ADR 0042 §3). Files move
  only through `.fileExporter` / `.fileImporter` (ADR 0018).

## Invariants that every change keeps

- Swift 6 strict concurrency: actors for state, `@MainActor` for UI, no `@unchecked Sendable`.
- Secrets live in the Keychain and are referenced by name; they are never rendered, logged, exported or shown
  (ADR 0019). `FlowFormat.SecretRedactor` runs over every exported document.
- The webhook trigger binds to loopback unless the user opts out (ADR 0020). The approvals listener is
  `127.0.0.1:8645`, loopback only with no opt-out (ADR 0040); chat buttons reach it through the user's own tunnel.
- Every Flow belongs to one HomeKit home (ADR 0041): a slug is unique per home only, so look Flows up by id or by
  `(slug, home)`; `"any"`, Send to Flow and device pickers stay inside the Flow's home; credentials, approval
  channels, Settings, webhook paths and user tables are global. Home names and ids are user data (never logged
  `.public`, never exported, a count only in diagnostics).
- The thirteen action types are fixed (ADR 0005 as amended by ADR 0040, which added Approval, and ADR 0042, which
  added Run Command). Extend behaviour through config fields and template filters, not new node types.
- UI uses `DesignTokens` only: no literal colours, sizes or durations. New UI rules get a `D-NN` row first.
- Tests use Swift Testing. The template parser and cron files stay at 100 % line coverage
  (`scripts/coverage-gate.sh`, invocation in `.github/workflows/ci.yml`).

## Build, test, run

```sh
scripts/bootstrap.sh                                  # one-time: toolchain, Homebrew tools, Local.xcconfig, xcodeproj
for p in FlowEngine FlowFormat FlowStore DeviceKit FlowServices FlowUI DocsKit; do (cd Packages/$p && swift test); done
swiftformat . --config .swiftformat && swiftlint --strict && scripts/check-imports.sh && shellcheck scripts/*.sh
xcodegen generate --spec App/project.yml              # after adding or moving any file under App/
scripts/build-app.sh                                  # signed (needs App/Local.xcconfig); --no-sign otherwise
open -n App/DerivedData/Build/Products/Debug-maccatalyst/Sereno.app --stderr /tmp/sereno.log --args --runtime-console
```

Launch only with `open -n … --args`: HomeKit and notifications are gated by TCC per bundle, and a debugger or a
direct binary launch gets a different identity. `swift test` on macOS covers everything except the real HomeKit
adapter; `SimulatedBackend` stands in for it. `App/Local.xcconfig`, `App/DerivedData` and `App/Sereno.xcodeproj`
are never committed.

## How to extend (pointers; the recipes are in each directory's CLAUDE.md)

- A new config field on an action: `FlowEngine/Config`, then `FlowUI/Inspector/ActionSchemas.swift`, then tests.
- A new template filter: `FlowEngine/Template`, `docs/guides/templates.md`, keep the coverage gate at 100 %.
- A Docs page: a `.md` file under `docs/guides/` (no code change; the next build bundles it). Front matter, link,
  image and example rules are in `Packages/DocsKit/CLAUDE.md`; `swift test` in `Packages/DocsKit` checks the tree.
- A new setting or host capability: `FlowStore` settings key, `FlowUI/Settings`, `HostServices` (and the bridge
  if AppKit is needed, as an `@objc optional` member with a note in ADR 0028).
- A new document or export: `FlowFormat` type with `format` and `format_version`, redaction, validator, tests.
- Any change to the Flow document, a config field, a capability slug or a template filter: update
  `.claude/skills/sereno-flows/references/` in the same change (ADR 0036; `SkillExamplesTests` keeps the examples
  valid; `swift run --package-path Packages/FlowFormat sereno-validate <file>` checks one document).
- A dashboard panel option or visualization: `FlowEngine/Dashboard`, FlowFormat's `DashboardValidator`, then
  `Packages/FlowUI/Sources/FlowUI/Dashboards/CLAUDE.md`.
- Anything not in the PRD: write an ADR from `docs/adr/0000-template.md` before the code.

## Working with this repo as an agent

- Read `docs/PLAN.md` "Working rules" first. Work happens on `p1/<task>` branches with an exclusive file list,
  merged `--no-ff`; `swiftformat` runs on `main` after each merge.
- When a Fable session orchestrates, it delegates every file change to an Opus or Sonnet agent and keeps review, merge
  and CI for itself (Jorge, 2026-10-29).
- Conventional commits (`feat(ui): …`, `fix(engine): …`, `docs: …`), each ending with a `Co-Authored-By:` line
  naming the model that wrote it.
- Agents do not launch the app; builds made in a worktree are unregistered from LaunchServices by `build-app.sh`
  (pass `--register` only on main).
- The database and the Home the app talks to are the owner's real ones. Do not write to devices, do not create
  or delete Flows you did not create, quit only the app instance you launched.
- When the code and a document disagree, the PRD and ADRs win over the code; say so in the report rather than
  silently changing either.
