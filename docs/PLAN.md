# APP_NAME — Build plan

> **Start here.** Phase 0 is complete; checkpoint (a) passed 2026-09-28 ("go"). Phase 1 slice 1 is in progress
> (this file, "Phase 1 — slice 1"). Read this file, then `docs/DESIGN.md` and `docs/DECISIONS.md`; the "Working
> rules" section below is binding. Assumption unless Jorge says otherwise: paid Apple developer account (PRD §18 Q3).
> Review tooling: `scripts/lint-mockups.py`, `scripts/screenshot-mockup.sh` (headless Microsoft Edge; Chrome is
> not installed). Subagents work in git worktrees under `.claude/worktrees/` on `p1/<task>` branches, merged into
> `main` with `--no-ff` after the orchestrator's review.

Orchestrator: Claude (Fable 5.1). Source of truth: `docs/PRD.md`. Kickoff rules: `docs/PRD.md` §4 + the kickoff prompt.
Status: ☐ todo · ◐ in progress · ☑ done · ⊘ cut · ⏸ waiting on Jorge

Branching: orchestrator setup commits go to `main`; every subagent works on its own branch (`p0/<task>`,
`p1/<task>`) in a git worktree and is merged after review. Conventional commits.

## Working rules (from the kickoff prompt, 2026-09-19)

- Orchestrator plans, delegates, reviews, integrates. Own effort reserved for architecture, ADRs, canvas/engine design, template-language design, security review, final review of every PR.
- Model policy: Fable for architecture/ADR review/canvas interaction design/security/final review; Opus for canvas mockup, autocomplete mockup, FlowEngine core, HomeKitAdapter, canvas UIView/CALayer, SQLite schema; Sonnet for mockups 03/04, README/CI/lint, tests for written specs, fixtures, SimulatedBackend, docs, marketing page, inspector forms.
- Every subagent gets: PRD sections owned, allowed file paths, acceptance criteria, report format. Independent tasks run in parallel; no two subagents edit the same file concurrently.
- Every non-trivial decision not in the PRD gets an ADR in `docs/adr/NNNN-title.md`.
- Deviating from the PRD requires asking Jorge first.
- Small conventional commits; PR-sized branches.
- Tests: template parser at 100% coverage; `FlowEngine` and `FlowFormat` pass `swift test` without Catalyst or HomeKit.
- Checkpoints (stop and wait for Jorge): (a) after `DESIGN.md`; (b) after package skeleton + CI green; (c) after the canvas perf prototype (PRD §18 Q2); (d) before the first HomeKit write to a real device.
- Progress reports: TL;DR · what shipped · what's blocked · decisions needed. Bullets only.
- App name stays `APP_NAME` until Jorge renames.

## Phase 0 — Design (PRD §4)

Gate: Jorge reviews `docs/DESIGN.md` and says "go" before any Swift.

| # | Task | Model | Files | Status |
|---|------|-------|-------|--------|
| 0.1 | Init repo, move PRD to `docs/PRD.md` | Fable | `docs/PRD.md` | ☑ |
| 0.2 | Re-verify PRD §3 HomeKit/Catalyst constraints against current Apple docs | Sonnet | `docs/research/2026-09-19-homekit-catalyst-verification.md` | ☑ |
| 0.3 | Shared design kit: tokens, node anatomy, theme toggle, sample Flow/events/devices/runs, brief | Fable | `mockups/shared/*` | ☑ |
| 0.4 | Mockup 01 — canvas editor | Opus | `mockups/01-canvas.html` | ☑ |
| 0.5 | Mockup 02 — inspector + `{{` autocomplete | Opus | `mockups/02-inspector-autocomplete.html` | ☑ |
| 0.6 | Mockup 03 — runs & events drawer | Sonnet | `mockups/03-run-and-events.html` | ☑ |
| 0.7 | Mockup 04 — Flows list, devices, data, settings | Sonnet | `mockups/04-flows-list-and-devices.html` | ☑ |
| 0.8 | ADRs 0001–0013 from PRD §1 decision table | Sonnet | `docs/adr/*` | ☑ |
| 0.9 | Repo hygiene: LICENSE, README, CONTRIBUTING, CODE_OF_CONDUCT, SECURITY, CHANGELOG, .gitignore, .editorconfig | Sonnet | root files | ☑ |
| 0.10 | Review every mockup against PRD §11 + brief; fix-up rounds | Fable | — | ☑ |
| 0.11 | `docs/DESIGN.md`: tokens (both themes), node anatomy, interaction rules, animation timings, final keyboard map, every context-menu item, component list for Phase 1 issues | Fable (structure + review), Sonnet (fill from mockups) | `docs/DESIGN.md` | ☑ |
| 0.12 | Checkpoint (a): Jorge reviews `DESIGN.md` (Appendix A has the review script), says "go" | Jorge | — | ☑ "go" 2026-09-28; 36 decisions accepted (`docs/DECISIONS.md`) |

Deviation from PRD §4.1: `DESIGN.md` lives at `docs/DESIGN.md` (kickoff prompt) rather than `mockups/DESIGN.md`.

## Decisions needed from Jorge

Resolved 2026-09-19: PRD §3 C3 note and C4 wording (approved by Jorge, applied).

Resolved 2026-09-28: D-32 (A8 timeout) and D-33 (Data tab scope) accepted; PRD §7.2 A8, §9.3 and §16 edited.


- **Store `read` mode.** The kickoff message says the PRD was updated with a `read` mode; the committed PRD
  (§7.2 A6) has only `insert | upsert`. Proceeding with the committed text. Send the updated A6 text and I will
  apply it and adjust the sample data / mockup 02 schema.

## Phase 1 — slice 1: skeleton + CI (checkpoint (b))

Started 2026-09-28. Toolchain recorded at start: **Xcode 26.4 (17E192)**, **Swift 6.3** (swiftlang-6.3.0.123.5),
macOS 26.5.1 (25F80), SwiftLint 0.65.1, SwiftFormat 0.63.0, XcodeGen 2.46.0, GRDB.swift 7.11.1, gh 2.87.3.
Signing: one "Apple Development" identity on this Mac (team `<old team id>`); one Apple ID registered in Xcode.
The repository has **no git remote yet** — CI and labels are verified locally until Jorge creates the GitHub repo.

Architecture fixed by the orchestrator before delegation (details in ADR 0016–0021):

```
FlowEngine   ← (nothing; Foundation only)          JSONValue, model, template, runner, scheduler
FlowFormat   ← FlowEngine                            .flow.json schema, codecs, validation
FlowStore    ← FlowEngine, GRDB                      SQLite, migrations, user tables
DeviceKit    ← FlowEngine                            targets: DeviceKit (pure) · HomeKitAdapter (only HomeKit importer,
                                                     every file in #if canImport(HomeKit)) · SimulatedBackend (pure)
FlowUI       ← FlowEngine, FlowFormat, FlowStore, DeviceKit, SimulatedBackend
App          ← FlowUI, HomeKitAdapter               Catalyst composition root; macOSBridge AppKit bundle loaded at runtime
```
Swift tools 6.0, language mode 6, strict concurrency everywhere; platforms macOS 15 / iOS 18 / Mac Catalyst 18;
Swift Testing for tests; Xcode project generated from `App/project.yml` by XcodeGen (the `.xcodeproj` is gitignored).

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 1.0 | Package skeleton: five manifests, dependency graph, Swift 6 mode, `JSONValue` + tests, `.swiftlint.yml`, `.swiftformat` | Fable | main | `Packages/*`, root lint configs | ☑ 2026-09-28 (`d5778ea`) |
| 1.1 | FlowEngine model: `Slug`, `ActionType`/`ActionCategory`/`Port`, `Point`, `OnErrorPolicy`, `Action`, `Edge`, `Flow`, graph queries (ancestors, topological order, cycles), delete-with-reconnect, slug rename, `Flow.validate()`; tests incl. the 10-step sample Flow in Swift | Opus | `p1/flowengine-model` | `Packages/FlowEngine/**` | ☑ merged 2026-09-28; 66 tests |
| 1.2 | FlowStore: GRDB spike; `AppDatabase` (WAL, §9.4 path, in-memory for tests); migration v1 = PRD §9.1 tables; user tables with generated columns (§9.3, D-33 promote-to-column); schema-dump regression fixture; spike answers for ADR 0014 | Opus | `p1/flowstore-grdb` | `Packages/FlowStore/**` | ☑ merged 2026-09-28; 39 tests |
| 1.3 | App: `App/project.yml` (XcodeGen) → Catalyst target with `.mac` idiom, HomeKit entitlement, `macOSBridge` AppKit bundle stub loaded at runtime, `Local.xcconfig.example`, `scripts/bootstrap.sh`, `scripts/build-app.sh`; README "Build & run in 5 minutes" + status | Opus | `p1/app-catalyst` | `App/**`, `scripts/bootstrap.sh`, `scripts/build-app.sh`, `README.md`, `.gitignore` | ☑ merged 2026-09-28; unsigned build green; **dev-signed build blocked** (see open items) |
| 1.4 | CI on `macos-26`: `swift build`/`swift test` per package, `xcodebuild` unsigned for the app, SwiftLint/SwiftFormat, `scripts/lint-mockups.py`, `scripts/check-imports.sh` (HomeKit-import + purity rule); issue/PR templates; `labels.yml` + sync workflow; `scripts/seed-component-issues.sh` from DESIGN §12; CONTRIBUTING for Phase 1 | Sonnet | `p1/ci-lint` | `.github/**`, `scripts/check-imports.sh`, `scripts/seed-component-issues.sh`, `CONTRIBUTING.md` | ☑ merged 2026-09-28 (CI unproven until a remote exists) |
| 1.5 | ADRs 0016 layering + HomeKit-import rule · 0017 actor concurrency · 0018 sandbox readiness · 0019 Keychain-only secrets · 0020 Webhook in MVP, loopback default · 0021 build tooling (XcodeGen, toolchain floors, Swift Testing); ADR index | Sonnet | `p1/adr-0016-0021` | `docs/adr/0016…0021`, `docs/adr/README.md` | ☑ merged 2026-09-28 |
| 1.6 | Fixtures: `Fixtures/sample-flow.flow.json` (10-step Flow, symbolic device/credential refs), `Fixtures/devices.json` (14 devices), `scripts/flow-fixtures.py gen|check`, `Fixtures/perf-500x800.flow.json`; JSON Schema `flow.v1.schema.json` | Sonnet | `p1/fixtures` | `Fixtures/**`, `scripts/flow-fixtures.py`, `Packages/FlowFormat/Sources/FlowFormat/Schema/**` | ☑ merged 2026-09-28 |
| 1.7 | DeviceKit: `DeviceID`, `Capability` (+ value kinds, D-31 writable set), `Device`, `DeviceEvent`, `DeviceBackend` (PRD §12 verbatim), `DeviceError` codes, `DeviceHub` actor, HAP type table, guarded `HomeKitAdapter` stub, fixture-driven `SimulatedBackend`; tests | Sonnet | `p1/devicekit` | `Packages/DeviceKit/**` | ☑ merged 2026-09-28; 35 tests |
| 1.8 | FlowUI: `DesignTokens` mirroring DESIGN §2 + `Colors.xcassets` (light/dark), Reduce-Motion-aware animation helpers, placeholder `RootView` token gallery; tests | Sonnet | `p1/flowui-tokens` | `Packages/FlowUI/**` | ☑ merged 2026-09-28; 12 tests |
| 1.9 | FlowFormat: `FlowDocument` codec for the schema, import → model / export → document mapping with symbolic device refs, structural validation, fixture round-trip tests | Sonnet | `p1/flowformat` | `Packages/FlowFormat/**` (except `Schema/`) | ☑ merged 2026-09-28; 25 tests |
| 1.10 | ADR 0014 decided from the 1.2 spike | Fable | main | `docs/adr/0014-sqlite-library.md`, ADR index | ☑ 2026-09-28: GRDB.swift 7.11.1 accepted |
| 1.11 | Review every branch, merge `--no-ff`, run the CI steps locally, follow README "Build & run" end to end, wire `RootView` into the app, CHANGELOG | Fable | main | — | ☑ 2026-09-28: 177 tests green across five packages; every CI lint step passes locally; README followed from a fresh clone (bootstrap → unsigned build → `swift test`) |
| 1.12 | Checkpoint (b): report (TL;DR · shipped · blocked · decisions) and wait for Jorge | Fable | — | — | ⏸ report delivered 2026-09-28; waiting for Jorge |

### Slices after (b) (outline; detailed rows are written when each slice starts)

2. ADR 0015 canvas rendering after the perf prototype against `Fixtures/perf-500x800.flow.json` — checkpoint (c). Template parser (100% coverage) lands here.
3. FlowEngine runner + scheduler; typed per-action configs; FlowStore records + queries; FlowFormat template validation.
4. HomeKitAdapter — checkpoint (d) before the first real write. Spike (1 day): `HMAccessorySetupManager` on Catalyst 26/27 (PRD §3 C3).
5. Actions: Condition, Transform, Delay, Send to Flow, Store, HTTP, Webhook (ADR 0020), Notify.
6. Canvas UI port from the mockups; inspector; autocomplete; runs drawer; devices; data view.
7. Export/import + mapping sheet; launch at login; menu-bar mode (macOSBridge); diagnostics export.
8. Dogfood 2 weeks; marketing page.

### Open items surfaced in slice 1 (for the checkpoint (b) report)

- ~~Ports~~ Resolved 2026-09-30 (Jorge): fixed defaults — 8642 Webhook, 8643 reserved for MCP; PRD §5.4 and ADRs 0018/0020 edited.
- PRD §10 has no field for the Flow-return marker (D-06) or per-action `enabled`; the schema adds optional `flow.return_action` and `actions[].enabled` (default true). Confirm.
- Imported Flows start **disabled** (`FlowImporter`), so nothing fires before the user reviews the mapping and the canvas. PRD §10 is silent; confirm.
- Mockup Flow slugs use hyphens (`evening-motion-lights`); the action-slug grammar is `[a-z][a-z0-9_]*`. The fixtures use one grammar for both (`evening_motion_lights`). Confirm (proposed D-37).
- `on_error` defaults chosen by the orchestrator (PRD §7 is silent): absent/unknown → `stop`; `retry` without a count → 3 attempts, `exponential` backoff. Confirm.
- ~~Deployment floors~~ Resolved 2026-09-30 (Jorge): macOS 26 / iOS 26 / Catalyst 26; manifests, project.yml and ADR 0021 updated.
- ADR orchestrator choices (0019 keychain class + metadata, 0020 body cap, 0014, 0016–0018, 0021): accepted by Jorge 2026-09-30 ("only surface the ones you're not sure about").
- FlowStore follow-ups (not blockers): `datetime` and `text` columns both declare `TEXT`, so a promoted timestamp reads back as text — a `user_table_columns` metadata table lands with the Data tab (slice 6); `credentials` metadata (kind, created, last used) lands as migration v002 with the Credentials view (ADR 0019); Store `upsert` with `key_fields` needs a UNIQUE index over generated columns and arrives with the Store action.
- **Signing, corrected 2026-09-30.** `<old team id>` is the certificate's own id, not a team; the certificate's OU (the real Team ID) is `<team id>`, the free Personal Team of the one Apple ID in Xcode. There is no paid team on this Mac. A free team cannot carry the HomeKit entitlement on Catalyst, so: `scripts/build-app.sh --without-homekit --open` runs the app today (no HomeKit); the HomeKit-entitled build needs a paid membership on that Apple ID before slice 4 (checkpoint (d)). `scripts/bootstrap.sh` now reads the Team ID from the certificate OU.
- PRD §3 C2 and ADR 0011 say a free account works with 7-day re-signing; on Xcode 26.4 a free Personal Team is refused the HomeKit entitlement for the Catalyst target. README states the observed behaviour; PRD/ADR 0011 need a one-line correction if Jorge confirms.
- No GitHub remote: CI, label sync and component issues are verified locally only. Need the repo (org/name, visibility) to go green for real.

## Checkpoint (a) review log

| Mockup | Feedback (Jorge) | Disposition |
|---|---|---|
| 01 | Feel: "great", no issues | — |
| 01 | Rail click stacks new nodes on the same spot | Fixed 2026-09-24 (cascade to free spot) |
| 01 | Condition rules need a richer editor | Deferred to the 02 review |
| 01 | Frames/notes cut from MVP | Awaiting accept/reject |
| 02 | Inspector column too narrow vs. the preview pane | Fixed 2026-09-24 (520/320, preview collapsible); app default `inspector.w` raised to 380 |
| 02 | Test result "succeed" panel far too big and green | Fixed 2026-09-24 (compact status row + plain JSON) |
| 02 | Rule `false == true` reported true | Fixed 2026-09-24: verdicts were computed once at render and never refreshed on edit; rule literals now typed per PRD §8 |
| 02 | Most keyboard shortcuts didn't work (Safari Tab behavior) | Fixed 2026-09-24 (page-owned Tab order, ⌃ fallbacks) |
| 02 | Where are credentials / API keys managed? | Exists: Settings › Credentials in mockup 04 (PRD §5.5, Keychain); `{{ credentials.name }}` picker in 02 |
| 02 | "How is the inspector opened?" | Answered; added to DESIGN.md §8 |
| 02 | Footer "Run · Test this action · uses the last input event" is cluttered; one button | Fixed 2026-09-26 |
| 02 | Test result area should be taller/resizable with Copy JSON | Fixed 2026-09-26; rule added to DESIGN.md §8 |
| 02 | Test does not use the edited configuration | Fixed 2026-09-26: Transform/Condition computed, Store/Send/Notify show rendered payloads, network/device simulated |
| 02 | Pane widths should be resizable with min/max | Fixed 2026-09-26; app-wide pane limits added to DESIGN.md §2.2 |
| 03 | Event-pane tabs and expand/collapse buttons look like browser buttons | Fixed 2026-09-27 (button chrome stripped; shared-controls rules added to DESIGN.md §2.5) |
| 03 | "Copy JSON" everywhere JSON is shown | Applied 2026-09-27 to 02 sample event, 03 event pane, 04 data rows; rule in DESIGN.md §2.5 |
| 03 | Drag-to-resize must look and behave the same everywhere | Jorge picked 03's drawer handle as the reference; 02's divider and result grip aligned to it 2026-09-27; rule in DESIGN.md §2.5. 01/04 handles: align in Phase 1 (mockups untouched) |
| 03 | Otherwise "great, nicely done" | — |
| 04 | Data tab: overview as a table; grid for data engineers (filter, sort, columns, query); better breadcrumbs; way to add tables | Spec in DESIGN.md §10 (D-33, proposed PRD §9.3 change); mockup rebuilt and merged 2026-09-27 |
| 04 | Known inconsistency: 04's segmented controls use an accent fill; 02/03 use `accentSoft` (DESIGN.md §2.5 rule) | Left in the mockups; the Phase 1 `FieldControls`/`DesignTokens` components enforce §2.5 |
| 04 | SQL autocomplete in query mode (tables, columns, operators, keywords) | Folded into D-33; mockup merged 2026-09-28; app LOE ≈ 2–3 days on top of query mode |
| 04 | Settings entry should be a sidebar row at the bottom, not a toolbar gear | D-34; fixed 2026-09-28 |
| 04 | Settings toggles look like browser toggles | Fixed 2026-09-28: platform button chrome stripped from every custom control (39/39 buttons verified) |
| 04 | Credentials should be surfaced as a section below Data | D-35; fixed 2026-09-28 |
| 04 | "How do you add a device?" | Answered (Apple Home pairs; auto-sync); D-36 "Add device…" explainer sheet added 2026-09-28 |
| 04 | Devices view "looks good" | — |
| 04 | Credential kinds: rename "Custom header" to "Custom" (any secret value) | Done 2026-09-28 |
| 04 | "Explain the add-column functionality in New table" | Explained; sheet note and DESIGN.md §10 now state the generated-column model |
| 04 | First-launch demos (HomeKit permission + recovery, sleep warning) | "good" 2026-09-28 |
| 04 | "Promote to column" on JSON keys | Accepted 2026-09-28; folded into D-33 and DESIGN.md §10 |
| all | Four mockups reviewed end to end | Checkpoint (a) awaiting "go" |

