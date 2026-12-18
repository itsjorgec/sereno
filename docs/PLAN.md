# Sereno — Build plan

> This file is the maintainer's working log. It is kept with coding agents (Claude) that plan, build and review slices
> under the rules in "Working rules". It is dated and long, and it is not a roadmap a reader is expected to follow. To
> learn what the app is, read `README.md`; for why it is built this way, read `docs/PRD.md` and `docs/adr/`; the
> "Start here" paragraph below gives the current state.

> **Start here.** Phase 0 is complete; checkpoint (a) passed 2026-09-28 ("go"). Phase 1 slice 1 is merged and
> checkpoint (b) passed 2026-09-30 ("go for slice 2"); slice 2 merged and checkpoint (c) passed the same
> day ("go"). Slices 3 and 4 merged and checkpoint (d) passed 2026-09-30 (first real write verified). Slice 5
> merged the same day with an end-to-end run on Jorge's Home. Slice 6 (the UI) merged 2026-10-01 after three hands-on
> rounds (this file, "Phase 1 — slice 6"; ADR 0027; ADR 0015 follow-up). **Slice 7b (polish) merged 2026-10-02**, hands-on items 1–6 passed 2026-10-29 (this file, "Phase 1 — slice 7b"; D-43 to D-47). **Slice 7c (hands-on fixes) merged 2026-10-29 and closed 2026-10-30** (this file, "Phase 1 — slice 7c"; D-43 to D-56 Accepted; leftovers in slice 7d). **Slice 8a (device event log) merged 2026-10-30, closed 2026-10-31** (this file, "Phase 1 — slice 8a"; ADR 0030; D-57 to D-61 Accepted; D-62 Proposed). **Slice 7d (hands-on fixes II) merged 2026-10-30, closed 2026-10-31** (this file, "Phase 1 — slice 7d"; D-58 to D-61 Accepted; open items below it). **Slice 7 merged 2026-10-02** (this file,
> "Phase 1 — slice 7"; ADR 0028 host services / always-on, ADR 0029 import + backup + diagnostics documents; D-39 to
> D-42 accepted after Jorge's hands-on pass; 1 513 tests).
> **Slice 8 (dashboards and the humidity dogfood) was designed 2026-10-31** (this file, "Phase 1 — slice 8";
> ADR 0031, ADR 0032; D-63 to D-70 proposed). **Slice 8 wave 1 code merged 2026-10-31, integration and hands-on
> pending.** **Next: slice 8 wave 2 (8.13 to 8.19, then the 8.20 docs close) and slice 8b (ADR 0033, accepted
> 2026-11-05, built; 8b.2 and 8b.6 open); main is `0079dc0`.** **Capability set v2 designed 2026-11-06 (ADR 0034 accepted, D-109 to D-113; this file, "Capability set v2"; code waves CS.1 to CS.4 merged or on `p1/caps-docs`; CS.5 review and CS.6 hardware open).**
> Read this file, then `docs/DESIGN.md` and `docs/DECISIONS.md`; the "Working
> rules" section below is binding. Assumption unless Jorge says otherwise: paid Apple developer account (PRD §18 Q3).
> Review tooling: `scripts/lint-mockups.py`, `scripts/screenshot-mockup.sh` (headless Microsoft Edge; Chrome is
> not installed). Subagents work in git worktrees under `.claude/worktrees/` on `p1/<task>` branches, merged into
> `main` with `--no-ff` after the orchestrator's review.
> **2026-11-14 (docs-audit):** main is `fd32730` (slice 8 wave 2: 8.13, 8.15, 8.16, 8.21, 8.22 and 8.24 done; 8.14
> and 8.17 to 8.20 ⏸; ADR 0035 OAuth Proposed, OA.1 onward not started; ADR 0036 and D-119 to D-122 merged). Fresh
> `swift test` per package: FlowEngine 386, FlowFormat 116, FlowStore 300, DeviceKit 247, FlowServices 250, FlowUI
> 1,882 (3,181 in all). Agent guides: every `CLAUDE.md` is listed in `docs/CLAUDE.md` "Agent guides"; FlowUI has
> sub-maps for Dashboards, Controls, Data, Devices and Inspector.
> **2026-11-15: ADR 0037 custom capability aliases Proposed with D-130 to D-132** (this file, "Custom capability
> aliases"; mockup 08); code (CA.1 to CA.6) starts on the owner's go.
> **2026-11-15: ADR 0038 Touch ID confirmation Proposed with D-133** (this file, "Touch ID confirmation"); the owner
> asked for it, so TI.1 starts at once.
> **2026-11-16: `held_for` on the Device Event trigger built (TO.1, D-136 Proposed; this file, "Trigger options").**
> **2026-11-16: inspector redesign built (I.1, I.2; D-137, D-138 Proposed; this file, "Inspector redesign").**
> **2026-11-17: MCP server designed (ADR 0039 Proposed, D-139; this file, "MCP server").**
> **2026-11-30: approvals (ADR 0040 Accepted 2026-11-29, D-142 to D-148 Proposed) built except the Flow-side UI; this file, "Approvals (ADR 0040)"; owner review list in `docs/plans/2026-11-30-approvals-build-log.md`.**
> **2026-12-06: owner acceptances recorded** (Jorge, 2026-12-06: "Approve ADR stuff. accept proposed designs; accept
> UI rules."). ADRs 0035 to 0039 are Accepted (0035 OAuth is approved to build and not built yet; its own PRD
> sentences land with OA.4); every Proposed row in `docs/DECISIONS.md` (52 rows, D-62 to D-162) is Accepted; the PRD
> carries ADR 0040's nine sentences (two had been overtaken by ADR 0042's wording), ADR 0041's five, ADR 0039's
> transport and ports, and §18 Q1, Q2, Q3 and Q5 as resolved. The "Proposed" and "awaiting the owner" notes above
> and in the blocks below are history. Still open and not part of this: the threshold button, the Flows ▾ chooser
> and the PRD §11.1 wireframe, the SPI sleep read, the D-101 state-keeping part, and the other items in each block.
> **2026-12-06: Docs and onboarding is the current work** (ADR 0043 Accepted with D-171 to D-176, the owner's answers
> of 2026-12-06; its PRD sentences are applied). The in-app documentation is **Docs**, a section of the main
> window's sidebar (not a window), opened by Help › Sereno Help and ⌘?. The plan and its chunk tables are
> `docs/plans/2026-11-28-onboarding-and-guided-tutorials.md` "Project Management". **Built and merged: Wave 1** (1a DocsKit,
> bundling and drift tests; 1b the first pages, 23 in all; 1c mockup 12; 1d the Docs section, Learn more and the MCP
> `list_docs` / `read_doc` tools; main e7b2d85). **Next:** the owner's hands-on pass of Docs; then Wave 2 (examples R,
> Docs close J1, hands-on K1). **Waiting:** the tutorial waves T1 to T4 wait on a Practice Home ADR (a simulated home
> on `SimulatedBackend`, owner's answer to questions 2 and 6), not written yet; its open questions are in the plan's
> "Practice Home". **Open owner items:** accept D-177 and D-178; `.source` links (D-176 says GitHub links, the code
> draws plain text "(in Sereno's source)"): keep plain text or switch to GitHub links; the Help menu item's name; the
> PRD §6 "Template" definition; Learn more is not yet wired in Settings panes and run-error lines.
> **2026-12-06: MCP dashboards and capability aliases built on `p1/mcp-dashboards-aliases`** (ADR 0044 Accepted,
> amends ADR 0039 §4; the owner's request of 2026-12-06). Six tools (nineteen in all), migration v015
> (`dashboards.mcp_saved_at`), skill §11 rules 11 and 12, `docs/guides/security.md`. **Open owner items** (ADR 0044
> "Questions for the owner", recommended answers applied): a "Saved by assistant" marker in the Flows and Dashboards
> lists (none built; Flows carry no marker today), whether a time-range change should hand a dashboard back to the
> user (applied: yes), refusing every change to a Writable alias (applied), the 100-panel cap (applied), no
> `get_settings` (applied). An open Dashboards list does not refresh when an assistant saves; it shows the new
> dashboard the next time it loads.
> **2026-12-08: iPhone companion proposed** (ADR 0045 Proposed; the owner's decisions of 2026-12-08: an iPhone app,
> reached through iCloud). A read-only phone app and small widgets (the only route onto HomeView) read signed,
> end-to-end-encrypted snapshots that the Mac publishes, opt-in, to the user's CloudKit private database. Waves and
> spikes: `docs/plans/2026-12-08-iphone-companion.md`. **Waiting:** Jorge accepts the ADR, answers its seven open
> questions and approves its eleven PRD, README and CLAUDE.md sentences; no code before that.
> **2026-12-14: webhook test listener proposed** (ADR 0046 Proposed, D-180 Proposed, `mockups/13-webhook-listen.html`;
> the owner's request of 2026-12-14, wiring UniFi alarm webhooks). Listen on the Webhook trigger's inspector captures
> requests to its path for ten minutes, in memory, with Sereno's answer and the true reason; nothing runs on a
> disabled Flow. **Waiting:** Jorge accepts the ADR and D-180, answers its six open questions and approves its one PRD
> sentence (§7.1 T3); no code before that.
> **2026-12-15: webhook test listener accepted; show-once webhook secrets proposed.** ADR 0046 Accepted with the
> owner's six answers (Resolved 2026-12-15) and a new §10, the webhook response standard (RFC 9457 problem bodies,
> status codes unchanged; amends ADR 0020); D-180 Accepted; PRD §7.1 T3 carries the test-listener and responses
> bullets. ADR 0047 (Proposed) and D-181 (Proposed): a generated webhook secret is shown once with Copy, "Rotate
> secret" makes a new one, no reveal (amends ADR 0019). **Next:** the ADR 0046 build (listener, then the response
> standard). **Waiting:** Jorge accepts ADR 0047 and D-181; no ADR 0047 code before that.
> **2026-12-17: webhook secrets, copy never reveal (ADR 0047 Accepted, D-181 Accepted, owner).** The show-once design
> was replaced before any code: a generated secret's Secret row shows `•••••••` with Copy and Rotate, Touch ID on every
> press, local-only clipboard for 2 minutes; rotation re-arms the test listener. Built on `p1/webhook-secret-copy`
> (FlowServices `AppRuntime+WebhookSecretCopy`, FlowUI `WebhookSecretModel` / `WebhookSecretRow` / `SecretClipboard`);
> the listener's secret help line now spans the section's width. **Waiting:** Jorge's hands-on pass.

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
- App name: **Sereno** (Jorge, 2026-09-30); bundle id stem `sereno`, format id `sereno.flow`, header `X-Sereno-Secret`.
- 2026-10-29 (Jorge): the orchestrator (Fable) makes no file changes itself, not even one-line docs edits; every code
  and docs change is done by an Opus or Sonnet agent in a worktree (or on main for docs-only edits when nothing else is
  in flight). The orchestrator plans, reviews diffs, merges `--no-ff`, runs CI and reports. Git operations (merge,
  swiftformat on main, worktree add/remove) stay with the orchestrator.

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

- 2026-10-31: hands-on pass on 7d/8a passed; D-57–D-61 Accepted. Follow-ups merged: D-62 chip picker, Esc fix.
  Pending owner decisions: slice 8 dogfood defaults, SPI sleep read keep/drop, dashboards (ADR 0031 proposed),
  event-driven Data-tab refresh.
- 2026-10-30: **device event log proposed.** Jorge proposed storing every HomeKit event by default. ADR 0030 and D-57 are drafted as Proposed. **Resolved 2026-10-30:** defaults on / 30 days / 512 MB (no per-device opt-out in v1), ADR 0030 Accepted; Jorge: run slice 8a now, before the dogfood.
- 2026-10-29 (slice 7c): **marketing page deferred** — Jorge: not until the app feels ready to publish and has been tested with real use cases from his household; the dogfood slices gate it (slice 9 waits). **Agent guidance files**: `CLAUDE.md` at the root and in every package, the App and `scripts/`/`docs/`, so another person's agent can lazy-load how things work and how to extend them (7c.6). Hands-on items 1–6 of 7b passed; 7c pass pending.
- 2026-10-02 (slice 7 close): hands-on pass passed; D-39–D-42 Accepted. **Still needed: the dogfood pipeline description** (sensor and how it reports, what the existing pipeline does, what lands in the cloud drive and how often, retention/alerting, dedup/backfill) so slice 8 can be designed; GitHub remote stays deferred to the end of Phase 1.
- 2026-10-01 (slice 6 close): **go for slice 7**; **GitHub remote deferred to the end of Phase 1** ("not sure where I want it to live yet" — CI stays local until then; ask again before the marketing page); zoom tuning (wheel 0.0011, pinch damping 0.35) and edge ⌫/⌘Z accepted ("good enough for now"); slice-8 dogfood planning may begin now (needs the pipeline description).


Resolved 2026-09-19: PRD §3 C3 note and C4 wording (approved by Jorge, applied).

Resolved 2026-09-28: D-32 (A8 timeout) and D-33 (Data tab scope) accepted; PRD §7.2 A8, §9.3 and §16 edited.

Resolved 2026-09-30 (checkpoint (c), "go"): ADR 0015 accepted with the marginal pan number (level-of-detail
and a re-measure are binding for slice 6); ADR 0022 `default:` replaces empty values; `map:`/`filter:` inner
scope stays element-only (an `outer.` prefix is the documented way to extend it). Alternatives and the exact
change paths are recorded in the two ADRs.


- **Store `read` mode.** The kickoff message says the PRD was updated with a `read` mode; the committed PRD
  (§7.2 A6) has only `insert | upsert`. Proceeding with the committed text. Send the updated A6 text and I will
  apply it and adjust the sample data / mockup 02 schema.

## Phase 1 — slice 1: skeleton + CI (checkpoint (b))

Started 2026-09-28. Toolchain recorded at start: **Xcode 26.4 (17E192)**, **Swift 6.3** (swiftlang-6.3.0.123.5),
macOS 26.5.1 (25F80), SwiftLint 0.65.1, SwiftFormat 0.63.0, XcodeGen 2.46.0, GRDB.swift 7.11.1, gh 2.87.3.
Signing: one "Apple Development" identity on this Mac (the owner's team); one Apple ID registered in Xcode.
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
| 1.12 | Checkpoint (b): report (TL;DR · shipped · blocked · decisions) and wait for Jorge | Fable | — | — | ☑ report delivered 2026-09-28; "go for slice 2" 2026-09-30 |

## Phase 1 — slice 2: template language + canvas perf prototype (checkpoint (c))

Started 2026-09-30. Toolchain: Xcode 26.4, Swift 6.3, XcodeGen 2.46, SwiftLint 0.65.1, SwiftFormat 0.63.0; macOS
27.0.1 on an Apple M2 Pro (16 GB) with the built-in 120 Hz Liquid Retina XDR display — the machine every
measurement below is taken on. The paid team signs; `scripts/build-app.sh --open` produces the signed app.

Design fixed by the orchestrator before delegation:

- **Template language** — ADR 0022 is the spec: grammar and precedence (filters bind tighter than operators),
  Liquid truthiness (`null`/`false` only), D-17 comparisons, `null` passthrough in filters, `map:`/`filter:` scope
  = the element (`item`), `TemplateError` with UTF-16 `SourceRange`, and the edit-time API (`references`,
  `validate` with `TemplateScope`, `renaming`). Lives in `Packages/FlowEngine/Sources/FlowEngine/Template/`,
  100% line coverage gated in CI.
- **Canvas prototype** — both ADR 0015 candidates render the same `CanvasScene` (geometry from DESIGN §3/§4: 280 pt
  nodes, min 56 pt, bezier edges with `clamp(|dy|/2, 40, 120)` tangents) behind one `CanvasRenderer` protocol
  (`viewport`, `hitTest`, `setSelection`, `moveNode`) and are driven by one harness that records
  `CanvasPerfReport` JSON (first paint at 100 and 500 nodes, pan/zoom frame times at 120 Hz, 10 000 hit-tests,
  a node drag). `Packages/FlowUI/Sources/FlowUI/Canvas/` — scene and metrics are pure CoreGraphics (tested by
  `swift test`); renderers and harness are `#if canImport(UIKit)` (Catalyst only). The app runs the harness
  when launched with `--perf-canvas <renderer>`; `scripts/perf-canvas.sh` builds, runs both, and writes the JSON
  under `docs/research/`.

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 2.0 | Slice-2 plan; ADR 0022 (template grammar + semantics + edit-time API); canvas contract (`CanvasScene`, `CanvasGeometry`, `CanvasRenderer`, `CanvasPerfReport`, stub `LayerTreeRenderer`/`DrawnLayerRenderer`) + scene tests | Fable | main | `docs/PLAN.md`, `docs/adr/0022…`, `Packages/FlowUI/Sources/FlowUI/Canvas/**`, `Packages/FlowUI/Tests/FlowUITests/Canvas*` | ☑ 2026-09-30 (`3b80985`); 8 tests |
| 2.1 | FlowEngine/Template: lexer, parser, AST, evaluator, all 22 filters, `TemplateError`, `Template.parse/render/renderValue/references/validate/renaming`; Swift Testing suite at 100% line coverage of `Template/` | Opus | `p1/template-engine` | `Packages/FlowEngine/Sources/FlowEngine/Template/**`, `Packages/FlowEngine/Tests/FlowEngineTests/Template/**` | ☑ merged 2026-09-30; 47 tests (113 in FlowEngine); every Template/ file at 100.00% lines; adds a 128-deep AST cap |
| 2.2 | Coverage gate: `scripts/coverage-gate.sh` (`swift test --enable-code-coverage` + `llvm-cov export`, 100% lines for every file under a given directory, readable report), CI step in the `packages` job for FlowEngine, CONTRIBUTING note | Sonnet | `p1/coverage-gate` | `scripts/coverage-gate.sh`, `.github/workflows/ci.yml`, `CONTRIBUTING.md` | ☑ merged 2026-09-30 |
| 2.3 | Integration (after 2.1): `Flow.validate()` template issues (`FlowIssue` codes `templateSyntax`/`unresolvedReference`/`offPathReference`, field path + range), `Flow.renamingAction` via `Template.renaming` (scanner deleted), `FlowImporter` rejects on errors only, fixture round-trip still clean; tests | Opus | `p1/template-validation` | `Packages/FlowEngine/Sources/FlowEngine/Model/Flow+Validation.swift`, `Flow+Editing.swift`, `FlowIssue.swift`, `Packages/FlowFormat/Sources/FlowFormat/FlowImporter.swift`, `FlowValidator.swift`, tests | ☑ merged 2026-09-30; 9 + 3 tests; the sample fixture's one off-path reference is deliberate (grey pill demo) and is its expected result |
| 2.4 | `docs/TEMPLATE.md` user-facing language reference (grammar, filters with signatures and examples, semantics, error codes) written from ADR 0022 and the merged code; README pointer | Sonnet | `p1/template-docs` | `docs/TEMPLATE.md`, `README.md` | ☑ merged 2026-09-30; 417 lines, ~150 examples run through the engine |
| 2.5 | Canvas prototype A — `LayerTreeRenderer`: `CALayer` per node (stripe, icon tile, name, subtitle, badge, ports), edges as `CAShapeLayer`s, container-transform pan/zoom, contentsScale re-rasterisation on zoom end, hit-test via `CanvasSpatialIndex` (and `CALayer.hitTest` for comparison), dirty-node moves | Opus | `p1/canvas-layers` | `Packages/FlowUI/Sources/FlowUI/Canvas/Prototype/LayerTreeRenderer.swift` (+ helpers in `Prototype/LayerTree/`) | ☑ merged 2026-09-30; ~1,285 lines; per-edge shape layers + spatial-index hit-test ship as defaults; VoiceOver elements |
| 2.6 | Canvas prototype B — `DrawnLayerRenderer`: one `CALayer` drawn with Core Graphics (culled to the visible rect, per-node image cache at the current scale, cached edge paths), hit-test via `CanvasSpatialIndex`, dirty-region redraw on node move | Opus | `p1/canvas-drawn` | `Packages/FlowUI/Sources/FlowUI/Canvas/Prototype/DrawnLayerRenderer.swift` (+ helpers in `Prototype/Drawn/`) | ☑ merged 2026-09-30; ~1,540 lines; async drawing + vector nodes + batched edges ship as defaults; synchronous CG rasterisation measured 25–140 ms/frame |
| 2.7 | Perf harness: `CanvasHarnessView` (container with scroll/pinch/⌘-wheel gestures over any renderer), scripted driver (`CADisplayLink` at 120 Hz: 5 s pan, 5 s zoom, 10 000 hit-tests, node drag, first paint at 100 and 500 nodes) writing `CanvasPerfReport` JSON; app `--perf-canvas <renderer>` launch path and a "Canvas prototype" entry in `RootView`; `scripts/perf-canvas.sh` | Sonnet | `p1/canvas-harness` | `Packages/FlowUI/Sources/FlowUI/Canvas/Harness/**`, `App/Sereno/SerenoApp.swift`, `App/Sereno/ContentView.swift`, `Packages/FlowUI/Sources/FlowUI/RootView.swift`, `scripts/perf-canvas.sh` | ☑ merged 2026-09-30; 8 tests; first paint excludes a two-frame window warm-up; dropped frame = > 1.5× vsync budget |
| 2.8 | Measure both renderers on this Mac (three runs each); `docs/research/2026-09-30-canvas-rendering-prototype.md` with the tables, the JSON reports, and the qualitative notes (live-run animation fit, VoiceOver fit, code size) | Fable runs; Sonnet writes | `p1/canvas-research` | `docs/research/2026-09-30-canvas-rendering-prototype.md`, `docs/research/canvas-perf/*.json` | ☑ merged 2026-09-30; 150-line note, tables generated from the six JSON reports |
| 2.9 | ADR 0015 decided from 2.8; losing prototype deleted; winner stays as the seed of components 1–3 (slice 6); ADR index | Fable | main | `docs/adr/0015-canvas-rendering-strategy.md`, `docs/adr/README.md`, `Packages/FlowUI/Sources/FlowUI/Canvas/Prototype/**` | ☑ 2026-09-30: `CALayer` per node accepted (zoom: 116 fps vs ≈72 fps); drawn prototype deleted |
| 2.10 | Security review of the template engine (recursion bounds, no I/O, error messages never echo context values, `parse_json`/`format_date` inputs); final review of every branch; merge `--no-ff`; `swiftformat` on main after each merge; CI steps run locally; CHANGELOG | Fable | main | — | ☑ 2026-09-30: 253 tests green across five packages; coverage gate 100%; every CI lint step passes locally; unsigned Catalyst build green |
| 2.11 | Checkpoint (c): report (TL;DR · shipped · blocked · decisions) and wait for Jorge | Fable | — | — | ☑ report delivered 2026-09-30; "go" 2026-09-30 |

Dependencies: 2.3 and 2.4 start when 2.1 merges; 2.8 when 2.5–2.7 merge; 2.9 after 2.8. Everything else runs in
parallel from the start. No two tasks own a file.

## Phase 1 — slice 3: runner, scheduler, typed configs, run records

Started 2026-09-30 after checkpoint (c). No checkpoint inside this slice; (d) comes with the first HomeKit
write in slice 4. Design fixed by the orchestrator before delegation: ADR 0023 (event-tree runs, no joins —
Jorge 2026-09-30; injected executors; opaque `$credential:` placeholders; error/retry/timeout rules;
`RunStore`) and ADR 0024 (five-field cron, NOAA solar with coordinates from settings — Jorge 2026-09-30;
catch-up max 1; injected clock). Contracts on main: `FlowEngine/Runtime/{Run,ActionExecution,RunStore,
ActionExecutor}.swift`, `FlowEngine/Config/ActionConfig.swift`.

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 3.0 | ADR 0023, ADR 0024, PRD §7.1 T2 location line, runtime + config contracts with tests, this table | Fable | main | `docs/adr/0023…`, `0024…`, `Packages/FlowEngine/Sources/FlowEngine/{Runtime,Config}/**` | ☑ 2026-09-30 |
| 3.1 | Typed configs for all 11 types under `Config/` (Condition rules with D-17 literal typing and the 13 operators; Transform build/extract/pick; Delay `30s/5m/2h`/seconds and `until`; Store; Send to Flow; HTTP; Notify; Device Event; Device Action; Webhook; Schedule reading ADR 0024's grammar), declared output shapes, `invalid_config` issues in `Flow.validate()`, `Duration` grammar shared with the scheduler | Opus | `p1/typed-configs` | `Packages/FlowEngine/Sources/FlowEngine/Config/**` (except `ActionConfig.swift`), `Model/Flow+Validation.swift`, `Model/FlowIssue.swift`, tests | ☑ merged 2026-09-30; 52 tests; Config/ at 100%; cron syntax, DurationLiteral and StoreConfig wired into the scheduler and Store executor by the orchestrator |
| 3.2 | Runner (after 3.1): `RunCoordinator`, `FlowRunner` actor per Flow, `RunLimiter` (8), context assembly, error/retry/timeout/cancellation per ADR 0023, executors for Condition, Transform, Delay, Send to Flow; tests over the sample Flow with fake executors and `InMemoryRunStore` | Opus | `p1/runner` | `Packages/FlowEngine/Sources/FlowEngine/Runtime/**` (new files), `Executors/**`, tests | ☑ merged 2026-09-30; 67 tests on ManualClock; Delay exempt from timeout; 512-outcome cache |
| 3.3 | `Scheduler` actor: `CronExpression` parser (100% gate), interval, daily_at, `SolarCalculator` (NOAA), time zone and DST rules, `days_of_week`, catch-up, `SchedulerClock` with `ManualClock` tests | Opus | `p1/scheduler` | `Packages/FlowEngine/Sources/FlowEngine/Schedule/**`, tests, `.github/workflows/ci.yml` (gate path) | ☑ merged 2026-09-30; 50 tests (+65 cases); cron files gated at 100%; async clock/register, lastFiredAt, 60 s tolerance accepted |
| 3.4 | FlowStore: `FlowRepository` (save/load Flows, `flow_versions` keep 50), `RunRepository: RunStore` (records, runs-drawer queries, `markInterruptedRuns`, retention 30 d / 500 MB, 256 KB truncation marker), `StoreExecutor` (insert/upsert with `key_fields` unique index), migration v002 if needed, schema fixture updated | Opus | `p1/flowstore-records` | `Packages/FlowStore/**` | ☑ merged 2026-09-30; 38 tests; v002 run tree; ActionExecution carries actionType |
| 3.5 | `JSONValue` decoder depth cap (64) with tests; `Fixtures/runner/*.flow.json` (fan-out, fan-in, condition branches, error port, retry) with `scripts/flow-fixtures.py check`; README status | Sonnet | `p1/runtime-fixtures` | `Packages/FlowEngine/Sources/FlowEngine/JSON/JSONValue.swift`, `Packages/FlowEngine/Tests/FlowEngineTests/JSONValueTests.swift`, `Fixtures/runner/**`, `Fixtures/README.md`, `README.md` | ☑ merged 2026-09-30; depth cap 64 (10 tests); 10 runner fixtures |
| 3.6 | Security review (timeouts, retry bounds, depth, truncation, placeholders never resolved outside sending executors), final review of every branch, merges `--no-ff`, CI steps locally, CHANGELOG, slice report | Fable | main | — | ☑ 2026-09-30: security review of the execution core (timeout race, bounded retries, path-only context, placeholders); 478 tests green across five packages; gate 100% (13 files); every CI step passes locally; unsigned Catalyst build green |

Dependencies: 3.2 starts when 3.1 merges; everything else runs in parallel from the start.

## Phase 1 — slice 4: HomeKitAdapter → checkpoint (d)

Started 2026-09-30 after the slice-3 report ("Go"). Jorge's Home is fully HomeKit-driven; he granted the
HomeKit permission prompt to the `--homekit-probe` seed the same day. Design: ADR 0025 (pure core in DeviceKit,
thin wrapper in HomeKitAdapter, `verified: false` on read-back mismatch, probe + C3 spike, first real write at
checkpoint (d) with Jorge present).

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 4.0 | ADR 0025; `--homekit-probe` seed (authorization + home count) in the HomeKitAdapter target; this table | Fable | main | `docs/adr/0025…`, `Packages/DeviceKit/Sources/HomeKitAdapter/HomeKitProbe.swift`, `App/Sereno/ContentView.swift` | ☑ 2026-09-30 |
| 4.1 | DeviceKit pure core: `HomeKitMapping` (complete HAP tables, value normalisation both ways, `custom(UUID)` fallback), `HomeKitSession` state machine (authorization, reload diff, backoff, subscription counts), `HomeKitHealth` snapshot; tests | Opus | `p1/homekit-core` | `Packages/DeviceKit/Sources/DeviceKit/HomeKit/**`, `HAPTypes.swift`, tests | ☑ merged 2026-09-30; 45 tests (+98 cases); HomeKit/ at 100%; `{h,s,b}` colour keys; denied → `notAuthorized` |
| 4.2 | `HomeKitAdapter` (Catalyst, after 4.1): `HMHomeManager` enumeration over all homes, notifications → `DeviceEvent`, reachability, re-subscribe on reload/wake, raw read/write, privacy-redacted logging, `healthSnapshot()`; `HomeKitProbe` grows into the full read-only console model | Opus | `p1/homekit-adapter` | `Packages/DeviceKit/Sources/HomeKitAdapter/**` | ☑ merged 2026-09-30; verified read-only on the real Home: 90 devices, 214 subscriptions, 81/9 reachable, connect 8 s; 12 tracker tests |
| 4.3 | DeviceKit pure: `DeviceEventSource` (T1 conditions, debounce, only_if_changed, reconcile-by-diff → `RunCoordinator.start`) and `DeviceActionExecutor` (A2 write + verify within 5 s, `verified` flag, `latency_ms`, error codes); tests on `SimulatedBackend` + `ManualClock` | Opus | `p1/device-trigger-action` | `Packages/DeviceKit/Sources/DeviceKit/{Triggers,Executors}/**`, tests | ☑ merged 2026-09-30; 27 tests; fixed debounce window; unknown devices accepted at registration |
| 4.4 | App probe console (after 4.2): `--homekit-probe` view listing authorization, homes, accessories, services, live values and events through `DeviceHub` + the real adapter; "Write test" button gated behind a confirmation (checkpoint (d)); the C3 `HMAccessorySetupManager` spike button; `scripts/homekit-probe.sh`; research note for the spike | Sonnet | `p1/homekit-probe` | `App/Sereno/**`, `scripts/homekit-probe.sh`, `docs/research/2026-09-30-hmaccessorysetupmanager-catalyst-spike.md` | ☑ merged 2026-09-30; read-only launch verified (67 devices after hiding informational services); write path gated by flag + typed confirmation; spike button built, result pending |
| 4.5 | Security review (no names/values in logs, denied-permission paths, write gating), final review, merges, run the read-only probe on Jorge's Home, CHANGELOG, checkpoint (d) report | Fable | main | — | ☑ 2026-09-30: security review done; 560 tests green; every CI step passes locally; **checkpoint (d) passed 16:31** — Jorge's first write (Living Room "Lamp", `on_off` → true) verified twice via HomeKit notification, latency 5.3 s; live events observed; C3 spike: helper unavailable |

Dependencies: 4.2 after 4.1; 4.4 after 4.2; 4.1 and 4.3 run in parallel from the start.

## Phase 1 — slice 5: HTTP Request, Webhook listener, Notify, app runtime

Started 2026-09-30 after checkpoint (d) (Jorge: keep the plan order). Design: ADR 0026 — a sixth package
`FlowServices` (← FlowEngine, FlowStore, DeviceKit) holding the executors that need system frameworks behind
protocol seams (`SecretStore`, `NotificationChannel`, `HTTPTransport`), the Webhook listener over
`NWListener`, the Keychain store, and `AppRuntime`, the composition of everything but HomeKit.

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 5.0 | ADR 0026; `Packages/FlowServices` skeleton with the three seams and `CredentialResolver`; FlowUI depends on it; CI matrix, lint excludes, `check-imports` rule; ADR 0016 amended; this table | Fable | main | `docs/adr/0026…`, `Packages/FlowServices/**`, `.github/workflows/ci.yml`, lint configs, `scripts/check-imports.sh` | ☑ 2026-09-30 |
| 5.1 | `HTTPRequestExecutor` + `URLSessionTransport` (redirect control, insecure TLS per request, response cap, timeout): render, resolve `$credential:` only in headers/query/string body at send time, `credential_misuse`, JSON parsing, `fail_on_status`, error codes; tests on `ScriptedTransport` and one real loopback `NWListener` | Opus | `p1/http-request` | `Packages/FlowServices/Sources/FlowServices/HTTP/**` (except `HTTPTransport.swift`), tests | ☑ merged 2026-09-30; 27 tests incl. a loopback listener; two sessions (strict/insecure), `invalid_header` injection guard, redacted URLs in errors |
| 5.2 | `WebhookServer` actor over `NWListener`: HTTP/1.1 parsing with caps, routing by path, methods, constant-time secret check via `SecretStore`, `202`/`wait` (30 s), lazy start/stop, LAN opt-in; emits T3 events to a handler; tests with `URLSession` against an ephemeral loopback port | Opus | `p1/webhook-server` | `Packages/FlowServices/Sources/FlowServices/Webhook/**`, tests | ☑ merged 2026-09-30; 33 tests on a real loopback listener; 32-connection cap added at merge; runtime reconfigure → 5.4 |
| 5.3 | `MacNotificationChannel` (UNUserNotificationCenter, authorization, `notifications_denied`) + `NotifyExecutor`; `KeychainSecretStore` (ADR 0019 item class) + FlowStore migration v003 credential metadata; tests on the recording channel and in-memory store | Sonnet | `p1/notify-secrets` | `Packages/FlowServices/Sources/FlowServices/{Notify,Secrets}/**` (except the seam files), `Packages/FlowStore/Sources/FlowStore/Migrations/V003*`, records, tests | ☑ merged 2026-09-30; 7 + 6 tests; Keychain store and Mac channel verified in-app in 5.5; webhook `secret` counted by the delete guard |
| 5.4 | `AppRuntime` (after 5.1–5.3): composition, launch sequence (`markInterruptedRuns`, load Flows, connect backends, register triggers), `apply(flow:)`, `wake()`, `RuntimeStatus`; verify tuning (`confirmed_by`, 1 s read-back); App wiring with `HomeKitAdapter` injected; diagnostics strip rows; `--run-fixture <file>` launch mode that imports a Flow and logs its runs; end-to-end `swift test` on `SimulatedBackend` | Opus | `p1/app-runtime` | `Packages/FlowServices/Sources/FlowServices/Runtime/**`, `Packages/DeviceKit/Sources/DeviceKit/Executors/DeviceActionExecutor.swift`, `App/Sereno/**`, tests | ☑ merged 2026-09-30; 12 runtime tests; `.running` before HomeKit connects; found and fixed the cancelled-run history loss; read-only real-Home launch green |
| 5.5 | Security review (send-time-only secrets, redaction, TLS, listener caps, loopback default), final review, merges, CI steps locally, CHANGELOG, README layout; end-to-end run on Jorge's Home (Lamp changed → Notify) | Fable | main | — | ☑ 2026-09-30: security sweep clean; 651 tests green across six packages; gate 100%; **end-to-end passed on Jorge's Home** — Living Room lamp toggled → Device Event → Notify shown, run `succeeded` in 9 ms (the first run timed out at 39 s waiting on the notification-permission dialog, see open items) |

Dependencies: 5.4 after 5.1–5.3; the rest in parallel from the start.

## Phase 1 — slice 6: the UI (DESIGN §12, 33 components)

Started 2026-09-30 after slice 5 (Jorge: keep the plan order). Design: ADR 0027 — `AppShellView(runtime:)`,
`EditorDocument` as the single writer of a `Flow` value (snapshot undo, autosave 1 s → `FlowRepository.save`
→ `AppRuntime.apply`), the runtime as the one seam, and `CanvasHost` (`Canvas/CanvasContract.swift`) between
the UIKit canvas and the document. Three waves; the orchestrator integrates and reviews between waves.
Location settings per Jorge (2026-09-30): time-zone prefill + manual fields + "Use my location" (CoreLocation).
Binding from ADR 0015: level-of-detail below 35% zoom and a `scripts/perf-canvas.sh --runs 3` re-measure
recorded in `docs/research/`.

Shared rules for every row: files listed are exclusive to that task; `Packages/FlowUI/Package.swift`,
`App/project.yml` and the lint configs are orchestrator-only unless a row names them; UIKit code under
`#if canImport(UIKit)`; logic that can be UIKit-free is, and is tested by `swift test` on macOS; every view
gets a `#Preview`; DESIGN tokens only (`DesignTokens`, `CanvasPalette`), never literal colours or sizes.

**Wave 1** (parallel from the start):

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 6.0 | ADR 0027; `CanvasContract.swift` (`CanvasHost`, `CanvasRunOverlay`, `CanvasOptions`, `CanvasPortRef`); `Template.filterSignatures` + public `TemplateReference`/`TemplateIssue` inits; `AppRuntime.events()` over `RuntimeEventBus`, `database`/`credentialRepository`/`secretStore`/`userTables` exposures, `NotificationChannel` authorization API + request at `start()`; this table | Fable | main | `docs/adr/0027…`, `Packages/FlowUI/Sources/FlowUI/Canvas/CanvasContract.swift`, `Packages/FlowEngine/Sources/FlowEngine/Template/{FilterSignatures,TemplateValidation}.swift`, `Packages/FlowServices/Sources/FlowServices/{Runtime/AppRuntime,Runtime/RuntimeEventBus,Notify/NotificationChannel,Notify/MacNotificationChannel}.swift` | ☑ 2026-09-30 |
| 6.1 | App shell + models: `AppModel`, `EditorDocument` (undo stack with 500 ms coalescing, `UndoManager` bridge, validation, autosave, clipboard D-09, `CanvasHost` conformance, palette/insert handling with D-10 cascade), `FlowsModel`; `AppShellView` (toolbar #12, sidebar #13 incl. Flows list/search/sort/tags/status dots/context menu, main-area switch, inspector slot, drawer slot, D-28 `ResizeHandle`, `ui.*` persistence, ⌘1/⌘2/⌘J/⌘N/⌘S/⌘R key commands), `CanvasPlaceholder` until 6.2 lands, `FirstLaunch` (#33) permission sheet + sleep banner; App `ContentView` hosts `AppShellView(runtime:)` | Opus | `p1/ui-shell` | `Packages/FlowUI/Sources/FlowUI/App/**`, `Packages/FlowUI/Sources/FlowUI/Shell/**`, `Packages/FlowUI/Sources/FlowUI/RootView.swift` (delete; move the token gallery behind `--token-gallery` if kept), `App/Sereno/ContentView.swift`, `Packages/FlowUI/Tests/FlowUITests/{App,Shell}/**` | ☑ merged 2026-09-30; 57 tests; `FlowsModel` folded into `AppModel` + `FlowListing`; at merge the orchestrator wired `runFlow`/`testAction`/`validationContext` to 6.6 and renamed the sidebar dot `FlowStatusDot` (five states vs the shared four-state `StatusDot`) |
| 6.2 | Canvas (#1–#5, #8, #10, #11 rail, #23 rendering side): promote `Canvas/Prototype/LayerTree` → `Canvas/LayerTree`; `CanvasController` + `CanvasView` against `CanvasHost`; scene diffing (`apply(flow:)` touches only changed layers); pan/zoom/fit/100% (D-03), select/⇧/marquee/⌘A, drag with 8 pt snap/⌥ bypass/alignment guides, nudge, connect drag with valid-target scaling, splice, ⌫/⇧⌫, ⌘D, ⌘L inline rename, hover/selected/disabled/drop-target/on-path/dimmed states, run overlay (`apply(runOverlay:)`, D-23 styles, live dash animation, node badge/duration/footer), context menus (DESIGN §6 node/edge/canvas/port), key commands (⇥/⇧⇥/⌘↑/⌘↓/arrows/⎋/↩), minimap, action tray rail, **level-of-detail below 35%**, VoiceOver elements (DESIGN §11); harness and `--perf-canvas` keep working; re-measure `scripts/perf-canvas.sh --runs 3` and write `docs/research/2026-MM-DD-canvas-lod-remeasure.md` | Opus | `p1/ui-canvas` | `Packages/FlowUI/Sources/FlowUI/Canvas/**` (not `CanvasContract.swift`), `Packages/FlowUI/Tests/FlowUITests/Canvas*`, `scripts/perf-canvas.sh`, `docs/research/…canvas-lod…`, `docs/research/canvas-perf/lod-*.json` | ☑ merged 2026-09-30; 52 tests; **pan 0.0/0.2/0.0 % dropped at fit (target ≤ 1 %, ADR 0015 had 1.0–2.3 %)**, zoom 0 %, first paint 500 nodes ~33 ms, +12 MB; LOD = no text, no port labels, no shadows below 35 %, text layers attached lazily; machine was not idle (load 2–3) — re-run idle in 6.14; mouse/keyboard input not exercised by the agent; contract wishes (options callback, auto-layout, last-run badges, edge selection) → 6.13/6.14 |
| 6.3 | Shared controls (#26 side of §2.5) + `FieldControls` (#15): primary/secondary/text/icon buttons, segmented, underline tabs, accent switch, popup, chips, toast ("Copied JSON"), `SectionHeader`, `LabeledRow` (96 pt label column, 28 pt), stacked row (D-15); field controls: text, number+unit, switch, popup, chips/list, duration (`DurationLiteral`, inline validation), device picker (grouped by room, reachability dot; takes `[Device]`), capability popup (filtered by device), flow picker, credential popup + "New credential…" hook; `FieldKind` enum | Sonnet | `p1/ui-controls` | `Packages/FlowUI/Sources/FlowUI/Controls/**`, `Packages/FlowUI/Tests/FlowUITests/Controls/**` | ☑ merged 2026-09-30; 36 tests (~70 cases); `FlowPickerControl` takes `FlowChoice`; `CapabilityPickerControl(chosen:writableOnly:)`; duration stored as number (bare seconds) or unit string |
| 6.4 | JSON views: `JSONViewer` (#22: tree/raw, `json.*` colours, per-node collapse, expand/collapse all, search filter+highlight, click value copies, click key copies `{{ slug.path }}`, Copy JSON (D-27), 256 KB truncation marker), `SampleEventTree` (#20: viewer + search + insert-path callback, D-13 collapse memory), `JSONEditor` (#18: key/value rows, typed values, nested objects/arrays, Raw JSON toggle with parse error inline; string values rendered through an injected `valueEditor` view builder so 6.5's `TemplateEditor` plugs in) | Sonnet | `p1/ui-json` | `Packages/FlowUI/Sources/FlowUI/JSON/**`, `Packages/FlowUI/Tests/FlowUITests/JSON/**` | ☑ merged 2026-09-30; 55 tests; `JSONEditor.valueEditor` is the 6.5 plug-in point; object member order is session-only (`JSONValue.object` is unordered) |
| 6.5 | `TemplateEditor` (#16) + `ReferenceAutocomplete` (#17): UIKit text view with atomic pills (D-14; resolved/off-path/unknown styles; hover popover with sample value + type), states, `Binding<String>`; autocomplete opens on `{{`, roots in DESIGN §8 order, tree drill-in (↑↓ → ← ↩ ⇥ ⎋), filters after `|` via `Template.filterSignatures`, declared-shape fallback labelled "declared shape"; a UIKit-free `AutocompleteModel` + `PillSegmenter` (uses `Template.parse`/`references`/`validate`) tested on macOS | Opus | `p1/ui-template` | `Packages/FlowUI/Sources/FlowUI/Template/**`, `Packages/FlowUI/Tests/FlowUITests/Template/**` | ☑ merged 2026-09-30; 87 tests on the UIKit-free core; the UIKit editor/popover are unverified on screen until 6.14; autocomplete opens only while a pill is being edited; popovers are window-level and reposition on the next keystroke |
| 6.6 | Engine + runtime API for the UI: `FlowValidationContext` (location known, credential names, Flow slugs) + `Flow.validate(context:)` with new warnings `location_required` (solar schedule without coordinates), `unknown_credential`, `unknown_flow`; `AppRuntime.validationContext()`, `runFlow(flowID:)` (synthetic trigger event from the declared shape), `runFlow(flowID:from:)` if the coordinator allows it without engine changes (else record), `rerun(runID:)`, `testAction(flowID:actionID:input:) -> TestResult` (D-20: single executor, not recorded as a run), `reconfigureWebhook(_:)` (stop → new configuration → restart with registrations kept), `pruneNow()`, `payloadBytes()`, settings read/write helpers, Flow list CRUD (`createFlow`, `deleteFlow`, `duplicateFlow`); tests on `SimulatedBackend` | Sonnet | `p1/ui-runtime-api` | `Packages/FlowEngine/Sources/FlowEngine/Model/{Flow+Validation,FlowIssue,FlowValidationContext}.swift`, `Packages/FlowEngine/Tests/FlowEngineTests/Model/**`, `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime+UI.swift`, `Packages/FlowServices/Sources/FlowServices/Webhook/WebhookServer.swift`, `Packages/FlowServices/Tests/FlowServicesTests/Runtime/AppRuntimeUITests.swift` | ☑ merged 2026-09-30; 45 tests; "Run from here" works via a re-rooted Flow copy (caveats in open items); webhook settings applied at `start()` since merge |

**Wave 1 integration** (orchestrator, 2026-09-30): all six branches merged; `ShellCanvas` mounts `CanvasView` over the document and routes toolbar zoom through `CanvasCommands`; `AppModel.runOverlay` feeds the canvas; one slot file per section (`Shell/{Devices,Data,Credentials,Settings}Section.swift`, `InspectorSlot.swift`, `DrawerSlot.swift`, `ActionPalette.swift`) so wave-2 tasks never edit `AppShellView`; the app launched from `main` with the real canvas and the live runtime (67 devices).

**Wave 2** (parallel; each task owns its slot file and its own folder):

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 6.7 | Inspector (#14): header (icon tile, type label, name, enabled switch), slug row with validation + rename flow (D-12 "N references will be updated", ⎋ reverts), type description, validation banner (`TemplateValidationSummary` + `FlowIssue`s, click jumps to the field), CONFIGURATION form generated from `ActionSchemas` (one `FieldSchema` per `ActionType` → `FieldKind` → 6.3 controls; template fields = `TemplateEditor` with a `TemplateContext` built from the Flow + last-run samples; json = `JSONEditor` with the template value editor; rules = new `RulesEditor` #19 with live "Against the sample event" verdicts via `ConditionConfig`/`Template.renderValue`), SAMPLE EVENT (`SampleEventTree`, insert into the focused `TemplateEditorController`), footer: "Test this action" (D-20) → `AppModel.testAction` and the TEST RESULT section (resizable 120 pt–60 %, Copy JSON, close) from `AppModel.lastTestResult`, then `on_error`/`timeout_seconds` (D-11); multi-select bulk actions; Flow settings when nothing is selected (name, description, tags, enabled, return action); every edit through `document.update(.field(actionID, path)) { … }`; sets `model.isEditingText` while a field has focus; `TestActionSheet` (#24) stating which run's input is used | Opus | `p1/ui-inspector` | `Packages/FlowUI/Sources/FlowUI/Inspector/**`, `Packages/FlowUI/Sources/FlowUI/Shell/InspectorSlot.swift`, `Packages/FlowUI/Tests/FlowUITests/Inspector/**` | ☑ merged 2026-09-30; 44 test functions (6 run per type); forms for all 11 types match the typed configs; rules verdicts reuse the engine's `ConditionExecutor`; verified by accessibility (HTTP form banner, Test sheet → `invalid_config` result, rules add, enable switch); typing/⎋/↩/⌥-click/resize unverified until 6.14; ⌥ read via `NSEvent.modifierFlags` by name |
| 6.8 | Runs drawer (#21) + `RunPathHighlighter` (#23) + `JSONViewer` event pane: three panes with D-28 handles (Runs 300 · Steps 260 · Event flexible), run rows per D-21 (status glyph, start time formats, trigger · duration, live ticking), filters (status chips multi, date Today/7 days/All, action type = types that executed, D-25), scope `model.drawerScope` (open Flow vs all Flows, D-26), paging via `RunRepository.runs(before:)`, live updates from `runtime.events()`, auto-select per D-22, Steps pane in graph order, Event pane Input/Output/Error underline tabs + `JSONViewer` + Copy JSON, "Re-run with this event" (`runtime.rerun`), "Test this action" entry, `RunPathHighlighter.overlay(run:executions:flow:) -> CanvasRunOverlay` (pure, tested) set on `model.runOverlay` when a run is selected and cleared with the test result per D-24; label runs whose trigger event carries `run_from` as "Run from <action>" | Opus | `p1/ui-runs` | `Packages/FlowUI/Sources/FlowUI/Runs/**`, `Packages/FlowUI/Sources/FlowUI/Shell/DrawerSlot.swift`, `Packages/FlowUI/Tests/FlowUITests/Runs/**` | ☑ merged 2026-09-30; 37 tests (44 cases); **verified on screen against the real database**: failed run → danger edge + error footer, re-run selected live, all-Flows mode; same-millisecond paging worked around in the drawer; drawer state resets on close (`RunsModel` is view `@State`) |
| 6.9 | Devices (#27, #28, #31): `DevicesTable` (Name · Room · Type · Capabilities chips with `warning` "Unmapped" for `custom` · Reachable dot · Last value · Last seen; search; Room/Type popups; sortable; live via `DeviceHub.events()`), `DeviceDetailPanel` sliding in from the right (380 pt, D-28 resizable 320–520): per-capability controls by `valueKind`, writes for the six D-31 writable capabilities through `DeviceHub.write` with a "Verifying…" state until a notification or a 1 s read-back confirms, device id mono + copy, "Create Flow from this device" sheet (capability + condition → `runtime.createFlow` + a Device Event trigger + open it), unreachable state; "Add device…" sheet per D-36 (Open Home app via `x-apple-home://`? verify, else `open -a Home`; "Re-sync now" = `runtime.wake()`); `HomeKitHealth` data for the health pill and Settings › HomeKit (expose a `DevicesModel` the Settings task can read) | Sonnet | `p1/ui-devices` | `Packages/FlowUI/Sources/FlowUI/Devices/**`, `Packages/FlowUI/Sources/FlowUI/Shell/DevicesSection.swift`, `Packages/FlowUI/Tests/FlowUITests/Devices/**` | ☑ merged 2026-09-30; 43 tests; **verified on the real Home**: 67 devices listed, Lamp on_off written off and on with "Verified" by notification, Create Flow produced a disabled Flow with a Device Event trigger, Add-device sheet survives live refresh (overlay, not `.sheet`); `com.apple.home://` is refused on Catalyst — Home.app is opened by file URL; adds `App/AppModel+DeviceFlows.swift` |
| 6.10 | Settings (#30) + first-launch polish: left tab list 190 pt, panes General (launch at login + menu-bar mode + show in Dock as disabled "slice 7" rows, default theme → `model.theme`, **Location**: time-zone prefill of coordinates from `TimeZone.current` (a small table of zone → city centroid is fine; mark "approximate"), manual latitude/longitude fields with validation, "Use my location" via a `LocationProvider` protocol + `CoreLocationProvider` (one-shot `requestWhenInUseAuthorization` + `requestLocation`), stored through `runtime.setLocation`/`clearLocation`; today's sunrise/sunset preview via `SolarCalculator`), HomeKit (state, home name, last event, subscription/reachable counts from `RuntimeStatus.homeKitHealth`, "Re-subscribe all" = `runtime.wake()`, "Open System Settings › Privacy & Security › HomeKit"), Notifications (`runtime.notificationAuthorization()`, "Allow" → `requestNotificationAuthorization()`, "Send test notification" through a Notify test), Webhook server (enabled/always-on, bind 127.0.0.1 or 0.0.0.0 with inline LAN warning, port, base URL with copy, listener state from `RuntimeStatus.webhook`; apply via `runtime.reconfigureWebhook`), Advanced (retention days, size cap, "Prune now" → `pruneNow()` with result, max concurrent runs with "takes effect on restart", "Export diagnostics…"/"Export everything…" as disabled "slice 7" rows); honours `model.settingsPane` deep link; `App/project.yml` gets `INFOPLIST_KEY_NSLocationWhenInUseUsageDescription` | Sonnet | `p1/ui-settings` | `Packages/FlowUI/Sources/FlowUI/Settings/**`, `Packages/FlowUI/Sources/FlowUI/Shell/SettingsSection.swift`, `Packages/FlowUI/Tests/FlowUITests/Settings/**`, `App/project.yml` (one key) | ☑ merged 2026-09-30; ~35 test cases; 66 time-zone centroids; no pane seen on screen yet — location prompt, notification prompt and webhook Apply to be tried by hand in 6.14; size cap in MiB; max concurrent runs 1–64; typed coordinates need Save, prefill/"Use my location" save at once |
| 6.11 | Data tab (#29, D-33): FlowStore read-only query API (`UserTables.query(sql:limit:)` on a `PRAGMA query_only` read, `SELECT`-only guard, `PRAGMA table_info` schema, `rows(in:filters:sort:page:)`, `deleteRows`, `renameTable`, `exportCSV/JSON`, `importRows` CSV/JSON with inferred types); Overview table (Name · Rows · Size · Last write · Created · Written by), New table… sheet with declared columns, Import… with preview, row menu Open · Export… · Rename · Delete…; Table view (breadcrumb popup, filter chips with per-type operators, quick search, Columns popover show/hide/reorder/pin, Density, Export filtered/all, sticky header, click/⇧-click sort with badges, resizable columns, frozen id, mono for id/timestamps/JSON, JSON cells collapsed with expand + Copy JSON, multi-row select + ⌘C as CSV, ↩ row-detail sheet, Delete rows… confirm, footer paging 25/50/100/500, "Promote to column" via `UserTables.promoteColumn`); Query mode (mono SQL editor, ⌘↩ runs, errors inline, schema-aware autocomplete reusing `ReferenceAutocompleteView` + a `SQLAutocompleteModel`: tables after FROM, columns after SELECT/WHERE/ORDER BY/comma with type badges, operators after a column in WHERE, else keywords/functions, ⌃Space) | Opus | `p1/ui-data` | `Packages/FlowUI/Sources/FlowUI/Data/**`, `Packages/FlowUI/Sources/FlowUI/Shell/DataSection.swift`, `Packages/FlowUI/Tests/FlowUITests/Data/**`, `Packages/FlowStore/Sources/FlowStore/UserTables+Query.swift` (new), `Packages/FlowStore/Tests/FlowStoreTests/UserTablesQueryTests.swift` (new) | ☑ merged 2026-09-30; 71 tests (36 store + 35 UI); also `UserTables+Transfer.swift` (CSV/JSON import-export, type inference); read-only guard = SELECT/WITH first keyword → single statement → `isReadonly` → `databaseRegion` restricted to `user_*` (engine, `sqlite_*`, `pragma_*`, `dbstat`, `grdb_migrations` refused) → `db.readOnly`; custom grid (SwiftUI `Table` cannot freeze a column or ⇧-click sort on Catalyst); only the overview and New table sheet seen on screen — grid/query mode need a seeded `user_*` table in 6.14 |
| 6.12 | Credentials (#32, D-18, D-35): table Name (mono) · Kind · Created · Last used · Referenced by (N actions, click lists them via `CredentialRepository.references(to:)`), "New credential…" sheet (name with slug validation, kind popup, write-only secret field never shown again, note) → `secretStore.set` + `credentialRepository.upsert`, row menu Edit (kind/note/replace secret) · Reveal usage · Delete… (blocked with the list while referenced); never render a secret value; `CredentialsModel` exposing `names` for the inspector's credential picker | Sonnet | `p1/ui-credentials` | `Packages/FlowUI/Sources/FlowUI/Credentials/**`, `Packages/FlowUI/Sources/FlowUI/Shell/CredentialsSection.swift`, `Packages/FlowUI/Tests/FlowUITests/Credentials/**` | ☑ merged 2026-09-30; 22 tests; secret lives only in the sheet's `@State` and is cleared on save/cancel/disappear; sheets not clicked through on screen (6.14 hands-on); names use the strict slug grammar; no "Last used" stamping yet (executor never calls `touchLastUsed`) |
| 6.13 | Command palette (#9: ⌘K fuzzy search grouped Actions / Flows / Devices / Commands with shortcut hints; find mode ⌘F limited to this Flow's nodes → select + `center(on:)`; ⌘⇧F across Flows; replaces `ActionPaletteOverlay` keeping `paletteRequest`/insert behaviour), `HelpOverlay` (#25 keyboard map §7, `?` key), `AutoLayout` (#7: layered top-down 340/140 pt pitch, pure function + `host.moveActions(coalescing: false)`, ⇧⌥L, wired to `CanvasView.onAutoLayout`), menu bar via `UIMenuBuilder` in the App (File/Edit/Flow/View/Window/Help with every §7 shortcut, replacing the shell's hidden key-command buttons where the menu covers them), `CanvasHost.optionsChanged` + canvas options persistence | Sonnet | `p1/ui-palette-menus` | `Packages/FlowUI/Sources/FlowUI/Palette/**`, `Packages/FlowUI/Sources/FlowUI/Shell/{ActionPalette,ShellKeyCommands}.swift`, `Packages/FlowUI/Sources/FlowUI/Canvas/CanvasContract.swift` (additive only), `Packages/FlowUI/Sources/FlowUI/Canvas/CanvasView.swift` (wiring only), `App/Sereno/MenuBar.swift` (new), `App/Sereno/SerenoApp.swift` (menu builder hook), `Packages/FlowUI/Tests/FlowUITests/Palette/**` | ☑ merged 2026-09-30; ~90 test cases; verified via accessibility (menu contents/state, ⌘K groups, ⌘F find → select + inspector, palette add, auto-layout + undo, `?` help, View toggles persisted); canvas owns ⌫/⌘A/⌘C/⌘X/⌘V as first responder, the Edit menu goes through the responder chain, the shell's hidden duplicates were removed; auto-layout is instant (no animate flag); `lastRunStatus`/edge selection are contract defaults only |

**Wave 2 closed 2026-09-30**: all seven branches merged; six packages green at wave-2 close (FlowEngine 309, FlowFormat 30, FlowStore 118, DeviceKit 119, FlowServices 118, FlowUI 602 = 1 296 tests; after the wave-3 fixes FlowServices 122, FlowUI 653); signed build launched. Note: `xcodegen generate` must run after merging a branch that adds `App/` files (the `.xcodeproj` is gitignored; `build-app.sh` does not regenerate it).

**Wave 3 — hands-on round 1** (Jorge, 2026-09-30 evening): zoom far too fast; space-bar hand/pan not working; port drag became a marquee 3 of 4 times; two parallel Notify actions looked like one ran (run history shows both succeeded every time — macOS stacked the notifications); autocomplete popover too small; wanted "copy every step's JSON"; trigger test used the synthetic "Run now" event; "Use my location" stuck disabled after a request that never completed; Webhook Apply looked hung (firewall prompt); notifications test fine. Fixed and merged the same evening: 6.14a `p1/fix-canvas-interactions` (wheel sensitivity 0.005 → 0.0015 with a ±10 % per-event clamp, pinch damped `scale^0.6`; drag intent decided from the exact press point, port target ≥ 24 view pt (28 below 100 %); canvas takes focus on hover, space/middle-button = pan, drawn SF Symbol hand since Catalyst 26 has no hand pointer style) and 6.14b `p1/fix-ui-polish` (popover 420–520 pt × 10 rows with flip; location 20 s timeout + authorization sequencing + inline error; webhook "Applying…"; "Copy run JSON" + per-step Copy JSON; tests prefer the newest non-synthetic run, sheet says so; per-action `threadIdentifier` on notifications).

**Hands-on rounds 2–3** (Jorge, 2026-09-30/10-01): zoom "still fast but better" → halved again (6.14c `p1/fix-round2`, then 6.14 retune: wheel 0.0011, pinch damping 0.35 after "pinch still fast, ⌘+swipe a bit slow"); autocomplete → key "still doesn't work" → the real cause was the popover drawing the previous level's rows after a drill-in (`.id(index)` on rows in a `LazyVStack`), fixed in 6.14d `p1/fix-autocomplete-keys` with a UIKit-free `TemplateKeyRouter`; trigger test showed the real lamp event once rebuilt (an "Input:" caption now names the source); the Device Event trigger confirmed working end to end from a Siri lamp toggle; "I should be able to click a connector … and delete it" → 6.14e `p1/edge-selection` (click selects at 3 pt accent, ⌫ deletes, undoable; the edge inspector panel was removed at Jorge's request, D-38). Perf: Jorge panned the 500-node fixture by hand — "performance is pretty good … acceptable given how much there is" — and ADR 0015 option (a) was adopted (see the ADR's "Follow-up outcome"). Security sweep of the new surfaces (2026-10-01): SQL via `SQLIdentifier` + bound parameters, read-only query guard; credential names only in UI, `•••` samples, no values in exports/clipboard; error-only logging; loopback webhook default; pasteboard read only on ⌘V — clean.

**Wave 3**: 6.14 integration, LOD re-measure sign-off (ADR 0015), accessibility pass, security review (secrets never rendered, clipboard/export redaction), CHANGELOG, README, DECISIONS rows, slice report — Fable.

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 6.14 | Integration and close: ADR 0015 outcome, hands-on fixes (6.14a to 6.14e), shell polish (6.14f), docs (6.14g), security sweep, slice report | Fable, Sonnet | `p1/fix-*`, `p1/docs-slice6` | see the notes above and below | ☑ 2026-10-01: ADR 0015 outcome recorded (option (a)); hands-on rounds 1–3 fixed (6.14a–e); shell polish 6.14f (shared controls in the shell, `ShellMetrics` → `DesignTokens.Metrics`, row labels on containers, template durations, `ActionSymbols`, one `HomeKitHealthSummary`, `Device.lastSeen` from the baseline read, `touchLastUsed` via `onCredentialUsed` hooks — the Keychain store no longer stamps on every read); docs 6.14g; security sweep clean; **final: FlowEngine 309 · FlowFormat 30 · FlowStore 118 · DeviceKit 123 · FlowServices 125 · FlowUI 657 = 1 362 tests, gate 100 %, signed build launched on the real Home** |

### Open items surfaced in slice 6

- Canvas (6.2) contract wishes, to add at 6.13/6.14: `CanvasHost.optionsChanged(_:)` (today `CanvasView` takes `options: Binding`), `autoLayout(_:)` (today an `autoLayoutHandler` closure), `lastRunStatus: [Slug: ExecutionStatus]` so badges show the last run without a selected run (PRD §11.2); ~~edge selection~~ shipped in 6.14e (D-38). Also open: "Connect to…" is not searchable (`UIMenu` has no search field), custom cursors on ports/space-drag, edge hit-path pre-warm (first edge hit 3–5 ms), middle-drag delivery on UIKit unverified, and ⌫/⌘C/⌘X/⌘V may be handled by both the shell's hidden key commands and the canvas (second call is a no-op; verify no double undo entry in 6.14).
- ~~Shell (6.1): private styles → shared controls; `ShellMetrics` → `DesignTokens`~~ Done in 6.14f (2026-10-01); the Energy settings link uses the legacy `com.apple.preference.energysaver` pane id (unverified); the running status dot does not pulse; resize cursors are unavailable on Catalyst.
- Devices (6.9): ~~`lastSeen` nil at load; two health summaries~~ fixed in 6.14f (`HomeKitStateTracker` stamps `lastSeen`; `HomeKitHealthSummary` is the one summary). Panel controls remain in the accessibility tree behind an overlay sheet's scrim.
- Data tab (6.11): needs the `user_table_columns` metadata migration (slice-1 open item) so `datetime` survives the shared `TEXT` affinity (today a TEXT generated column counts as datetime only if 20 sampled values parse as ISO-8601) and so table-creation time is stored; `ReferenceAutocompleteView` is tied to `AutocompleteModel` (SQL autocomplete re-implements the popover chrome); shared controls lack a destructive primary button; the shell's hidden key-command buttons still appear in the accessibility tree.
- Palette (6.13): ⌘K/⌘F/⌘⇧F need an open document because `paletteRequest` lives on `EditorDocument` and the overlay reaches `AppModel` through `document.commands as? AppModel`; move the request to `AppModel` (or add a `PaletteMode` to `PaletteRequest`) and mount the overlay outside the `if let document` branch, replacing the `PaletteLauncher` singleton and the `.canvasOptionsDidChange`/`.canvasCenterRequest` notifications with document properties. Cross-Flow find waits 250 ms for the canvas to mount before centring. Auto-layout needs an `animated` flag on `apply(flow:)` for the 240 ms DESIGN §5 animation. Zoom In shows ⌘= in the menu. "Sereno Help" is a placeholder.
- Inspector (6.7) found: ~~row label on every child; templated Delay `duration` rejected; `TemplateEditor` accessibility label; `InspectorSymbols` copy~~ all fixed in 6.14f (`ActionSymbols` is the one table); `ActionTestResult` still needs a public init for tests.
- Runs drawer (6.8) wants from FlowStore/FlowServices: `RunRepository.runs(statuses:after:)` (multi-status + lower date bound, today filtered in the drawer when more than one chip is on), an `(started_at, id)` paging cursor (the drawer dedups same-millisecond ties itself), and a `RuntimeEvent.executionStarted` so the live run need not be re-read every second. "Show more" on a truncated payload has nothing to load (the store discards the rest). Optional `AppModel.runs` so selection/filters survive closing the drawer.
- Credentials (6.12): ~~`touchLastUsed` never called~~ wired in 6.14f through `onCredentialUsed` hooks on the HTTP executor and the webhook check (names only). The inspector's credential picker reads `secretStore.names()` directly; a shared `CredentialsModel` on `AppModel` would avoid two loaders.
- Template editor (6.5): the UIKit editor and popovers have not been exercised on screen (attachment rendering, key commands vs the text view's own arrows, popover placement, double-click vs word selection); popovers are window-level and only reposition on the next keystroke; replacing the attributed text when a pill appears may drop the text view's own undo (document undo still covers it).

- `SettingsKey` (FlowStore) should gain `webhook.port`, `webhook.bind_lan`, `webhook.always_on`; 6.6 reads and writes the raw keys from `AppRuntime+UIData.swift` (`WebhookSettingsKey`). ~~`start()` should apply them~~ Done at merge (2026-09-30): `build()` constructs the listener from the stored values.
- "Run from here" (`AppRuntime.runFlow(flowID:from:)`) works without engine changes by running a copy of the Flow whose first enabled trigger feeds the chosen action, but the run history then shows the action's input as the trigger's output, `{{ trigger.* }}` and upstream slugs resolve against that input instead of the original path, and the trigger's other edges are not followed. Exact semantics need an engine seam: `RunCoordinator.start(flow:startingAt:event:path:)` carrying a seeded `path` (slug -> output) and the original trigger event, with the start action executed rather than treated as a synthetic trigger. **Jorge 2026-09-30: keep the re-rooted copy for MVP; the seam is on the Phase 2 roadmap (PRD §16).** The synthetic event is stamped `run_from: <slug>` so the runs drawer can label the row.
- `AppRuntime.testAction` re-implements the runner's error mapping because `RunExecution.runError` is internal; expose it (a public `RunError.init(mapping:action:)`) and delete the copy. (The executor-table copy was removed at merge: `AppRuntime.executors(...)` is now internal.) Test has no retry, no `on_error` routing and no cancellation hook from the UI beyond task cancellation.
- `maxConcurrentRuns` is applied only at launch (the coordinator's `RunLimiter` has no resize); the Settings › Advanced field should say "takes effect on restart" or `RunLimiter` needs `resize(_:)`.
- `FlowValidationContext` credential scanning re-implements FlowStore's `CredentialRepository.usesCredential` and FlowServices' `CredentialPlaceholderScanner` (FlowEngine cannot import either); move the scanner to FlowEngine and have both use it. `credentials.<name>` counts only inside a `{{ }}` string here, FlowStore counts it in any string.
- `duplicateFlow` copies a Webhook trigger's `path`, so the copy reports `duplicate_path` when enabled; the inspector should offer a new path on duplicate.
- `createFlow` makes an empty Flow (no trigger, so `no_trigger` shows until the user adds one); add a default trigger if the design calls for one.

### Open items surfaced in slice 5

- ~~Notification authorization~~ Resolved 2026-09-30 (6.0): `AppRuntime.start()` requests it off the run path when an enabled Flow has a Notify action; Settings › Notifications (6.10) calls `requestNotificationAuthorization()`. Background: the first Notify run waited 39 s on the dialog and timed out.
- The timeout race records the failure only when the executor returns; an uncancellable system call can overrun `timeout_seconds` (39 s vs 30 s here). Acceptable for MVP; note in ADR 0023 if it recurs.
- HTTP `insecure_tls` trust override and TLS error mapping are untested (needs a TLS loopback with a self-signed identity); the per-request timeout is URLSession's idle timeout, bounded overall by the runner's `timeout_seconds` cancellation.

### Open items surfaced in slice 4

- C3 spike done 2026-09-30: `HMAccessorySetupManager` exists at runtime on Catalyst 27 but its helper service does not (`NSCocoaErrorDomain 4099`); PRD §2.4 "no pairing" stands, PRD §3 C3 annotated. Re-test with the macOS 27 SDK.
- Probe write sheet: it still dismisses itself the moment the write starts (`ui write sheet closed` right after `write pressed`), even with `interactiveDismissDisabled`; the result lands in the console instead. Likely the Catalyst `Table` re-rendering on `devices` refresh tearing down the sheet's host. Cosmetic for the probe; the Devices view (slice 6) presents writes from its own detail panel, so fix it there.
- Verify latency on Hue lamps is ~5.3 s: the bridge's HomeKit notification arrives about 5 s after the write (three writes: the event landed just before or just after the 5 s deadline), so the executor waits out its deadline and confirms by read-back. Tune in slice 5: read back at ~1 s while still listening for the notification, and record which path confirmed (`confirmed_by: notification|read`).

- `connect()` takes ~8 s on Jorge's Home because 9 reachable accessories time out on the baseline read (HomeKit code 74); move baseline reads off the connect path or give them a per-read timeout (slice 5 app wiring).
- Thermostat target/mode, security-system state, TV/speaker controls and fan speed surface as `custom`; extend `Capability` when a Flow needs them. RESOLVED 2026-11-06: ADR 0034 adds them all but TV / speaker (deferred, ADR 0034 §9).
- `EventFanOut` in the adapter uses `OSAllocatedUnfairLock` for the multi-subscriber `events` stream (same precedent as `SimulatedBackend`); ADR 0017's no-locks rule is about engine code, note it there if it ever moves.

- `Capability` needs a 0–100 % position case so window coverings, doors and windows stop surfacing as `custom` (HomeKitMapping maps garage doors only). RESOLVED 2026-11-06: `position` / `percent_open` (ADR 0034 §5, D-112).
- `HAPService.capabilities(forService:)` (the slice-1 fixture table) is superseded by `HomeKitMapping`; delete it once `SimulatedBackend` stops using it. RESOLVED 2026-11-06: nothing but its test uses it; deleted in ADR 0034 wave CS.1.

- DeviceKit carries a local copy of FlowEngine's loose-equality rule (`LooseValue.swift`); make `Operators.looselyEqual`/`numeric` public in FlowEngine and drop the copy when convenient.
- Device Event triggers registered for a device the hub does not know yet never fire and raise no error; the inspector's device picker (slice 6) is the edit-time guard.

- A Catalyst app exec'd directly from a shell is attributed by TCC to the terminal, which has no
  `NSHomeKitUsageDescription`, so the first HomeKit access aborts with
  `__TCC_CRASHING_DUE_TO_PRIVACY_VIOLATION__` (three crash reports 2026-09-30 14:26–14:33). Launch through
  LaunchServices: `open -n <app> --stderr <log> --args --homekit-probe`. `scripts/homekit-probe.sh` (4.4)
  must do this; `scripts/perf-canvas.sh` keeps direct exec (no privacy-gated access) but the README should say
  why the two differ.

### Open items surfaced in slice 3

- Two unrelated runs that `wait` on each other's Flow block until `timeout_seconds` breaks one (ADR 0023 §4
  known limitation); a cross-run wait graph would fix it if dogfooding hits it.
- The runner's `RunStore` write failures are swallowed (`try?`) so a store fault never stops automation; the
  app wiring (slice 5) should surface them in the HomeKit-health-style diagnostics.

- Solar schedules with no coordinates: the Scheduler refuses registration (`invalid_config`), but `Flow.validate()`
  cannot see settings, so the inspector banner will not show it until slice 6 adds a validation context
  (location, credential names, known Flow slugs) to `Flow.validate()`.
- FlowStore migration numbering: v002 is the run tree (task 3.4); the credentials metadata table planned in
  slice 1 as v002 becomes v003 with the Credentials view (ADR 0019).
- `RunRepository.runs(before:)` pages by `started_at` alone; two runs in the same millisecond can be skipped.
  Switch to an `(started_at, id)` cursor if the runs drawer ever shows it.

### Open items surfaced in slice 2 (for the checkpoint (c) report)

- ~~Security follow-up~~ Resolved 2026-09-30 (task 3.5, `JSONValue.maxDecodingDepth = 64`): `JSONValue.init(from:)` decoded recursively with no depth
  cap. The template engine's own recursion is bounded (ADR 0022 §1), but `parse_json` and, in slice 5, the HTTP
  action's response parsing hand untrusted text to `JSONDecoder`; a pathological `[[[[…]]]]` could overflow the
  stack. Fix in slice 3 alongside the runner: a depth cap (e.g. 64) in the `JSONValue` decoder, with a test.
- `TemplateReference` / `TemplateIssue` have internal memberwise inits; FlowUI tests that need to construct
  them (slice 6, pills) will need public inits — add when needed.
- Autocomplete (slice 6) needs the filter list with signatures; `Filters.table` is internal today. Expose a
  public `Template.filterSignatures` when the autocomplete lands.

## Phase 1 — slice 7: export/import, launch at login, menu-bar mode, diagnostics (PRD §16 items 6–7)

Started 2026-10-01 (Jorge: "go for slice 7"; PRD order kept). Design: **ADR 0028** — one `HostServices` seam
between FlowUI and the App (`AppShellView(runtime:observer:services:)`, `AppModel.hostStatus`); the App implements
it with `SMAppService` (login item, Catalyst-native) and the macOSBridge (status item, Dock icon, keep-awake
assertion, real `NSWorkspace` sleep/wake → `AppRuntime.wake()`); the bridge protocol grows by `@objc optional`
members plus a `MacBridgeDelegate`. **ADR 0029** — import pipeline (`FlowDocument` → `FlowValidator` →
`ImportPlan` → mapping sheet → `AppRuntime.importFlow`, Flows start disabled), `BackupDocument`
(`sereno.backup` v1) and `DiagnosticsReport` (`sereno.diagnostics` v1) with a `SecretRedactor`; files only through
the system panels (ADR 0018). UI rules D-39 (Import entry points), D-40 (Show in Dock needs menu-bar mode),
D-41 (status-item menu), D-42 (keep-awake row + banner evidence) are **Proposed** until Jorge objects.

Shared rules for every row (as in slice 6): files listed are exclusive to that task; `Packages/*/Package.swift`,
`App/project.yml` (unless a row names it) and the lint configs are orchestrator-only; UIKit code under
`#if canImport(UIKit)`; logic that can be UIKit-free is, and is tested by `swift test` on macOS; every view gets a
`#Preview`; DESIGN tokens only; **no secrets in any document** (credential values, webhook secrets) — tests assert
it; the App is launched only through `open -n … --args --runtime-console`; agents quit only their own PID; agents
create and delete their own scratch Flows and never write to devices except the Living Room "Lamp" `on_off`.
`AppShellView.swift`, `AppModel.swift`, `ShellMenuBindings.swift`'s new `.importFlow` binding and
`MenuCommand.importFlow` are wired by the orchestrator at integration.

**Wave 1** (parallel from the start):

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 7.0 | ADR 0028, ADR 0029, D-39–D-42, this table; `HostServices` protocol + `HostStatus` + `NoHostServices`; `AppModel.pendingImport` / `hostStatus` / `hostServices` / `palette`; `AppShellView(runtime:observer:services:)`; `MacBridgeProtocol` v2 (optional members + `MacBridgeDelegate`) | Fable | main | `docs/adr/0028…`, `docs/adr/0029…`, `docs/DECISIONS.md`, `Packages/FlowUI/Sources/FlowUI/App/HostServices.swift`, `App/AppModel.swift`, `Shell/AppShellView.swift`, `App/Shared/MacBridgeProtocol.swift` | ☑ 2026-10-01 |
| 7.1 | **Import** (PRD §10, ADR 0029 §1, D-39): `FlowFormat.FlowDiff` (actions added/removed/changed by slug with changed keys, edges added/removed, header fields; pure, tested); `AppRuntime.importFlow(_ flow: Flow, replacing: FlowID?) -> Flow` (new file; replace keeps the id and bumps the version, copy gets a unique slug; result saved disabled and applied); FlowUI `Import/`: `ImportPlan` (UIKit-free: decode → validate → device rows with candidates ranked type match + capability superset > type match > all, grouped by room; credential rows present/missing via `secretStore.names()`; conflict + diff when `flow(slug:)` exists; backup detection → "contains N Flows; restore arrives later"), `ImportModel`, `ImportSheet` (DESIGN §10 sheet: Mapping · Credentials · Conflict (Replace / Import as copy) · Issues (warnings list; errors block with the list) · "Import" primary / Cancel; shows "The Flow will be imported disabled"), `ImportSlot(model:)` view modifier hosting `.fileImporter` (JSON) and the sheet, driven by `model.pendingImport`; `AppModel+Import.swift` (`requestImport()` → file importer; `importFile(_ url: URL)` with security-scoped access → `pendingImport`; after import: `replace`/`open`, toast "Imported '<name>' (disabled)"); drop targets: `.dropDestination(for: URL.self)` on the sidebar Flows list and on `ShellCanvas` (must not disturb canvas gestures); tests for plan ranking, diff, conflict, runtime import on `SimulatedBackend` | Opus | `p1/import-flow` | `Packages/FlowFormat/Sources/FlowFormat/FlowDiff.swift`, `Packages/FlowFormat/Tests/FlowFormatTests/FlowDiffTests.swift`, `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime+Import.swift`, `Packages/FlowServices/Tests/FlowServicesTests/Runtime/AppRuntimeImportTests.swift`, `Packages/FlowUI/Sources/FlowUI/Import/**`, `Packages/FlowUI/Sources/FlowUI/App/AppModel+Import.swift`, `Packages/FlowUI/Sources/FlowUI/Shell/{SidebarView,ShellCanvas}.swift` (drop only), `Packages/FlowUI/Tests/FlowUITests/Import/**` | ☑ merged 2026-10-01; FlowFormat 37, FlowServices 132, FlowUI 712; 10 MB import cap; replace gives fresh `ActionID`s; slugs uniqued as `name_2`; at merge the orchestrator added `MenuCommand.importFlow` (⌘⇧I), the `always` binding, the keyboard-map row, `.importSlot(model:)` on the shell and "Import…" + a drop target on the empty state; sheet, picker and drops unverified on screen |
| 7.2 | **Export everything + diagnostics** (ADR 0029 §2–4): `FlowFormat.BackupDocument` (Codable, `format`/`format_version` checked on decode like `FlowDocument`), `FlowFormat.SecretRedactor` (pure: `Bearer …`, `Basic …`, ≥ 32-char hex/base64 runs, values of keys named `*secret*`/`*token*`/`*password*`/`authorization` → `"•••"`; never touches `$device.` refs, slugs, timestamps; tested); FlowServices `Diagnostics/`: `DiagnosticsReport` (Codable shape per ADR 0029 §3), `LogCollector` (`OSLogStore(scope: .currentProcessIdentifier)`, subsystems `sereno.*`, cap 10 000 entries / 5 MB, oldest dropped), `AppRuntime+Export.swift` (`backupDocument() -> BackupDocument` from flows + non-secret settings + credential metadata + `UserTables` rows; `diagnosticsReport(app: AppInfo) -> DiagnosticsReport` from `status`, flows with `$device.unknown_<n>` fallback, hub devices, last 50 run summaries, logs; both redacted before return); FlowUI `Settings/ExportModel.swift` + `AdvancedPane.swift` "Export" group: "Export everything…" / "Export diagnostics…" buttons with a busy state and a size line, result → `model.pendingExport` (`sereno-backup-<date>.json`, `sereno-diagnostics-<date>.json`); `AppInfo` from `Bundle.main` + `hostStatus.bridgeLoaded`; tests assert no credential value and no Keychain-shaped string survives in either document | Opus | `p1/export-everything` | `Packages/FlowFormat/Sources/FlowFormat/{BackupDocument,SecretRedactor}.swift`, `Packages/FlowFormat/Tests/FlowFormatTests/{BackupDocument,SecretRedactor}Tests.swift`, `Packages/FlowServices/Sources/FlowServices/Diagnostics/**`, `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime+Export.swift`, `Packages/FlowServices/Tests/FlowServicesTests/{Diagnostics/**,Runtime/AppRuntimeExportTests.swift}`, `Packages/FlowUI/Sources/FlowUI/Settings/{AdvancedPane,ExportModel}.swift`, `Packages/FlowUI/Tests/FlowUITests/Settings/Export*` | ☑ merged 2026-10-01; FlowFormat 65, FlowServices 154, FlowUI 723; `JSONCoding` shared encoder; `SecretRedactor(referenceNames:)` keeps credential-name references; `AppRuntime.exportedSettingKeys` enumerates the 8 keys (FlowStore `allSettings()` would be cleaner — open item); `SymbolicFlowExport` duplicates `AppModel.deviceRefs(for:)`; unknown devices become `$device.unknown_<n>` in both documents (kept: an unreachable device is still known to the hub, only a removed one is unknown); `SettingsView` passes `model:` to `AdvancedPane` (orchestrator); save panel unverified on screen |
| 7.3 | **Bridge + host services** (ADR 0028 §2–5, D-40, D-41, D-42): `MacBridge` implements the optional members — `NSStatusItem` with the app symbol tinted by `state`, menu per D-41 (summary line disabled, Open Sereno, Run Flow ▸, Settings…, —, Quit Sereno), `setDockIconVisible` via `setActivationPolicy` (+ `activate()` after a policy change), `setKeepAwake` via `IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep)`/`IOPMAssertionRelease`, `NSWorkspace.shared.notificationCenter` will-sleep/did-wake → delegate, weak `delegate`; `App/Sereno/HostServices.swift`: `SerenoHostServices: HostServices` (login item via `SMAppService.mainApp` with status mapping incl. `requiresApproval`/`notFound`, `openSystemSettingsLoginItems()`; `ui.menuBarMode`/`ui.showInDock`/`ui.keepAwake` in `UserDefaults`, applied at launch before the first scene; D-40 guard; status pushed through `onStatusChange`); `RuntimeHost`: real wake from the delegate (keep `didBecomeActive` only when `bridgeLoaded == false`), `setStatusSummary` + `setRunnableFlows` from `RuntimeObserver.status` and the Flow list (poll or `events()`), `bridgeRunFlowRequested` → `runtime.runFlow(flowID:)`, `bridgeOpenRequested` → `requestSceneSessionActivation` + `activate()`, `bridgeSettingsRequested` → open + `AppModel.showSettings` (through a `Notification`/callback the shell already honours: `settingsPane`), `bridgeQuitRequested` → `stop()` then `exit`; `ContentView` passes `services:`; verify the process survives closing the last window (report the finding either way); `App/project.yml` only if a framework must be linked explicitly (say so) | Opus | `p1/host-services` | `App/macOSBridge/**`, `App/Shared/MacBridgeProtocol.swift` (additive only), `App/Sereno/{HostServices,RuntimeHost,SerenoApp,ContentView}.swift`, `App/project.yml` (only if needed) | ☑ merged 2026-10-01; verified by the agent through accessibility + logs: status item + D-41 menu, `.accessory` policy accepted (Dock icon gone, window stays), keep-awake assertion held (`pmset`), window-closed survival confirmed (process alive with 0 windows, "Open Sereno" reopens), Settings…/Quit work; login item left `notFound` and never registered (Jorge's hands-on); real sleep/wake only observer-registered; `project.yml` unchanged; at merge the orchestrator fixed the open-Flow restore stealing the Settings section |
| 7.4 | **Settings › General startup rows + sleep banner** (DESIGN §10, D-40, D-42, ADR 0028 §5): `StartupModel` (reads `model.hostStatus`, calls `hostServices`, holds the login-item error message); `GeneralPane` "Startup" group: "Launch at login" accent switch with notes for `requiresApproval` ("Approve in System Settings" + "Open Login Items…" text button), `notFound`, `unsupported` (disabled row with a note); "Menu-bar mode" switch (disabled with "Needs the macOSBridge" when `bridgeLoaded == false`); "Show in Dock" switch disabled unless menu-bar mode is on (D-40, note explains); "Keep this Mac awake while Sereno runs" switch (disabled when unavailable; note: "Prevents idle sleep while Sereno runs; on battery this costs charge"); `SleepBanner` gains an evidence line "Your Mac slept 02:14 → 07:03" from `hostStatus.lastSleep/lastWake` when known, else today's text; the banner keeps "Don't show again" and hides while `keepAwake` is on; tests on `StartupModel` with a stub `HostServices` | Sonnet | `p1/settings-startup` | `Packages/FlowUI/Sources/FlowUI/Settings/{GeneralPane,StartupModel}.swift`, `Packages/FlowUI/Sources/FlowUI/Shell/FirstLaunchView.swift`, `Packages/FlowUI/Tests/FlowUITests/Settings/Startup*`, `Packages/FlowUI/Tests/FlowUITests/Shell/SleepBanner*` | ☑ merged 2026-10-01 (08c6637); 15 tests (FlowUI 672); `SleepBanner.shouldShow` + `StartupModel.sleepEvidence(for:)` wired in `AppShellView` at merge; pane unverified on screen until the hands-on pass |
| 7.5 | **Store leftovers** (slice-6 open items): migration `v004_user_table_metadata` — `user_table_meta(table TEXT PRIMARY KEY, created_at TEXT NOT NULL)` and `user_table_columns(table TEXT, name TEXT, type TEXT NOT NULL, created_at TEXT NOT NULL, PRIMARY KEY (table, name))`, backfilled from `sqlite_master`/`PRAGMA table_xinfo` for existing tables; `UserTables.createTable`/`promoteColumn`/`renameTable`/`deleteTable` keep them in sync; `declaredColumns` reads the metadata first (so `datetime` survives) and falls back to the PRAGMA; `UserTableInfo.createdAt`; `schema-v4.sql` fixture + `SchemaMigrator.latestVersion = 4` + `FlowStore.schemaVersion`; `RunRepository.runs(flowID:statuses:actionType:after:before:cursor:limit:)` with `RunCursor(startedAt, id)` paging (`(started_at, id) < (?, ?)` ordered `started_at DESC, id DESC`) — keep the old signature as a wrapper; `RuntimeEvent.executionStarted(ActionExecution, flowSlug:)` emitted by `ObservedRunStore.recordExecutionStarted` (console line too); `ActionTestResult` public memberwise init; tests for each | Sonnet | `p1/store-leftovers` | `Packages/FlowStore/Sources/FlowStore/{Migrations/Migrator,Migrations/V004UserTableMetadata,UserTables,RunRepository,FlowStore}.swift`, `Packages/FlowStore/Tests/FlowStoreTests/**`, `Packages/FlowServices/Sources/FlowServices/Runtime/{ObservedRunStore,RuntimeEvent}.swift`, `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime+UI.swift` (the init only), `Packages/FlowServices/Tests/FlowServicesTests/Runtime/ObservedRunStoreTests.swift` | ☑ merged 2026-10-01; FlowStore 126, FlowServices 126; metadata tables are `meta_user_tables` / `meta_user_table_columns` (outside `user_*`, refused by the query guard); `logicalType` reads them first; at merge the orchestrator made the FlowUI `RuntimeEvent` switches exhaustive and advanced the `ManualClock` between tied runs in three FlowServices tests (the cursor tie-breaks by id) |
| 7.6 | **⌘K without an open Flow** (slice-6 open item): `PaletteLauncher.shared` → `model.palette` everywhere; `AppModel`-level palette request (`model.palette.request: PaletteRequest?` or equivalent) so `CommandPalette` opens with Flows · Devices · Commands when `model.document == nil` (Actions group and find modes need a document and say so); `ShellMenuBindings` `.commandPalette`/`.findAcrossFlows` become `always`, `.findInFlow` stays document-bound; `ActionPaletteOverlay` → `PaletteOverlaySlot(model:)` that mounts with or without a document (the orchestrator swaps the `AppShellView` line); replace the `.canvasOptionsDidChange`/`.canvasCenterRequest` notifications with `EditorDocument` properties observed by `CanvasView` (the two observation lines only); drop the 250 ms wait in cross-Flow find in favour of centring when the canvas reports `viewportChanged`; tests updated | Sonnet | `p1/palette-anywhere` | `Packages/FlowUI/Sources/FlowUI/Palette/**`, `Packages/FlowUI/Sources/FlowUI/Shell/{ShellKeyCommands,ActionPalette}.swift`, `Packages/FlowUI/Sources/FlowUI/Canvas/CanvasView.swift` (observation lines only), `Packages/FlowUI/Sources/FlowUI/App/EditorDocument.swift` (palette/centre properties only), `Packages/FlowUI/Tests/FlowUITests/Palette/**` | ☑ merged 2026-10-01; 11 new tests (FlowUI 683); `AppShellView` mounts `PaletteOverlaySlot(model:)`; `CanvasView` observes `canvasOptionsVersion`/`centerRequest` with `withObservationTracking`, centre retried ≤ 2 s; ⌘K/⌘⇧F always enabled; unverified on screen |

**Wave 2** (after wave 1 is merged):

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 7.7 | Adopt 7.5 in the UI: runs drawer multi-status + `RunCursor` paging (drop the same-millisecond workaround) + live rows from `executionStarted` (no 1 s re-read of the live run); Data overview "Created" column from `UserTableInfo.createdAt`; tests | Sonnet | `p1/adopt-store-leftovers` | `Packages/FlowUI/Sources/FlowUI/Runs/**`, `Packages/FlowUI/Sources/FlowUI/Data/**`, matching tests | ☑ merged 2026-10-01; 13 tests (FlowUI 725); the 1 s tick no longer reads the store; `UserTableSummary.createdAt` (FlowStore) still means "oldest row" — the UI prefers `info.createdAt` (open item) |
| 7.8 | Docs: README "Using the app" (import, menu-bar mode, login item, keep-awake, exports), CHANGELOG slice-7 entries, DESIGN §10 (rows are real; status-item menu; banner evidence), PRD §16 Phase 2 bullet "Restore a backup" | Sonnet | `p1/docs-slice7` | `README.md`, `CHANGELOG.md`, `docs/DESIGN.md` (§10 only), `docs/PRD.md` (§16 only) | ☑ merged 2026-10-01; docs match the code ("Startup" + "Power" groups, "Keep awake" row); the import sheet's backup notice now says "a later release" |
| 7.9 | Integration (menu `.importFlow` ⌘⇧I + binding, `AppShellView` import/palette slots, empty-state "Import…", `xcodegen`, signed build), hands-on pass with Jorge (click list below), security review (no secrets in backup/diagnostics; redactor; drop/import of hostile files; status item cannot run disabled Flows), DECISIONS D-39–D-42 to Accepted, slice report | Fable | main | — | ☑ 2026-10-02: all eight branches merged and integrated; full local CI green — **FlowEngine 309 · FlowFormat 65 · FlowStore 126 · DeviceKit 123 · FlowServices 154 · FlowUI 736 = 1 513 tests**, coverage gate 100 %, swiftlint/check-imports/shellcheck clean, unsigned and signed builds; security sweep clean (notes below); **hands-on pass passed 2026-10-02** (all seven items; the exported files were inspected: no secret values, 2 masked, settings without coordinates); D-39–D-42 Accepted; one surprise fixed: turning Show in Dock off hid the window on Jorge's Mac, so the Dock toggle now re-activates the scene |

**Hands-on pass to request from Jorge after wave 1** (agents cannot see the screen): (1) Settings › General › Menu-bar
mode on → status item appears; close the window → process stays, status item "Open Sereno" reopens it; "Run Flow ▸"
runs an enabled Flow; (2) Show in Dock off → Dock icon gone, on → back; (3) Launch at login on → macOS "login item
added" notice, System Settings › Login Items lists Sereno; off removes it; (4) Export a Flow, delete it, File ›
Import… it back, map the Lamp in the sheet, confirm it opens disabled; drop the same file on the Flows list;
(5) Export everything… and Export diagnostics… → save panel, open the JSON, confirm no secret values; (6) Keep awake
on → `pmset -g assertions` lists Sereno; (7) close the lid for a minute → banner shows the sleep → wake pair and the
log shows `wake`.

## Phase 1 — slice 7b: polish (configuration forms, device-event ergonomics, logo)

Started 2026-10-02 at Jorge's request after the slice-7 hands-on pass ("the action configuration section could use a
very good clean up … across all device types"; "Lamp is now true / Was false · 2026-10-03T03:31:27Z" should read
"Lamp is now on" with a readable time; "what's this custom thing?"; a Device Event test shows the declared shape).
No ADR: nothing architectural changes; the UI rules are D-43 to D-47 (Proposed). The logo candidates are the
orchestrator's own work (`docs/brand/logo-candidates.html`, direction "Apple restraint meets a node-and-edge flow language").

Shared rules as in slice 7 (exclusive files; `swift test` on macOS; DESIGN tokens; previews; no app launches by
agents; conventional commits with the model's Co-Authored-By). `Packages/FlowUI/Sources/FlowUI/Devices/DeviceLabels.swift`
is owned by 7b.1; everyone else keeps calling `DeviceLabels.name(of:)` / `DeviceValueFormatter.format(_:for:)`,
which 7b.1 turns into thin wrappers over DeviceKit.

**Wave 1** (parallel):

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 7b.0 | D-43–D-47, this table; logo candidates page | Fable | main | `docs/DECISIONS.md`, `docs/PLAN.md`, `docs/brand/**` | ☑ 2026-10-02: five candidates (A–E), Jorge picked **B "Flow"** and then **B1 (quiet glow)** of four variations; masters `docs/brand/sereno-mark.svg` / `sereno-mark-mono.svg`; `AppIcon.appiconset` (iOS 1024 + Mac 16–512 @1x/@2x, rendered by headless Edge from `docs/brand/icon-render.html`); the status item uses the bundled mono template with the SF Symbol as fallback |
| 7b.1 | **Human names and values at the source** (D-43, D-44): DeviceKit `Capability.displayName` (the FlowUI table moves here; `custom` → "Vendor characteristic · XXXXXXXX"), `Capability.isVendor`, `CapabilityValueFormatter.text(_:for:)` (moved from FlowUI's `DeviceValueFormatter`, same outputs); Device Event payload adds `capability_name`, `value_text`, `previous_value_text` (`DeviceEventSource.fire`, `DeviceTriggerFire` doc comment) and `DeviceEventConfig`'s declared output shape lists them; FlowEngine `format_date` arity 0…1 — no pattern = local short date-time via `Date.FormatStyle(date: .abbreviated, time: .shortened)` in the current locale and time zone (pattern form unchanged, still `en_US`), `FilterSignatures` summary + `docs/TEMPLATE.md` + a note in ADR 0022, Template coverage stays 100 %; FlowUI `DeviceLabels`/`DeviceValueFormatter` delegate to DeviceKit (public API unchanged); tests in DeviceKit, FlowEngine, FlowUI | Opus | `p1/polish-event-payload` | `Packages/DeviceKit/Sources/DeviceKit/{Capability,CapabilityValueFormatter}.swift`, `Packages/DeviceKit/Sources/DeviceKit/Triggers/{DeviceEventSource,DeviceTriggerFire}.swift`, `Packages/DeviceKit/Tests/**` (new files), `Packages/FlowEngine/Sources/FlowEngine/Config/DeviceEventConfig.swift`, `Packages/FlowEngine/Sources/FlowEngine/Template/{Filters,FilterSignatures}.swift`, `Packages/FlowEngine/Tests/FlowEngineTests/Template/TemplateFilterTests.swift`, `Packages/FlowEngine/Tests/FlowEngineTests/Config/DeviceEventConfigTests.swift`, `docs/TEMPLATE.md`, `docs/adr/0022-*.md` (one note), `Packages/FlowUI/Sources/FlowUI/Devices/DeviceLabels.swift`, `Packages/FlowUI/Tests/FlowUITests/Devices/DeviceLabels*` | ☑ merged 2026-10-02; DeviceKit 132, FlowEngine 312; `format_date` default = month, day and time ("Oct 2 at 11:31 PM" en_US, year dropped), honours `env.timezone`; the no-pattern output follows the Mac's language and 12/24-hour setting |
| 7b.2 | **Live samples for trigger tests** (D-45): `AppRuntime.testAction` on a trigger with no recorded run builds a live sample — Device Event: the configured device's current value from `deviceHub` (`value` = current, `previous_value` = null, `changed_at` = now, plus the 7b.1 text fields once merged — until then compute them with `DeviceValueFormatter`-equivalent logic or leave them for integration, say which), Schedule: `{ "fired_at": next fire from the Scheduler's next-run computation, "schedule": config }`, Webhook: an example `{ method, path, headers, query, body }` with the configured path; new `ActionTestResult.InputSource.liveSample`; downstream actions whose predecessor is a trigger with no history also get the live sample; FlowUI `TestResultFormatting` caption "Input: live sample" and the `TestActionSheet` sentence; tests on `SimulatedBackend` (a seeded device value shows up in the sample) | Sonnet | `p1/polish-trigger-samples` | `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime+UI.swift` (test-input part), `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime+TriggerSamples.swift` (new), `Packages/FlowServices/Tests/FlowServicesTests/Runtime/AppRuntimeTriggerSampleTests.swift` (new), `Packages/FlowUI/Sources/FlowUI/Inspector/{TestResultFormatting,TestActionSheet}.swift`, `Packages/FlowUI/Tests/FlowUITests/Inspector/TestResult*` | ☑ merged 2026-10-02; FlowServices 163; keys match the real triggers (`scheduled_for`/`fired_at`/`mode`; webhook `path` = `/hooks/<path>`); the orchestrator added `capability_name`/`value_text`/`previous_value_text` to the device sample after 7b.1 |
| 7b.3 | **Pickers and the unmapped-device state** (D-43, D-46): `CapabilityPickerControl` items show `DeviceLabels.name(of:)` with the slug as secondary monospace text, vendor characteristics last under a "Vendor" group (add a sectioned/secondary-text variant to `PopupButton` if it lacks one — you own it); the device picker renders an unknown id that starts with `$device.` as a warning chip "Unmapped: <ref>" with the D-46 sentence and opens the picker on click, while a plain unknown id keeps today's "not in this Home" message; the capability picker with no known device offers the standard capabilities (never vendor ones) with names; `DeviceFlowDraft` (Create Flow from this device) generates the Notify title `{{ trigger.device.name }} is now {{ trigger.value_text }}` and body `Was {{ trigger.previous_value_text }} · {{ trigger.changed_at \| format_date }}` (fields land with 7b.1; templates are strings, so no compile dependency); tests | Sonnet | `p1/polish-pickers` | `Packages/FlowUI/Sources/FlowUI/Controls/Fields/PickerFields.swift`, `Packages/FlowUI/Sources/FlowUI/Controls/PopupButton.swift`, `Packages/FlowUI/Sources/FlowUI/Devices/DeviceFlowDraft.swift`, `Packages/FlowUI/Tests/FlowUITests/Controls/Picker*`, `Packages/FlowUI/Tests/FlowUITests/Devices/DeviceFlowDraft*` | ☑ merged 2026-10-02; `PopupItem.detail`/`section`; the device draft now yields trigger + Notify (it had no Notify before — the "is now true" text was hand-written); Vendor section is a native `Section` title |
| 7b.4 | **Configuration forms audit, all 11 types** (D-47): review every `FieldSchema` in `ActionSchemas` against the checklist and fix labels, help, placeholders, units, option names (`select` options get a title separate from the raw value — extend `FieldKind.Option` if needed), field order (most-used first, advanced last), visibility rules, and the empty/invalid messages; Device Action gets a value control chosen by the selected capability's `valueKind` (switch for booleans, number with unit and range for numbers, popup for enumerations, HSB fields for colour; falls back to the template field when the value is a `{{ }}` template or the capability is unknown) in a new `CapabilityValueField`; Condition rules show operator names ("is less than") with the raw operator secondary; Schedule shows a readable summary of the cron under the field ("Every day at 07:30"); Delay and timeout fields use the duration control with unit hints; HTTP Request groups URL/method/headers/body/auth with help on credentials; Notify shows the 7b.1/7b.3 example templates as placeholders; write `docs/research/2026-10-02-config-forms-audit.md` with a per-type before/after table; tests for the schema (every field has a label, help where the checklist requires, option titles) and the value control mapping | Opus | `p1/polish-forms` | `Packages/FlowUI/Sources/FlowUI/Inspector/{ActionSchemas,FieldSchema,InspectorFieldRow,InspectorFieldCoding,InspectorTemplateField,RulesEditor,RulesModel}.swift`, `Packages/FlowUI/Sources/FlowUI/Controls/FieldKind.swift`, `Packages/FlowUI/Sources/FlowUI/Controls/Fields/{BasicFields,ChipsAndDuration,FieldModels,CapabilityValueField}.swift`, `Packages/FlowUI/Tests/FlowUITests/Inspector/**` (not `TestResult*`), `Packages/FlowUI/Tests/FlowUITests/Controls/**` (not `Picker*`), `docs/research/2026-10-02-config-forms-audit.md` | ☑ merged 2026-10-02; FlowUI 794 after integration; at merge the orchestrator passed option secondaries into popup rows (`PopupItem.detail`) and made `InspectorBanner` use `InspectorFieldMessages` sentences with the field label ("Request URL is required."); debounce/transition stay ms number fields; new labels "Fires when", "Repeat", "Output", "Passes when" to be judged in the hands-on pass |

**Wave 2**: 7b.5 integration — ◐ 2026-10-02: all four merged; full local CI green (**FlowEngine 312 · FlowFormat 65 · FlowStore 126 · DeviceKit 132 · FlowServices 163 · FlowUI 794 = 1 592 tests**, gate 100 %, lint/imports/shellcheck clean, unsigned + signed builds) (order 7b.2, 7b.3, 7b.1, 7b.4), CHANGELOG written, app icon B1 shipped, status item follows the system appearance (the Catalyst host pins `NSApp.appearance`, so the template glyph was black on a dark menu bar); **waiting on Jorge's hands-on pass** (Device Event form, Notify text from a new device Flow, a trigger test, the Device Action value control, the new labels), then D-43–D-47 → Accepted — Fable. Hands-on 2026-10-29: items 1–6 passed (Dock icon, menu-bar glyph, Device Event form, device-Flow Notify text, live sample, Device Action value control); items 7–9 (Schedule summary, labels, export) and the D-43–D-47 acceptance follow with slice 7c.

## Phase 1 — slice 7c: hands-on fixes (started 2026-10-29)

Jorge's 7b hands-on pass (2026-10-29) raised six points: hide the sidebar and the inspector from the toolbar
(⌘1/⌘2 exist but have no visible control), the resize handles show an arrow cursor on Catalyst (D-28's
`col-resize` was never possible without the bridge), Notify's Title row is misaligned against Body, notifications
carry no app icon, the test-result resize handle sits below the "Test this action" button, and tray actions have
no tooltip. D-48–D-51 record the UI rules. The dimmed nodes in his screenshot are the run overlay (D-27): the last
run took the Condition's `true` branch, so the `false` branch did not execute and renders at
`CanvasRunStyle.dimmedOpacity` — by design, no change.

Shared rules as in slice 7b. **From 2026-10-29 22:40 agents do not launch the app at all** (Jorge: "why does Sereno keep opening up?"); they verify by tests, previews and the signed build, and the orchestrator names what is unverified by eye. Earlier in the slice agents could launch their own instance through
`open -n App/DerivedData/Build/Products/Debug-maccatalyst/Sereno.app --stderr /tmp/<task>.log --args --runtime-console`,
quit only their own PID, and touch no device.

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 7c.0 | D-48–D-51, this table | Fable | main | `docs/DECISIONS.md`, `docs/PLAN.md` | ☑ 2026-10-29 |
| 7c.1 | **Resize cursors on Catalyst** (D-28): `MacBridgeProtocol` v3 optional `setCursor(_ name: String)` ("arrow", "resizeLeftRight", "resizeUpDown") backed by `NSCursor` in the bundle; FlowUI `HostServices.setCursor(_: ResizeCursor?)` (+ `NoHostServices`); `ResizeHandle` asks for the cursor while hovering or dragging and restores the arrow after (re-assert on `onContinuousHover` moves because UIKit's pointer system resets `NSCursor` on movement; if that proves unreliable, a `UIPointerInteraction` on a hosting view is the fallback — say which shipped); ADR 0028 §3 note; a test that the handle asks for and releases the cursor through a recording `HostServices` | Opus | `p1/fix-resize-cursor` | `App/Shared/MacBridgeProtocol.swift`, `App/macOSBridge/MacBridge.swift`, `App/macOSBridge/CursorController.swift` (new), `App/Sereno/HostServices.swift`, `Packages/FlowUI/Sources/FlowUI/App/HostServices.swift`, `Packages/FlowUI/Sources/FlowUI/Shell/ResizeHandle.swift`, `Packages/FlowUI/Sources/FlowUI/Shell/AppShellView.swift` (environment injection only), `Packages/FlowUI/Tests/FlowUITests/Shell/ResizeHandle*`, `docs/adr/0028-*.md` (one note) | ☑ merged 2026-10-29 (`1ca304b`); NSCursor re-asserted on every `onContinuousHover` move held against UIKit in the real app (probe read `NSCursor.currentSystem`); wire names map to `columnResize`/`rowResize`; drag and row handles verified by unit tests only |
| 7c.2 | **Shell and inspector polish** (D-48–D-51): toolbar pane toggles with tooltips; template rows stacked; the footer handle moved to the footer's top edge above "Test this action" (the stored height now covers the whole footer; migrate the `ui.inspector.testResultHeight` default sensibly); tray and palette action tooltips via `.help`; tests for the toolbar commands, the row-layout rule and the tooltip text | Sonnet | `p1/fix-shell-polish` | `Packages/FlowUI/Sources/FlowUI/Shell/ShellToolbar.swift`, `Packages/FlowUI/Sources/FlowUI/Canvas/Tray/ActionTrayView.swift`, `Packages/FlowUI/Sources/FlowUI/Palette/CommandPalette.swift` (tooltip only), `Packages/FlowUI/Sources/FlowUI/Inspector/{InspectorFieldRow,InspectorFooter,InspectorMetrics}.swift`, `Packages/FlowUI/Sources/FlowUI/Inspector/ActionInspector.swift` (footer placement only), `Packages/FlowUI/Tests/FlowUITests/Shell/ShellToolbar*`, `Packages/FlowUI/Tests/FlowUITests/Inspector/InspectorFieldRow*`, `Packages/FlowUI/Tests/FlowUITests/Inspector/InspectorFooter*` | ☑ merged 2026-10-29 (`bf2e5f1`); FlowUI 804; the footer grows its handle only while a result shows (natural height otherwise); `footerDefault` 360 / `footerMin` 240 |
| 7c.5 | **Tray hover card** (D-52, replaces the tray's `toolTip` from 7c.2): `TrayHoverCard` SwiftUI view (icon tile as the inspector header draws it, name + category, description, hint) hosted by `CanvasContainerView` in a `UIHostingController` overlay right of the rail; `ActionTrayView` reports hover enter/move/exit per tile through a callback with the tile's frame; a pure `TrayHoverSchedule` (enter → show after 250 ms, switch tile while shown → immediate, exit/click/drag/⎋ → hide) with tests; the palette rows keep their `.help`; previews | Opus | `p1/tray-hover-card` | `Packages/FlowUI/Sources/FlowUI/Canvas/Tray/{ActionTrayView,TrayHoverCard,TrayHoverSchedule}.swift`, `Packages/FlowUI/Sources/FlowUI/Canvas/Controller/CanvasContainerView.swift`, `Packages/FlowUI/Tests/FlowUITests/Canvas/TrayHover*` | ☑ merged 2026-10-29 (`61161c2`); FlowUI 823; one hover recognizer on the rail (moves between tiles are `moved`, gaps keep the card), `ActionIconTile` extracted from the inspector header for reuse; description uses the 11 pt `subtitle` token (no 12 pt token); not seen on screen by the agent (Screen Recording denied) — Jorge\'s pass |
| 7c.6 | **Agent guidance files**: root `CLAUDE.md` (map, layering, rules, where to read next; `AGENTS.md` symlink) by the orchestrator; per-directory `CLAUDE.md` for each package, `App/`, `scripts/`, `docs/` written from the code (purpose, layering, map, invariants, extension recipes, tests, gotchas, read next; ≤ 120 lines, every named symbol verified to exist) | Fable (root), Sonnet ×2 | `p1/claude-md-core` (FlowEngine, FlowFormat, FlowStore, DeviceKit), `p1/claude-md-app` (FlowServices, FlowUI + `FlowUI/Sources/FlowUI/Canvas`, App, scripts, docs) | new `CLAUDE.md` files only | ☑ merged 2026-10-29 (`652e467`, `b89d288`); root `CLAUDE.md` + `AGENTS.md` symlink + 10 directory files; the audit found the code/doc disagreements listed under "Open items surfaced in slice 7c" (ADR 0016 graph fixed, two stale comments fixed, README layout fixed) |
| 7c.7 | **Inspector overflow and footer alignment** (D-54; Jorge's screenshot: Device Action with a long raw `homekit:` id pushed the inspector past the window, no horizontal scroll, "Test this action" and the footer rows shifted right; Condition aligned fine): chips, summaries and messages in the device picker truncate in the middle; the form content is clamped to the pane width (`ActionInspector` GeometryReader) and clipped; `InspectorFooter` gets `.frame(maxWidth: .infinity, alignment: .leading)`; audit every control under `Controls/Fields` for an unbounded width (long template chips, popup titles, capability names); **and find why the Lamp shows as a raw id with "Some selected devices are not in this Home"** on a duplicated Device Action (`device_action_copy`, config `device_ids`) while the export resolved `$device.lamp` fine — reproduce with a test over `UnmappedRef.messages`/`DeviceListing` and the `device_ids` coding path, fix the cause; tests | Opus | `p1/fix-inspector-width` | `Packages/FlowUI/Sources/FlowUI/Controls/Fields/{PickerFields,PickerFields+Unmapped,FieldModels,BasicFields,ChipsAndDuration}.swift`, `Packages/FlowUI/Sources/FlowUI/Inspector/{ActionInspector,InspectorFooter,InspectorFieldCoding,InspectorFieldRow}.swift`, `Packages/FlowUI/Tests/FlowUITests/Controls/**`, `Packages/FlowUI/Tests/FlowUITests/Inspector/Inspector{Footer,FieldCoding,FieldRow}*` | ☑ merged 2026-10-29 (`1aa6267`); root cause was not a picker bug: `InspectorView` snapshotted `hub.devices()` before HomeKit connected (~8 s after launch) and never reloaded, so every selected id read as "not in this Home"; `InspectorView.reloadKey` now includes `status.deviceCount`, an empty device list reports nothing missing, chips elide in the middle (`MiddleElision`, 32 chars), the inspector column is clamped to the pane width and clipped, the footer is leading-aligned; FlowUI 829 on the branch; not seen by eye (agents no longer launch the app) |
| 7c.8 | **Instant hover card, faster tooltips** (D-53): `TrayHoverSchedule` shows on `entered`/`moved` at once (keep the command shape; `delay` becomes zero or the schedule path goes away — tests follow); the App registers `NSInitialToolTipDelay` = 250 (ms) in `UserDefaults.standard.register(defaults:)` at launch and the agent verifies in its own instance whether a `.help` tooltip now appears faster (report yes/no; no code fallback in this task) | Sonnet | `p1/fix-hover-speed` | `Packages/FlowUI/Sources/FlowUI/Canvas/Tray/TrayHoverSchedule.swift`, `Packages/FlowUI/Sources/FlowUI/Canvas/Controller/CanvasContainerView.swift` (timer path only), `Packages/FlowUI/Tests/FlowUITests/Canvas/TrayHoverScheduleTests.swift`, `App/Sereno/SerenoApp.swift` or `App/Sereno/AppDelegate.swift` (one `register(defaults:)` call) | ☑ merged 2026-10-29; the schedule has no timer any more (FlowUI 818, five timer tests removed); `NSInitialToolTipDelay` registered but **unmeasured** — synthetic hover never produced a tooltip window in either build, so Jorge\'s hover on the sidebar toggle decides; fallback is the hover-card treatment for toolbar and palette rows |
| 7c.3 | Notification icon — 2026-10-29: `killall NotificationCenter` did not help; LaunchServices held 36 registrations of `com.jorgecastro.sereno`, 34 for deleted worktree builds; the orchestrator unregistered all but the main Debug build, re-registered it with `lsregister -f`, and restarted `usernoted` and NotificationCenter. Second cleanup 2026-10-30: 3 worktree builds had registered after the first one; unregistered again (1 remains), services restarted; retest pending. Durable fix: `build-app.sh` now unregisters a worktree product (see 7d.4) | Fable | main | — | ◐ |
| 7c.9 | **Palette hover and Energy settings link** (D-56; Jorge hands-on 2026-10-29): palette rows highlight on pointer hover through the one `model.highlighted` (`PaletteModel.highlight(index:)`, `onContinuousHover`, hover does not auto-scroll); "Open Energy settings" now opens `com.apple.Battery-Settings.extension` (macOS 26 Battery/Energy pane), falling back to Energy Saver then the Settings app (`SystemSettingsLink.energyChain`, `firstOpened`) | Sonnet | `p1/fix-palette-hover` | `Packages/FlowUI/Sources/FlowUI/Palette/CommandPalette.swift`, `Packages/FlowUI/Sources/FlowUI/Palette/PaletteModel.swift`, `Packages/FlowUI/Sources/FlowUI/Shell/FirstLaunchView.swift`, `Packages/FlowUI/Tests/FlowUITests/Palette/PaletteHighlightTests.swift`, `Packages/FlowUI/Tests/FlowUITests/Shell/ShellLogicTests.swift`, `docs/DECISIONS.md`, `docs/PLAN.md` | ☑ merged 2026-10-29 (`9841709`); Battery pane id confirmed by opening it (`com.apple.Battery-Settings.extension`, one pane for laptops and desktops); FlowUI 827; palette hover not seen by eye |
| 7c.4 | Integration: merge `--no-ff`, swiftformat, full CI, signed build, CHANGELOG, DESIGN §8 row rule for D-48, hands-on items 7–9 + the six fixes, D-43–D-51 → Accepted | Fable | main | — | ☑ closed 2026-10-30 after Jorge's retest. Passed: Device Action inspector stays inside the window and shows "Lamp" by name within 10 s, tray hover card instant, sidebar-toggle tooltip delay, ⌘3 drawer, ⌘K palette hover highlight, "Open Energy settings" lands on Battery; D-43–D-56 → Accepted. Leftovers moved to slice 7d: inspector footer label alignment (7d.3) and the notification icon (7c.3, 7d.4); new asks D-58 (7d.1) and D-59 (7d.2) |

### Open items surfaced in slice 7c (CLAUDE.md audit, 2026-10-29)

- `Fixtures/devices.json` and `Packages/DeviceKit/Tests/DeviceKitTests/Resources/devices.json` are byte-different
  copies with identical content; no test keeps them in sync (FlowFormat has one for its fixtures).
- FlowFormat's hand-written decoder never runs `flow.v1.schema.json`; the only schema test checks the file loads,
  so the two can drift.
- `devices_cache` and `device_state_log` exist in the FlowStore schema and nothing reads or writes them.
- ADR 0026 §5 names `SecretStore` methods `get/set/delete`; the code has `secret(named:)`, `setSecret(_:named:)`,
  `deleteSecret(named:)`, `names()`. The `SecretStore` doc comment still shows `{{ credentials.<name> }}` where the
  runtime resolves `$credential:<name>`.
- `scripts/perf-canvas.sh` still accepts `--renderer drawn|both` although ADR 0015 removed the drawn renderer.
- `FlowUI/JSON/JSONControls.swift` has a guarded `#elseif canImport(AppKit)` clipboard fallback (unreachable on
  Catalyst); ADR 0016 says FlowUI never imports AppKit.
- `MacBridge.bridgeVersion` is the marketing/build string, not the "v2/v3" API level ADR 0028 §3 implies; hosts
  feature-test optional members. `App/project.yml` lists only FlowUI and DeviceKit (FlowServices is transitive).
- README "Repository layout" says `.github/` is "landing in this slice".
- `TemplateEditTimeTests` "10 000 parse + render passes finish in under 2 s" (FlowEngine) took 2.3 s while a signed build ran in parallel and 1.3 s alone: a wall-clock perf assertion in the unit suite; consider a looser bound or a separate perf target.

## Phase 1 — slice 7d: hands-on fixes II (started 2026-10-30)

Jorge's 7c retest (2026-10-30) passed every item except two leftovers: the inspector footer rows "On error" and
"Timeout" have indented labels (right-aligned label column) while the content above is leading-aligned, and the
notification banner still shows no app icon (LaunchServices again held 4 registrations of `com.jorgecastro.sereno`,
3 from agent worktree builds). New asks: a toolbar toggle for the runs & events drawer (D-58) and action icons in the
⌘K palette rows (D-59). Shared rules as in slice 7c: agents never launch the app.

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 7d.1 | **Drawer toolbar toggle** (D-58) | Opus | `p1/fix-shell-polish` | `Packages/FlowUI/Sources/FlowUI/{Shell/ShellToolbar,Shell/AppShellView,Shell/DrawerSlot,Palette/CommandPalette,Palette/PaletteModel,Inspector/InspectorFooter,Inspector/InspectorFieldRow,Inspector/ActionIconTile}.swift` + tests | ☑ `bf165d0` |
| 7d.2 | **Palette action icons** (D-59) | Opus | `p1/fix-shell-polish` | as 7d.1 | ☑ `bf165d0` |
| 7d.3 | **Inspector footer label alignment** ("On error", "Timeout" leading-aligned like the content above) | Opus | `p1/fix-shell-polish` | as 7d.1 | ☑ `bf165d0` |
| 7d.4 | **Notification icon**: LaunchServices hygiene in `scripts/build-app.sh` (worktree builds are unregistered, `--register` opts out), docs close-out for 7c, 7d and 8a | Sonnet | `p1/docs-7c-close` | `docs/{DECISIONS,PLAN,DESIGN,CLAUDE}.md`, `docs/adr/{0030-device-event-log,README}.md`, `CHANGELOG.md`, `scripts/{build-app.sh,CLAUDE.md}`, `CLAUDE.md` | ☑ |
| 7d.5 | Integration: merge `--no-ff`, swiftformat, full CI, signed build, CHANGELOG entries for D-58/D-59, D-58/D-59 → Accepted after Jorge's retest, notification icon retest | Fable | main | — | ☑ merged `bf165d0`; hands-on passed 2026-10-31 (Built-in Device events, query mode, Advanced settings, drawer toggle, palette icons, label alignment, sleep banner hidden on AC, notification icon, diagnostics block) |
| 7d.6 | Leading-aligned inline labels app-wide (D-60) | Sonnet | `p1/fix-row-alignment` | `Controls/Rows.swift`, `Inspector/InspectorFooter.swift`, Controls and footer tests, DESIGN §8, DECISIONS, PLAN, CHANGELOG | ☑ merged 2026-10-30 (ee99083); FlowUI 855 |
| 7d.7 | Sleep banner reads the power settings (bridge `IOPMCopyActivePMPreferences` + power source; ADR 0028 §5 note; D-61) | Opus | `p1/sleep-awareness` | `App/macOSBridge/PowerObserver.swift`, `App/Shared/MacBridgeProtocol.swift`, `App/Sereno/HostServices.swift`, `Packages/FlowUI/Sources/FlowUI/App/HostServices.swift`, `Shell/FirstLaunchView.swift`, `Settings/StartupModel.swift`, Settings tests, `docs/adr/0028` | ☑ merged 2026-10-30 (b41fa86); FlowUI 867; SPI via dlsym, see open items |
| 7d.8 | Esc closes the ⌘K palette on Catalyst (bare ⎋/↩ shell buttons removed while a palette is up; cancelAction button in PaletteOverlay) | `Shell/ShellKeyCommands.swift`, `Palette/CommandPalette.swift`, tests | Opus | ☑ `260051c` |

## Phase 1 — slice 8a: device event log (started 2026-10-30)

ADR 0030 (Accepted 2026-10-30) and D-57 (Proposed).
Records every `DeviceEvent` into the existing `device_state_log` and fills
`devices_cache`; shows both in a read-only "Built-in" group of the Data tab. Shared rules as in slice 7c; agents do
not launch the app. Started and merged 2026-10-30 (see "Decisions needed from Jorge").

| # | Task | Model | Branch | Files | Status |
|---|------|-------|--------|-------|--------|
| 8a.1 | **Store layer**: migration v005 (`previous`, `kind` on `device_state_log`, view `builtin_device_events`), `DeviceLogRepository` (append batch, query, `devices_cache` upsert), `prune(olderThan:maxBytes:)` in the `RunRepository+Retention.swift` pattern, settings keys `device_log.enabled`, `device_log.retention_days`, `device_log.max_bytes`, `device_log.excluded_capabilities`, `schema-v5.sql` fixture, tests | Opus | `p1/device-log-store` | `Packages/FlowStore/Sources/FlowStore/Migrations/{Migrator,V005DeviceLog}.swift`, `Packages/FlowStore/Sources/FlowStore/DeviceLogRepository*.swift`, `Packages/FlowStore/Sources/FlowStore/SettingsKeys.swift`, `Packages/FlowStore/Tests/FlowStoreTests/Fixtures/schema-v5.sql`, `Packages/FlowStore/Tests/FlowStoreTests/{SchemaFixtureTests,MigrationTests,DeviceLog*}.swift` | ☑ `cb010e0` (FlowStore 143 tests) |
| 8a.2 | **Recorder**: `DeviceEventRecorder` actor (subscribe to `DeviceHub.events()`, buffer, flush every 1 s or 200 rows in one transaction, drop counter), `devices_cache` writer on add/remove and device-list refresh, `AppRuntime.start` wiring, retention pass, diagnostics counter (number only), tests with `SimulatedBackend` | Opus | `p1/device-log-recorder` | `Packages/FlowServices/Sources/FlowServices/DeviceLog/DeviceEventRecorder.swift` (new), `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime.swift` (start and retention only), `Packages/FlowServices/Sources/FlowServices/Diagnostics/DiagnosticsReport*.swift`, `Packages/FlowServices/Tests/FlowServicesTests/DeviceLog*` | ☑ `cd44fee`, `8aa88e8` (FlowServices 181 tests) |
| 8a.3 | **Data tab and settings**: "Built-in" group above the user tables, read-only grid with filters, export and query mode, query allowlist admitting `builtin_device_events` besides `user_*`, hide write/rename/delete/promote for built-ins, Settings UI for the three keys, tests | Sonnet | `p1/device-log-ui` | `Packages/FlowStore/Sources/FlowStore/UserTables+Query.swift` (allowlist only), `Packages/FlowUI/Sources/FlowUI/Data/{DataModel,DataOverviewView,DataTableView,DataView}.swift`, `Packages/FlowUI/Sources/FlowUI/Settings/{AdvancedPane,SettingsModel}.swift`, `Packages/FlowUI/Tests/FlowUITests/Data/DeviceLog*`, `Packages/FlowStore/Tests/FlowStoreTests/UserTablesQueryTests.swift` | ☑ `a6abc0a` (FlowUI 854 tests) |
| 8a.4 | **Docs**: PRD §9.1 note (columns, view, retention keys), DESIGN §10 final wording, CHANGELOG, README Data section, `docs/CLAUDE.md` D-NN counter, D-57 → Accepted when Jorge agrees | Sonnet | `p1/device-log-docs` | `docs/PRD.md`, `docs/DESIGN.md`, `docs/DECISIONS.md`, `docs/CLAUDE.md`, `CHANGELOG.md`, `README.md` | ☑ this commit; D-57 stays Proposed until Jorge sees it |
| 8a.5 | Integration: merge `--no-ff`, swiftformat, full CI, signed build, security review (no names in logs, values only, drop counter is a number), hands-on, ADR 0030 → Accepted | Fable | main | — | ☑ hands-on passed 2026-10-31 |
| 8a.6 | D-62: capability chip picker for exclusions (ToggleChip) | `Settings/AdvancedPane.swift`, `Settings/SettingsModel.swift`, `Controls/Chips.swift`, SettingsTests | Sonnet | ☑ `c0002e0` |

### Open items surfaced in slice 8a

- Settings › Advanced "Prune now" reports runs only; `AppRuntime.pruneAll()` also prunes the log, but the text
  does not say so.
- `DeviceLogRepository.devices(includingRemoved:)` has no UI yet; removed devices are invisible outside the database.
- If HomeKit returns a partial but non-empty list after `connectAll`, the missing devices are marked removed until
  their next `deviceAdded` (unverified against a real Home).
- `DeviceEventSource` still seeds `previous` from its in-memory cache, not from the log.
- `DeviceLogRepository.oldestRows(freeing:)` walks rows in Swift; a window-function query would be cheaper on a
  512 MB log.
- The Data tab stats refresh interval is a `Duration` constant (`DataModel.statsRefreshInterval`), not a token.
- Data tab latency: rows appear up to 5 s after an event because the tab polls (`DataModel.statsRefreshInterval`);
  the recorder flushes within 1 s. Proposed: a flushed signal from `DeviceEventRecorder` that `DataModel` listens to,
  coalesced, so the table reloads ~1 s after the event. Awaiting owner go.
- Dashboards: owner asked (2026-10-31) for Grafana-style custom dashboards (SQL panel + visualisation, drag grid).
  Estimate: MVP 2 orchestrated days (section, `sereno.dashboard` document, 12-column grid, stat/table/bar/line via
  Swift Charts), 2–3 more for time range, thresholds, gauge, import/export. Needs ADR 0031 and D rows first;
  awaiting owner go.
- Resolved 2026-10-30 (7d.6, D-60): Jorge chose leading-aligned inline labels app-wide; `LabeledRow` now matches
  the footer.

## Phase 1 — slice 8: dashboards and humidity dogfood (designed 2026-10-31)

ADR 0031 (dashboards) and ADR 0032 (sensor history), both Proposed; D-63 to D-69 proposed below, to be appended
to `docs/DECISIONS.md` and written into DESIGN §14 (new) and §10 by task 8.10 after this design merges. Shared
rules as in slice 7c: agents never launch the app; the owner's Home and database are real. Wave 1 is the agreed MVP
(≈ 2 orchestrated days); wave 2 is the Grafana-like layer (≈ 2–3 days). File lists are exclusive per task; the
long ones are spelled out under "Exclusive file lists". Nothing starts before Jorge accepts the two ADRs and the
PRD edits listed in ADR 0031.

### Wave 1 — MVP

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| 8.1 | Model and grid math: `Dashboard`, `Panel`, `GridLayout`, tests (ADR 0031 §1) | list A | Opus | ☑ `40eb849` |
| 8.2 | Store: migration v006, `DashboardRepository`, table retention, `tablesRead`, deadline | list B | Opus | ☑ `0112d3c` |
| 8.3 | Format: `DashboardDocument`, `DashboardValidator`, tests (ADR 0031 §2) | list C | Sonnet | ☑ `9a75ead` |
| 8.4 | Runtime seam: `AppRuntime+Dashboards`, user-table retention in `pruneAll()` | list D | Opus | ☑ `f9928f9`+`95c53bd` |
| 8.5 | Section shell: `AppSection.dashboards`, sidebar row, breadcrumb, toolbar, undo (D-63) | list E | Opus | ☑ `145924c`+`e8e8609` |
| 8.6 | Grid view: drag, resize, keyboard, float-up preview, metrics tokens (D-64) | list F | Opus | ☑ `e201323` |
| 8.7 | Panels: runner, `PanelData`, `ChartBucketer`, stat/table/bar/line, refresh (D-65, D-67) | list G | Opus | ☑ `8533c48` |
| 8.8 | Panel editor sheet: title, SQL + autocomplete, preview, refresh, options (D-66) | list H | Sonnet | ☑ `061fa7b`+`638e9f1` |
| 8.9 | Data tab Retention… per table, overview column, Prune now text (D-68, ADR 0032 §3) | list I | Sonnet | ☑ `ea4b830` |
| 8.10 | Device Event `device_id: "any"`: config, source, picker, subtitle, tests (ADR 0032 §2) | list J | Opus | ☑ `1162f02` |
| 8.11 | Sample Flow, Fixtures README, DESIGN §14/§10, D rows, CHANGELOG, approved PRD edits | list K | Sonnet | ☑ docs `570745d`, PRD `2600b0d`, sample Flow this commit |
| 8.12 | Integration: merge `--no-ff`, swiftformat, Charts import rule, CI, signed build, security | — | Fable | ☑ `aeb7f04` |
| 8.12b | Dashboards list page above Flows, Add dashboard sheet, primary Add button (D-72, D-73); reopen last dashboard | list E | Opus/Sonnet | ☑ `3f62e97`, `7caefa2`, `1a687fa` |

**Wave 1 follow-ups (2026-11-04)**

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| 8.21 | Larger panel editor sheet (960 × 720, ten-row SQL editor, taller preview) (D-66 amended) | list F (editor files), tokens | Sonnet | ☑ `ab9b21c`, merge `46aa5d0` |
| 8.22 | Add table from CSV: RFC 4180 decode, column type inference, 20-row preview, bulk insert in one transaction (D-74) | FlowStore transfer + inference, Data sheets | Opus | ☑ `cb602d0`, merge `70a4ce9`; fix `e35e49b`, merge `8e7ea21` |
| 8.23 | Run now uses the live trigger sample (proposal in the open items below) | AppRuntime+UI | Opus | ⏸ owner |

Also landed 2026-11-04 (no table row):

- User table column growth (`33e6226`, merge `f04f555`): a generated column and index are added when a key first
  arrives with a scalar value; PRD §9.3 updated (`4935fe6`, merge `602f14f`).
- Data overview is one flat list with a Built-in pill (D-75; `c6feaee`, merge `867f260`).
- SQL autocomplete popover height fix: it no longer collapses to a strip in the panel editor sheet (`4786f40`,
  merge `5d901a3`).
- UI pass consistency batch (`5578ea5`, merge `3f2fcfc`): Add device, relative times, HomeKit button, picker
  titles, credentials count.
- Table panel content pinned top-leading (`22aaa0d`, merge `78f1f86`).
- One Esc closes the command palette (`5fb4261`, merge `2a903cb`; `EscapeAwareTextField`).

### Wave 2 — Grafana-like

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| 8.13 | Time range: presets + custom, `:from`/`:to`/`:bucket_seconds` by name, picker (D-70) | list L | Opus | ☑ 2026-11-12 (D-119, owner's decisions): eight presets + Custom… per dashboard, saved at once; `:from`/`:to`/`:bucket_seconds` bound by name in FlowStore; "No time range" marker; editor Time range row. `TimeRange.swift` landed in FlowUI, the stored shape in FlowFormat (`DashboardTimeRange`) |
| 8.14 | Stat thresholds and colours, units and decimals, gauge | list G | Opus | ⏸ |
| 8.15 | Series by column, legend, hover values, SQL-side bucketing | list G | Opus | ☑ 2026-11-14 (D-120, owner approved "build it please"): hover guide, dots and callout on line, highlight and callout on bar (`HoverIndex.swift`, `ChartHover.swift`); own legend with click-to-hide (`ChartLegend.swift`); `series_by` on line and bar options (grouped side-by-side bars), the editor's Series by popup, the humidity line sets `room`; ⌘D (Edit › Duplicate, `ShellMenuBindings.bindDuplicate`) duplicates the selected panel; table panels and the editor's Rows grid draw the first 200 rows. SQL-side bucketing was already in 8.13 (`:bucket_seconds`, D-119). Beyond list G: `Palette/ShellMenuBindings.swift`, `Grid/GridGeometry.swift` (comment only), `DashboardModel.swift`, `Editor/{PanelOptionsForm,PanelEditorModel,PanelPreviewPane}.swift` |
| 8.16 | Multiple dashboards: list popup, New, Rename, Duplicate, Delete; panel duplicate | list E | Sonnet | ☑ `3f62e97` (pulled into wave 1 as the list page, D-72; the panel-duplicate half landed in 8.12 `aeb7f04`) |
| 8.17 | Import/export: menu items, import sheet accepts `sereno.dashboard`, backup carries it | list M | Opus | ☑ 2026-11-15 `p1/dashboard-import` (D-127, owner: "Go on the dashboard components."): File › Import… / Export… (titles without "Flow"; ⌘⇧E exports the open dashboard in Dashboards) and ⌘V on the Dashboards list page; the sheet (`Import/DashboardImportPlan.swift`) lists tables read, warns per missing `user_*` table and refuses a panel naming a table outside the allowlist (`FlowFormat.DashboardSQL`, also in `DashboardValidator` and so `sereno-validate`); Replace / Import as copy; `sereno.backup` v2 with `dashboards` (v1 still reads); dashboard exports redacted; the skill writes dashboards (SKILL.md §9, `references/dashboards.md`, two examples equal to the app's exports). `App/Sereno/MenuBar.swift` needed no change. Settings › Advanced's backup saves the open dashboard's pending edits first (as it already did for the open Flow) and its note reads "Backup ready: N Flows, M tables, K dashboards, <size>" (`Settings/ExportModel.swift`); `Packages/FlowUI/CLAUDE.md`'s Import row covers dashboards. No open items |
| 8.18 | Store-write refresh: Store `executionFinished` reloads panels reading that table | lists G, D | Opus | ⏸ |
| 8.19 | "New Flow from sample…" in the palette and the Flows empty state (D-69) | list N | Sonnet | ⏸ |
| 8.20 | Docs close: ADRs and D rows → Accepted after hands-on, CHANGELOG, README | docs | Sonnet | ⏸ |
| 8.21 | App-styled date-time picker for the custom time range (D-121); preset titles without a space | `Controls/Fields/DateTimeField.swift`, `CalendarPopover.swift`, `CalendarMonth.swift`, `Dashboards/CustomRangeSheet.swift` | Opus | ☑ 2026-11-14 |
| 8.22 | Dash follow-ups (owner, 2026-11-14): coarser `:bucket_seconds` when a bucketed chart is truncated, with a "2-h buckets" footer; device-log panels re-run at most once per 10 s (D-119 notes) | `Dashboards/Panels/PanelBucketLadder.swift`, `PanelRunner.swift`, `PanelCardView.swift`, `TimeRange.swift`, `Editor/PanelEditorModel.swift`, `PanelPreviewPane.swift`, `Theme/DesignTokens.swift` | Opus | ☑ 2026-11-14 |
| 8.24 | ADR 0036 (Proposed): `sereno-flows` Claude skill (`.claude/skills/sereno-flows/`, references generated from Config and TEMPLATE, five validated examples), `sereno-validate` command (`DocumentReport` in FlowFormat), ⌘V on the Flows list imports a pasted document (D-122, Proposed). Owner: "a sereno claude skill to help create flows … command v (paste) it and have a valid flow" | ADR 0036, `.claude/skills/sereno-flows/**`, FlowFormat `Package.swift` + `Sources/sereno-validate/` + `DocumentReport.swift`, FlowUI `App/AppModel+Import.swift`, `Import/ImportSlot.swift`, `Import/ImportPlan.swift`, `Shell/ShellKeyCommands.swift`, README, CONTRIBUTING | Fable | ☑ 2026-11-14, merge `fd32730`; Edit › Paste follow-up below the table |
| 8.25 | Panel card "…" menu as the app's own menu with one-letter keys while open: E edit, D duplicate, ⌫ delete, ↑ ↓ ↩ ⎋ (D-123, Proposed; owner, 2026-11-14) | `Dashboards/Panels/PanelCardView.swift`, `PanelMenu.swift`, `Controls/Menu/AppMenu.swift`, `Controls/TableFilter/TableHeaderMenu.swift` (surface only), `Theme/DesignTokens.swift` | Opus | ☑ 2026-11-14 `p1/panel-menu`: menu in `.appMenuHost()` around the grid (`Grid/DashboardGridHost.swift`), focus back to the grid on close (`Grid/DashboardGridView.swift`); no popover fallback |
| 8.26 | Built-in "Flow runs" and "Flows" tables for Data and dashboards (migration `v010_flow_runs_views`: `builtin_flow_runs`, `builtin_flows`; their tables admitted only through the views), `DashboardRefreshSignal.flowRuns` on every finished run in the 10 s window, "Automation health" sample panels (`Dashboard.automationHealthPanels`). Owner, 2026-11-15: "Do it right now. Build this functionality please." D-57 note 2026-11-15, ADR 0031 §3 / §6 notes | FlowStore `Migrations/V010FlowRunsViews.swift`, `Migrator.swift`, `UserTables+Query.swift`, `UserTables+QueryDeadline.swift`; FlowServices `AppRuntime+Dashboards.swift`; FlowEngine `Dashboard+Samples.swift`; FlowUI `Data/BuiltInTable.swift`, `DataModel+BuiltIn.swift`, `SQLAutocomplete.swift`, `Dashboards/Panels/PanelRunner.swift` | Opus | ☑ 2026-11-15 `p1/flow-runs-table`. Its three open items (overview rows, the button, the empty text) were done or replaced in 8.27 |
| 8.27 | "Automation health" ships as a dashboard seeded once beside Home, an ordinary editable and deletable row, never recreated (`Dashboard.automationHealth`, `DashboardStore.seedAutomationHealth`, setting `dashboards.seeded.automation_health`; no "Add automation health panels" button); Data overview rows for Flow runs and Flows (`DataModel.runViewSummaries`), their empty-grid text and autocomplete row counts. Owner, 2026-11-15: "We should ship the dashboard with the app but maybe let's ignore the built in? People can edit delete if they want." D-124, ADR 0031 §3 note 2026-11-15 (8.27) | FlowEngine `Dashboard+Samples.swift`; FlowStore `SettingsKeys.swift`; FlowServices `AppRuntime+Export.swift`; FlowUI `Dashboards/DashboardStore.swift`, `DashboardListModel.swift`, `DashboardModel.swift`, `Data/DataModel.swift`, `DataModel+BuiltIn.swift`, `DataGrid.swift`, `BuiltInTable.swift` | Opus | ◐ 2026-11-15 `p1/builtin-dashboard`. The seed flag is in `AppRuntime.exportedSettingKeys`, so a backup carries it; nothing restores a backup's settings or dashboards yet, so it matters once a restore exists. The panel editor's autocomplete gives each built-in view its own row count (`DashboardModel.schema`) |
| 8.28 | No layout mode on dashboards: the grip and resize corner show on hover and on the selected panel and always work; arrows move / ⇧-arrows resize the selection at any time; "Edit layout" button and ⌘⌥E removed. Owner, 2026-11-15: "Is there any way to just make this the default? Show the icon to click and drag so people whenever they want they can resize or edit the panels." D-125 (Proposed) | FlowUI `Dashboards/DashboardToolbar.swift`, `DashboardDocument.swift`, `DashboardModel.swift`, `Grid/*`, `Panels/PanelCardView.swift`, `PanelPreviews.swift`, `Palette/ShellMenuBindings.swift`, `MenuCommand.swift`, `KeyboardMap.swift`, `Controls/PopupButton.swift` | Opus | ◐ 2026-11-15 `p1/direct-layout`. `MenuCommand.toggleEditLayout` (View › Edit Layout, ⌘⌥E) and its keyboard-map row are gone. The toolbar's three controls are 28 pt (`DashboardToolbar.controlDensity`): `PopupButton` takes an optional `ControlDensity` (`nil` keeps the 24 pt `Metrics.popupFieldHeight` for every other popup) |
| 8.29 | The window reopens at its last size, position and full screen (AppKit frame autosave through the bridge, v5 `restoreWindowFrame` + `bridgeWindowFullScreenChanged`, `ui.window.fullScreen`); the opening canvas fit follows the canvas's size until the user zooms or pans, ⌘0 follows again, otherwise a resize keeps zoom and centre (`CanvasFitFollow`, `CanvasViewport.recentred`). Owner, 2026-11-15: "when I make the app full screen or just bigger, it doesn't adjust the flow size/zoom." … "Yes remember the window size." D-126 (Proposed), ADR 0028 §3 note | `App/Sereno/ContentView.swift`, `HostServices.swift`, `App/Shared/MacBridgeProtocol.swift`, `App/macOSBridge/MacBridge.swift`, `WindowFrameController.swift`; FlowUI `Canvas/CanvasViewport.swift`, `Canvas/Interaction/CanvasFitFollow.swift`, `Canvas/Controller/CanvasController.swift`, `CanvasController+Gestures.swift` | Opus | ◐ 2026-11-15 `p1/window-size`. Not seen in the app: whether Catalyst keeps the restored frame, the moment at the default size before the move, and full screen surviving ⌘Q need a hands-on pass |
| 8.32 | Schedule time zone "System" refused by the scheduler: `ScheduleSpec.parseTimeZone` took only an IANA id, so the inspector's default "System" (and `""`) made a Flow with a schedule trigger an `invalid_config` trigger issue and it never armed (the owner's 04:30 Flow did not run, 2026-11-15). Both parsers now read time zones through one helper (`TimeZone.sereno(parsing:)`); `ScheduleConfig` also refuses an interval over 366 days and a solar offset over 1440 minutes, as the scheduler does | `Packages/FlowEngine/Sources/FlowEngine/Schedule/ScheduleSpec.swift`, `Config/ScheduleConfig.swift`; tests `ScheduleParserAgreementTests`, `ScheduleTimeZoneRuntimeTests` | Sonnet | ◐ 2026-11-15 `p1/schedule-tz`. The Flow needs no edit; it arms on the next launch or save |
| 8.30 | A Flow's slug follows its name while auto-derived and unreferenced; one-time repair of `untitled_flow` slugs. Owner, 2026-11-15: "this flows row doesn't have the appropriate slug? bug?". D-128 (Proposed) | FlowUI `App/FlowListing.swift`, `AppModel+Flows.swift`, `EditorDocument.swift`, `Inspector/FlowSettingsView.swift` | Sonnet | ◐ 2026-11-15 `p1/slug-copy`. Also held: a Flow with a Webhook trigger and no named secret (its secret is credential `webhook.<slug>.<trigger>`). `AppModel.reload()` runs the repair |
| 8.31 | Copy buttons confirm themselves with a green check and "Copied" for 2 s instead of a toast. Owner, 2026-11-15: "instead of toast, we should add a green checkmark". D-129 (Proposed) | FlowUI `Controls/Buttons.swift` (`CopyButton`, `CopyConfirmation`), `DesignTokens.Motion.copyConfirmation`, Runs, Devices, Inspector footer, Data grid cell | Sonnet | ◐ 2026-11-15 `p1/slug-copy`. Also converted: the JSON viewer and editor headers (and so the Runs event pane, the Data row sheet, the sample event), the Webhook pane base-URL "Copy"; `CopyJSONButton.swift` deleted. Left on toasts: menu and context-menu rows, Data ⌘C, canvas "Copy as JSON" |
| 8.33 | Fast on/off (owner, 2026-11-16 21:42): a light switched on and off within a second logged only the on, stayed "on" in Sereno and never fired its `equals false` trigger. Nothing below the delegate reorders or drops (regression tests); HomeKit never delivered a readable off. Fix (ADR 0025 2026-11-16 note): a settle read of each notified state characteristic 1.5 s after its last notification (debounced per characteristic, reachable accessories, never a button), reconciled through the tracker; and a stale-read guard: a read that started before the latest notification (tracker) or `stateChanged` (hub) is not recorded | `Packages/DeviceKit/Sources/HomeKitAdapter/HomeKitAdapter.swift`, `DeviceKit/HomeKit/HomeKitStateTracker.swift`, `DeviceKit/DeviceHub.swift`; tests `FastToggleTests`, `SettleReadTests`, `DeviceLogFastToggleTests` | Opus | ◐ 2026-11-16 `p1/event-order`. The adapter part is reviewed by reading; the owner repeats the on-then-off test |
| 8.34 | Secret redactor quadratic on long runs (found by M.1): `SecretRedactor`'s three regular expressions backtracked over every start inside an unbroken run (1,000 characters 0.56 s, 8,000 characters 36 s), so a backup, diagnostics, `get_flow` or `get_run` holding one long value could stall the app. Replaced by single-pass scanners (one classification per character, ASCII scanned as bytes); same matches, existing redactor tests unchanged; 200,000 characters now ~0.03 s. Review of 8909c9a fixed two gaps: a scheme after a non-ASCII character (`漢Bearer`, kana, Thai, Hangul, `²`) is masked again (non-ASCII never counts as a word character; `ñBearer` now masked too), and a key's value is scanned only when the key is sensitive, so `a=a=a=…` stays linear (100 KB ~0.2 s debug, was ~8 s); `RedactorRegressionTests.swift` | `Packages/FlowFormat/Sources/FlowFormat/SecretRedactor.swift`, `Tests/FlowFormatTests/SecretRedactorTests.swift`, `MCP/MCPTools+Runs.swift` (pre-masking removed) | Opus | ☑ 2026-11-17 `p1/mcp-server` |
| 8.35 | Flaky `startDoesNotWaitForConnect` (~1 run in 15–30, pre-existing): two races. (1) `DeviceHub.connectAll()` connected backends one at a time in `Dictionary` order, so in about half the processes the slow test backend went before `homekit`, whose pump and devices then waited the full slow connect; the test's change arrived before `homekit` was pumped and was lost (PRD §12: one slow backend must never block the others). Now every backend connects in its own child task, pumps started first in registration order. (2) Product race: `reconcile()` (and `register`/`start`) seed `lastSeen` from the hub's cache, which the hub updates before the source's loop handles the event, so a trigger registered before the hub knew the device seeded the new value and the in-flight event read as no change. A snapshot seed that already holds the event's value now takes the event's own `previous`. Deterministic regressions (latch-held loop and connects, no sleeps); test 30/30 after vs 29/30 and 14/15 before | `Packages/DeviceKit/Sources/DeviceKit/DeviceHub.swift`, `Triggers/DeviceEventSource.swift`, `Tests/DeviceKitTests/DeviceHubConnectTests.swift`, `Triggers/DeviceEventSourceReconcileTests.swift`, `Support.swift` (`Latch`) | Opus | ☑ 2026-11-17 `p1/flake-slow-backend` |
| 8.36 | The exclusion picker reads the owner's capability names (found by the owner 2026-11-17; ADR 0037 §7, D-140): Settings › Advanced › Device event log › Excluded capabilities labelled an Other characteristic with HomeKit's name only. `loadDeviceLog()` now builds names from `Device.displayName(of:)` (alias first, then HomeKit's name, cached names for removed devices under them) and passes the Hidden slugs; a Hidden alias stays listed and its row and chip help read "Hidden" (the log still writes it). Tests in `ExclusionPickerTests` | `Packages/FlowUI/Sources/FlowUI/Settings/SettingsModel.swift`, `ExclusionPicker.swift`, `Tests/FlowUITests/Settings/ExclusionPickerTests.swift` | Sonnet | ☑ 2026-11-18 `p1/exclusion-alias` |
| 8.37 | Quick filter from a right-clicked cell (owner, 2026-11-23; D-141): "Filter for “…”" / "Exclude “…”" lead the context menu of a filterable cell on every table that filters (Devices, Credentials, Data overview, Dashboards list, Settings › Custom capabilities, an open Data table; never a query result). Pure rules in `QuickFilter` (text is / is not, number = / ≠, boolean, date as its local day without Exclude, empty, list cells as a "Filter for" submenu, an existing is any of / is none of edited in place, no-op lines left out, 40-character middle truncation); `SectionGrid` takes `quickFilter:` (`SectionGridQuickFilter`) and attaches the menu per cell (`SectionGridCellMenu`, its own view, so rows keep their redraw bounds); the Data grid's `DataGridRowMenu` gets the cell (`DataGridMenuCell`) and applies through `DataModel.replaceFilters(on:with:)`. Tests in `QuickFilterTests` | `Controls/TableFilter/QuickFilter.swift`, `Controls/SectionGrid/SectionGrid.swift`, `SectionGridRow.swift`, `Devices/DevicesTable.swift`, `Credentials/CredentialsTable.swift`, `Data/DataOverviewView.swift`, `Dashboards/DashboardListView.swift`, `Settings/CustomCapabilitiesPane.swift`, `Data/DataGridRow.swift`, `Tests/FlowUITests/Controls/QuickFilterTests.swift` | Opus | ☑ 2026-11-23 `p1/quick-filter` |


Numbering note (docs-audit, 2026-11-14): ids 8.21 and 8.22 in this table repeat the wave 1 follow-ups' 8.21 (larger
panel editor) and 8.22 (Add table from CSV), and 8.23 is the wave 1 follow-up "Run now uses the live trigger sample"
(⏸). 8.24 is therefore not renumbered to 8.23; citations of "PLAN 8.22" in D-119 notes and DESIGN §14.10 mean the
dash follow-ups row of this table.

**Follow-ups from 8.24 (2026-11-14).**

- Open: Edit › Paste stays disabled on the Flows list because `AppDelegate` (`App/Sereno/SerenoApp.swift`) does not
  yet forward the responder `paste:` action to `AppModel.pasteFlow()`; ⌘V works through the hidden key command
  (D-122, `Shell/ShellKeyCommands.swift`). Hands-on confirmation of ⌘V on the Flows list is owed.

### Exclusive file lists

- **A** (8.1): `Packages/FlowEngine/Sources/FlowEngine/Dashboard/*` (new),
  `Packages/FlowEngine/Tests/FlowEngineTests/Dashboard*`.
- **B** (8.2): `Packages/FlowStore/Sources/FlowStore/Migrations/{Migrator,V006Dashboards}.swift`,
  `Packages/FlowStore/Sources/FlowStore/{DashboardRepository,UserTables+Retention}.swift` (new),
  `Packages/FlowStore/Sources/FlowStore/Records/DashboardRecord.swift` (new),
  `Packages/FlowStore/Sources/FlowStore/UserTables+Query.swift` (`tablesRead`, `deadline:` only),
  `Packages/FlowStore/Tests/FlowStoreTests/Fixtures/schema-v6.sql`,
  `Packages/FlowStore/Tests/FlowStoreTests/{SchemaFixtureTests,MigrationTests,AppDatabaseTests}.swift`,
  `Packages/FlowStore/Tests/FlowStoreTests/{Dashboard*,UserTablesRetention*}.swift`.
- **C** (8.3): `Packages/FlowFormat/Sources/FlowFormat/{DashboardDocument,DashboardValidator}.swift` (new),
  `Packages/FlowFormat/Tests/FlowFormatTests/Dashboard*.swift`.
- **D** (8.4, 8.18): `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime+Dashboards.swift` (new),
  `AppRuntime+UIData.swift` (`pruneAll()` and `RetentionResult` only),
  `Packages/FlowServices/Tests/FlowServicesTests/Runtime/Dashboard*`.
  `AppRuntime.swift` is not touched: the device-log flush signal task owns it.
- **E** (8.5, 8.16): `Packages/FlowUI/Sources/FlowUI/App/AppModel.swift` (`AppSection` only), `Shell/SidebarView.swift`
  (row only), `Palette/{MenuCommand,ShellMenuBindings,KeyboardMap}.swift` (dashboard commands only),
  `Packages/FlowUI/Sources/FlowUI/Dashboards/{DashboardsView,DashboardModel,DashboardDocument,DashboardToolbar}.swift`
  (new), `Packages/FlowUI/Tests/FlowUITests/Dashboards/Dashboard{Model,Document}Tests.swift`.
- **F** (8.6): `Packages/FlowUI/Sources/FlowUI/Dashboards/Grid/*` (new), `Theme/DesignTokens.swift`
  (`dashboardRowHeight`, `dashboardEditorWidth` only), `Tests/FlowUITests/DesignTokensTests.swift`,
  `Tests/FlowUITests/Dashboards/Grid*`.
- **G** (8.7, 8.14, 8.15, 8.18): `Packages/FlowUI/Sources/FlowUI/Dashboards/Panels/*` (new; the only files that
  `import Charts`), `Tests/FlowUITests/Dashboards/Panel*`, `Tests/FlowUITests/Dashboards/ChartBucketerTests.swift`.
- **H** (8.8): `Packages/FlowUI/Sources/FlowUI/Dashboards/Editor/*` (new), `Tests/FlowUITests/Dashboards/PanelEditor*`.
  Reuses `Data/{SQLEditor,SQLAutocomplete,DataGrid}.swift` without editing them.
- **I** (8.9): `Packages/FlowUI/Sources/FlowUI/Data/{DataOverviewView,DataTableView,DataSheets,DataModel}.swift`,
  `Settings/AdvancedPane.swift` (Prune now text only), `Tests/FlowUITests/Data/Retention*`.
- **J** (8.10): `Packages/FlowEngine/Sources/FlowEngine/Config/DeviceEventConfig.swift`,
  `Packages/DeviceKit/Sources/DeviceKit/Triggers/{DeviceEventSource,DeviceTriggerRegistration}.swift`,
  `Packages/FlowUI/Sources/FlowUI/Inspector/ActionSchemas.swift`, `Controls/Fields/PickerFields.swift`
  ("Any device" row), `Canvas/CanvasSubtitles.swift`, the matching tests in FlowEngine, DeviceKit and FlowUI.
- **K** (8.11): `Fixtures/samples/humidity-history.flow.json` (new), `Fixtures/README.md`, `docs/DESIGN.md` (§14 new,
  §10 Retention…), `docs/DECISIONS.md` (D-63 to D-70), `docs/CLAUDE.md` (D counter), `CHANGELOG.md`, `README.md`,
  `docs/PRD.md` (only the edits Jorge approves from ADR 0031).
- **L** (8.13): `FlowEngine/Dashboard/TimeRange.swift` (new), `UserTables+Query.swift` (named binding only),
  `Dashboards/DashboardToolbar.swift`, `Dashboards/TimeRangePicker.swift` (new), tests.
- **M** (8.17): `Packages/FlowFormat/Sources/FlowFormat/BackupDocument.swift`, `FlowUI/Import/*`,
  `FlowServices/Runtime/AppRuntime+{Export,Import}.swift`, `App/Sereno/MenuBar.swift`, tests.
- **N** (8.19): `FlowUI/Palette/PaletteActions.swift`, `FlowUI/Shell/AppShellView.swift` (empty state only),
  `FlowUI/Resources/Samples/*`,
  tests.

### Decision row

Superseded: the Device Action form rule is D-95 in `docs/DECISIONS.md` (accepted 2026-11-05, built). Its canvas text
is D-93's: "Get · Humidity · Bathroom Climate", "· 3 devices", "· Any device", not the device id this section once
proposed.

### Hands-on checklist for Jorge (after wave 1)

1. Sidebar shows Dashboards after Data; selecting it opens "Home" with the empty state; "Add humidity panels"
   creates three panels (stat, bar, line) that render over `builtin_device_events` before any Flow exists.
2. File › Import… `Fixtures/samples/humidity-history.flow.json` imports without a mapping sheet (trigger is "Any
   device" + Humidity), enable it, breathe on a sensor: a `humidity` row appears in Data within ~2 s.
3. Panel editor: change the stat panel's SQL to the `user_humidity` version from ADR 0032, ⌘↩ previews, Save; a
   deliberate `UPDATE` is refused with the read-only message; a query on `flows` is refused by the allowlist.
4. Edit layout: drag the line panel below the others, resize it to full width; ⌘Z undoes both; quit and relaunch,
   the layout persists.
5. Keyboard: select a panel, arrows move it, ⇧→ widens it, ↩ opens the editor, ⎋ closes it, ⌫ asks before
   deleting.
6. Refresh: a panel on the device log updates within ~2 s of a sensor change without touching Refresh; a 30 s
   refresh panel shows "Updated … ago" counting.
7. Data › humidity › Retention… set to 365 days; Settings › Advanced › Prune now reports runs, log and user
   tables.
8. Theme switch light/dark: chart colours, axes and the stat text stay legible (D-67); Reduce Motion: no animated
   chart transitions.
9. Settings › Advanced › Export everything… still succeeds (dashboards join the backup in wave 2).

**Hands-on round 2 (Jorge, 2026-11-04).** Confirmed: the SQL autocomplete popover fix (rows render); layout edit,
drag, resize and undo "work like a charm"; the Add buttons look good; the humidity pipeline works (the sample Flow
imports, and enabled it writes real rows). Not yet tested: refresh cadence, retention and Prune now, the exclusions
picker, and the carry-overs (Esc, Data stats, themes, export).

**UI pass by the orchestrator (2026-11-04, accessibility-driven, screenshots).** Fixed on `p1/ui-pass-consistency`:
Devices "Add device…" is now the D-73 `PrimaryAddButton` ("Add device", no ellipsis); Settings › HomeKit "Last event"
uses the house relative time (`DataFormat.relative`, "2 min ago", no period); the HomeKit pane's System Settings
button reads "Open HomeKit privacy settings…" on one line (full path in the tooltip); the exclusion picker
disambiguates device sections that share a title (device type, else " · 2", " · 3"); the Credentials count reads
"No credentials", "1 credential", "N credentials" and "M of N credentials" only while searching. The Devices table
header is the native SwiftUI `Table` header, which cannot take the Data header tokens, so it is left as is. Table
panel content is pinned top-leading (`78f1f86`). Open design questions for the owner:

- (a) the shell toolbar shows the "Flows ▾" Flow chooser in every section, next to the section title; proposal: show
  it only in the Flows section. Decided 2026-11-05 (D-77): it shows only while the sidebar is collapsed; the owner
  asked whether it is redundant, removal pending his word.
- (b) the Runs & events drawer stays open across sections and takes about a third of the window in Dashboards, Data,
  Devices, Credentials and Settings; proposal: the drawer shows only in Flows and remembers its open state there.
- (c) the sidebar lists Flows (search, sort, Add Flow, rows) under every section; proposal: keep, since Flows are
  the app's objects, or collapse it outside Flows. Decided 2026-11-05: keep it in every section as today.
- (d) Devices capability chips truncate to "On /…", "Brig…", "Colo…", "+1", "Unm…"; proposal: show at most three
  full chips then "+N". Decided 2026-11-05 (D-79, agreed); a design pass on the capabilities display follows.
- (e) section toolbars differ: Data and Credentials have a title and a search field, Devices has search and two very
  wide filter popups and no title, Dashboards has a title and no search; proposal: one toolbar pattern (title,
  search, filters at natural width, count, Add button). Decided 2026-11-05 (D-78, agreed).
- (f) clicking a Flow row in the sidebar while Settings is showing did not switch to that Flow in an
  accessibility-press test (may be a test artefact; verify by hand). Still open; the D-76 change makes the sidebar
  "Runs" row switch to Flows first.
- (g) automated UI tests (XCUITest target against the simulated Home with screenshot attachments) proposed as a
  slice task.

**UI pass, round 2 (2026-11-04, same day, Sereno in front: keyboard, canvas, sheets).**

- Found and fixed: the command palette needed two Esc presses (`2a903cb`).
- Found, fix in progress (branches `p1/ui-pass-grid-popover`, `p1/esc-fields`):
  - Data table view grid is centred vertically, with a blank band above the header.
  - The second column is cut off at its left edge in the Data table view.
  - The SQL suggestion list covers the line being typed and is clipped by the top of the panel editor sheet.
  - "Table" is truncated to "Ta…" in the Visualization control.
  - Esc in the Flow rename field probably commits instead of cancelling.
  - Esc in the sidebar search, the exclusion picker and sheets with a focused field probably needs two presses.
- Observed, open:
  - Clicking the current section in the sidebar while inside a table or a dashboard does not return to that
    section's list (the breadcrumb does).
  - Column headers in the Data grid truncate ("hea…", "occupa…") while their columns have room to grow.
  - The Add table sheet's Name field has no visible field background.
  - The light theme was not covered in this pass.
- Verified working: Add table from a CSV file on the owner's sample file (60 rows; number, boolean, date and text
  types inferred; blanks as NULL); canvas node selection and inspector; runs drawer run, steps and output; the SQL
  suggestions list renders with rows after the height fix.

**Devices readings (agreed 2026-11-05, D-80 to D-86).** The owner chose the table of option A with the drill-down
detail of option C from `mockups/05-device-capabilities.html`. The owner answered on 2026-11-05 how the detail is
presented (D-85): a full page, as drawn in mockup 05 "Chosen design"; the docked pane is not built. Mockup 06 (device
configuration inside a Flow) was approved the same day; its work is in the block below. Everything here is merged on
`main` (2026-11-05); the owner's hands-on check of the built app is still owed for all of it.

- [x] Readings in the table (Controls and Readings columns, "+N", D-80, D-81)
- [x] Last seen and the "N unreachable" chip (D-82)
- [x] Other accessories group (D-84), with the "Other" wording (D-83)
- [x] Capability filter (D-86)
- [x] Detail (option C drill-down) and the row menu (D-85), as a full page
- [x] "Changed … ago" from the device event log (a Changed column)
- [x] View history in Data and Leave out of the device event log (D-97, D-98)
- [x] Used in Flows
- [x] Documents and tests (DESIGN §10 rewritten 2026-11-05; table, page and listing logic have tests; previews)

**Device page and Flow device configuration (agreed 2026-11-05, D-85, D-87 to D-96).** The owner chose a full page for
the device detail (D-85), approved mockup 06 with its assumed answers (D-87 to D-94; D-95 accepted with ADR 0033 and built) and added
the live slider rule (D-96) after hands-on use. Order of building; sizes are the orchestrated days from the mockups'
cost tables. About 3.25 days for mockup 05's remainder and 7 for mockup 06, less the pieces counted twice.

- [x] Live slider on the device controls (D-96): drag follows at once, latest-wins writes, final value on release, no
  wait for the device (`LatestWinsWriter`, device page). The inspector's "Set to" slider edits the stored Flow value
  and commits on release; "Test this action" has no slider of its own, so nothing more was built there
- [x] Canvas node text names devices and values (D-93): measured fit, middle shortening, warning colour, tooltip,
  VoiceOver
- [x] Device page, full page (D-85): "Devices › name", "N of M", previous/next (⌘[ ⌘], D-99), sections Controls,
  Readings and Other characteristics, per-capability menu
  - [x] "Changed … ago" per capability from the device event log
  - [x] View history in Data, Leave out of the device event log (D-97, D-98)
  - [x] Used in Flows
- [x] Device picker (D-88), without Space-to-tick while searching and without → / ← on "Other accessories"
- [x] Device field and its state lines (D-87)
- [x] Capability list and the "Now" line (D-89, D-90), with "Changed … ago" in the inspector
- [x] "Set to" controls (D-91)
- [x] "Fires when" by kind of capability (D-92), summary sentence and "does not fit" rule wired into the inspector
- [x] States: loading, no longer in this Home, choose a device (D-94)
- [x] The "Other" rename outside Devices (D-83, D-89: picker group, Settings wording, "Characteristic 1B1515F2")
- [x] DESIGN §8, §3 and §10 rewrite (2026-11-05)
- [x] Remove the unused `capabilityColumn*` tokens from `Theme/DesignTokens.swift` (done in review; `detailPanelWidth`
  keeps its name though it is now only a popover width: renaming it is still open)
- [x] Mode row, Set state / Get state (D-95): built 2026-11-05 (slice 8b.4); owner sign-off after hands-on

Owed for all of the above: the owner's hands-on check of the built app. Nothing in the two blocks has been seen on
the running Catalyst app yet.

**Follow-ups from 2026-11-05.**

- On-app pass of the device page, the device and capability pickers, the sliders and the canvas node text (the
  single click on a table row, a reading's tap taking the click ahead of the row, the hidden table keeping its
  scroll, the row menu's button style, the ⌘[ / ⌘] shortcuts, the tooltip on a shortened node were never run on
  Catalyst).
- A real HomeKit check: a button press on a real button, and a slider drag on a real light (latest-wins writes, final
  value on release, no stale jump back).
- Done 2026-11-05, unverified on a real Home: the device page Details shows Manufacturer, Model and Firmware where
  HomeKit reports them (`Device.Hardware`; no serial number; D-85 note). A firmware update re-emits the device as
  `deviceAdded`, never a state change, so no log row (`DeviceLogHardwareTests`).
- The capability model has no ranges for colour temperature, humidity and battery (`valueKind`), so their sliders
  and number fields have no bounds.
- Press labels (`HomeKitValues.pressLabels`) are internal to DeviceKit; FlowUI keeps its own copy of
  single / double / long.
- A stale device echo after verification can move a control back to the old value.
- Done 2026-11-05 (D-88 note): Space to tick and → / ← on "Other accessories" in the device picker; the highlight no
  longer redraws or scrolls the list. Unverified on Catalyst: the smoothness itself, unclaimed ← / → moving the
  caret, hardware Space.
- The inspector's "Set to" slider has no ← / → keys.
- "+N" in the table lists its readings on hover only; D-81's "or Space" is not built.
- DONE (owner decision, 2026-11-05): "Changed … ago" after downtime. Once per device per run the recorder writes one
  `state` row for a value that differs from the newest logged one (`DeviceLogCatchUp`, ADR 0030 note); the open device
  page follows `runtime.deviceLogFlushes()` (`DevicesModel.flushTask`). Known minor race: two rows with the same value
  close together. Corrected 2026-11-06 (ADR 0030 note): only a device first seen reachable in this run is compared,
  and turning the log on or including a capability again compares once more.
- BUILT (owner decision, 2026-11-05): the trigger threshold has the `{{ }}` button (D-92 note). OPEN OWNER DECISION:
  a trigger's value is rendered once at registration with an empty context (`DeviceTriggerRegistration.parse`), so a
  template that refers to anything renders to null and the trigger never fires; validation warns
  (`trigger_value_reference`) and the line under the field says so. Options: keep the button as it is, remove it, or
  write an ADR to render thresholds with shared values.
- OPEN OWNER DECISION: Devices and Data keep their state for the window's life (the Data sidebar item returns to the
  last table, the Devices table keeps its search and filters), part of D-101. The rest of D-101 is accepted.
- DECIDED (owner, 2026-11-05): the device page stays a full page, not a docked pane (D-85 stands).
- BUILT (owner request, 2026-11-05): global Back / Forward (D-101; `NavigationHistory.swift`,
  `AppModel+Navigation.swift`, `App/macOSBridge/MouseButtonObserver.swift`). Not built: trackpad swipe. With several
  windows the mouse callback and the menu relay follow the last window opened. Unverified on Catalyst: mouse side
  buttons, ⇧⌘[ / ⇧⌘] matching, menu enablement, toolbar layout. Done 2026-11-06: `isNavigationBlocked` reads
  `CredentialsModel.isPresentingSheet` and `AppModel.navigationBlocker` (view-owned dialogs); Data reloads on
  return; query-mode places keep SQL text only (D-101 note).
- Fixed 2026-11-05, needs a real first launch with access refused: a refused Home keeps reading `notAuthorized` after
  the failed connect (`DeviceHub.state(afterFailedConnect:reported:)`, `DeviceError.isNotAuthorized`), so the
  permission sheet shows. Still open: after access is granted while Sereno runs, `connectAll` has already returned, so
  `recorder.refreshDevices()` and `deviceSource.reconcile()` do not run again; the adapter's `connect()` waits with no
  bound if HomeKit sends no authorisation callback; `HomeKitSession.connectionError` hardcodes "not_authorized"
  instead of `DeviceError.notAuthorizedReason`.
- Follow-up: per-event main-actor work on the device page is linear in the device count (memoise at hundreds of
  devices).
- Follow-up: a capability filter on the `reachable` / `device` markers has no three-column index seek.
- Follow-up, unverified: a slider whose device value lies outside its range (colour temperature) may write the clamped
  value without a gesture; needs a real device.
- Real-device checks owed for the write fixes (D-96): whether HomeKit echoes a write before the read-back returns, and
  that a write sent after leaving Devices lands.
- [x] The inspector's "Now" line: `InspectorData` passes `homeAnswered:` to `CapabilityNowSnapshot.make`, so an empty
  Home no longer reads as "not loaded" (the shared `HomeAnswer` rule; done 2026-11-06, slice 8b.6 wiring).
- Owner's wording "one device" against the config form: `device_ids[]` with one entry follows the list rule (a
  device that does not answer gives a null reading, not a failed step).
- On-app pass and real-device checks for everything built after the 22:11 build of 2026-11-05 (Get state, Store "For
  each", the humidity sampler, the threshold button, Back / Forward, the picker keys, the hardware rows, the catch-up
  rows); the owner relaunched a build of 33d1305 at about 23:50.
- HomeKit layer: a device reachable at enumeration whose baseline read failed can still be caught up from HomeKit's
  cache (the adapter should mark values fresh per run); `HomeKitAdapter.read` for a capability with nothing readable
  returns the cached value (it should throw or return null).
- Public error log lines that interpolate errors in `AppRuntime.swift`, `AppRuntime+UIData.swift`,
  `AppRuntime+Triggers.swift` and possibly `WebhookServer.swift` (logs `message`): apply the recorder's rule (error
  type and code only, `DeviceEventRecorder.logSummary(of:)`).
- Dashboards: `dashboardList.sheet` and `dashboards.panelEditor` stay set across a section switch (Devices and Data
  now close theirs on leaving).
- Data: the grid's scroll position is not kept on return. Needs an on-app check that presenting the Data sheet, file
  importer or exporter does not fire the view's disappear (which would now close them at once): ask the owner to
  try "Add table from CSV".
- `Packages/FlowUI/Sources/FlowUI/Devices/DevicePage.swift` (~line 25) keeps a stale comment ("never 'read' until ADR
  0033 is accepted"), and the capability help lines do not mention Get state.
- A `get` can reveal a change HomeKit did not notify; that is a real change and can fire Device Event triggers
  (ADR 0033 note, 2026-11-06).
- The SAMPLE EVENT tree does not show live values (the live Get sample reaches Test only; it needs a public runtime
  call).
- Canvas: a long template on a trigger shortens the device name (only the Device Action line sets `cuttable`).
- [x] `ActionSchemas` no longer repeats the list-form rule: it calls the public `DeviceActionConfig.isListForm`
  (done 2026-11-06).
- Two wall-clock tests fail under heavy load (`TemplateEditTimeTests` "10 000 parse + render passes ... under 2 s",
  `JSONTreeModelTests` 50 ms): make them load-independent.
- The device page's capability help lines say a Flow can set or start on these but not that it can read them (Get
  state); `DevicePageSectionKind.help` still carries the pre-0033 comment.

**Tables (2026-11-06, D-102).**

- Credentials sheets fit their content (they opened in a page-sized sheet); on-app check owed.
- Red delete (D-105), BUILT on `p1/red-delete`: every confirming Delete is red; on-app check owed. Open question for the
  owner: in the Data and Dashboards delete sheets ↩ triggers the red Delete button (`.defaultAction`).
- BUILT and merged: Credentials, the Data overview and the Dashboards list are system tables like Devices; the Data
  grid and the table panel draw the same look; query results and table panels sort on a header click in memory
  (`DataGridResultSort`). Later the same day (D-106) the four section tables left the system `Table` for the app's
  own `SectionGrid`, in the same look (block below).
- OWED, on-app comparison: the grid's values were measured from an older screenshot (selection colour and shape,
  header height, chevron, the table panel in small cards, and whether a row opens on one click or two).
- Behaviour changes for the owner to confirm: rows in Credentials, the Data overview and the Dashboards list now open
  with the Devices gesture; the Data overview's Rows, Size, Last write, Retention and Created now sort ascending on
  the first click (they started descending); the hover highlight is gone from those lists; the Data overview's
  "Written by" is no longer monospaced; ids and timestamps in the grid are no longer monospaced. Which gesture each
  table uses is now in the D-106 block below (Credentials opens on a double click, the rest on one).
- Follow-up: `DataMetrics.headerHeight` and `DataDensity.verticalPadding` are still used by the CSV import preview
  (`Data/DataCSVSheetParts.swift`, `Data/DataSheets.swift`), which keeps the old look; move it to `TableLook`. The
  device page's capability table and the Runs drawer lists were not part of this.
- Grid performance, BUILT on `p1/grid-perf`: measured in a hosted 500-row harness (`DataGridInvalidationTests`), a
  hover or a sideways scroll tick re-ran every drawn row (52 rows, 416 cells), a live row rebuilt every drawn cell;
  now 0 rows, a selection 1-2 rows, an unchanged reload nothing. The stack was already lazy (about a screenful). Left:
  a column-resize drag still redraws every drawn row per tick (widths are every row's input). OWED: the on-app feel.
- Filters (D-103), BUILT on `p1/table-filters`: Devices, Credentials, the Data overview and the Dashboards list have
  the Data table's Filter button, editor and "Where" chips, one shared implementation (`Controls/TableFilter/`) that
  the Data table now uses too; section tables match in memory with the SQL rules (`TableFilterMatcher`, a parity
  test runs the same filters through FlowStore). OWED: the on-app check (popover placement under each header, the
  chip row, ⎋ / ↩ in the editor, VoiceOver on chips). Owner decision on the Devices Room, Type and Capability
  popups: RESOLVED 2026-11-06: removed (D-104, `p1/devices-bar`); a Capability filter naming one capability leads
  the Controls / Readings cells, and no filter changes the sort. Only the app can confirm: the bar without the
  menus at the narrow width, the lead visible in the cells after adding "Capability is Brightness", and that adding
  it leaves the sort chevron where it was. Left as is: the Data table's editor still applies a value
  it cannot read and shows FlowStore's error banner (section tables refuse it in the editor); turning that on for
  Data too is a one-argument change (`refusesInvalidValues`).

**Excel-style header menus (2026-11-06, D-106).**

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| HM.1 | Menu core: conditions, value lists with counts, the header menu, the Data table's headers | FlowStore `UserTables*`, FlowUI `Controls/TableFilter/`, `Data/` | Opus | ☑ |
| HM.2 | `SectionGrid`, the app's own table for section tables, proven on Credentials | FlowUI `Controls/SectionGrid/`, `Credentials/` | Opus | ☑ |
| HM.3 | Mockup 07 corrections and this decision | `mockups/07-table-filters.html`, docs | Sonnet | ☑ |
| HM.4 | Devices onto `SectionGrid` with header menus | `Devices/` | Opus | ☑ |
| HM.5 | The Data overview and the Dashboards list onto `SectionGrid` with header menus; Credentials' header menus | `Data/DataOverview*`, `Dashboards/DashboardList*`, `Credentials/` | Opus | ☑ |
| HM.6 | Docs pass (DESIGN §10 / §12, guides), independent review, full checks, on-app pass | docs, review | Fable / Sonnet | ◐ |

HM.1 to HM.5 are merged on `main` (2026-11-06, `43e1cc4`); HM.6: the docs pass is written; an independent read-only
review (Fable) ran the same day and found no security problem (every value is a bound parameter, column names are
validated and quoted, the 1 000-value cap is enforced before the statement is built, nothing new is persisted,
exported or logged) and its findings are fixed and merged (`61323bd`). Still owed: the on-app pass (nothing of D-106
has been seen in the running app) and the owner's sign-off.

Built as drawn unless the owner says otherwise: Apply on the button; 'is any of' / 'is none of' beside 'is'; the
Filter button stays.
Risk accepted by the owner: the section tables' keyboard, selection, resizing and VoiceOver behaviour are re-made by
hand.

Awaiting the owner (built, not yet accepted; D-106 itself is accepted, option B):
1. Built as drawn in the mockup: ticks apply on the Apply button (not live); "is any of" / "is none of" sit beside
   "is" / "is not"; the Filter button stays on every table.
2. How a row opens: Devices, the Data overview and the Dashboards list on one click (`activation: .singleClick`);
   Credentials on a double click (one click selects); Return opens the selected row in all four. Before today all four
   were system tables whose primary action on the Mac was a double click.
3. Not rebuilt from the system table: type-to-select, multiple selection, column reordering, deselect by clicking
   empty space, grey selection in an inactive window, a focus ring.
4. Bare dates typed in "before" / "after" / "between" mean the user's local day (the orchestrator's call, reported to
   the owner; no answer yet).
5. A bare-date VALUE stored in a cell ("2026-11-06") is read as midnight UTC, so west of UTC it lists under the previous
   day; CSV import converts bare dates to `…T00:00:00.000Z`. Needs a decision that covers import too.
6. Accept or change D-107 (how a row opens) and D-108 (local days).
7. A keyboard shortcut to open a column's menu?
8. Fix bare-date cell values and CSV import together (see 5)?

Open items (D-106):
- Nothing of D-106 has been seen in the running app; the on-app pass is owed, with D-102's side-by-side comparison of
  the Data grid and the Devices table.
- "before <timestamp>" in SQL matches empty-text cells; the in-memory matcher (`TableFilterMatcher`) does not (older
  than today, pinned in a test).
- The header menu buttons are probably reachable by keyboard only with macOS Keyboard navigation on; no shortcut opens
  a column's menu.
- When ↑ scrolls a row into view it can sit partly under the sticky header.
- If the Mac's time zone changes while the app runs, Swift may keep the old zone until relaunch while SQLite follows
  the new one.
- The bare "?" stands down while a search field or a header menu holds `TextEntryFocus`; text fields that report to
  no editing flag (the Filter editor's fields, the device / capability picker searches, Settings fields) do not.
- Only the running app can confirm: the value list shrinking in a short window, the menu closing on a sideways
  scroll, ⌫ in "Search values", fast typing then ↩, the menu staying open while live Device events reload, focus
  return, Tab reaching the header buttons, a single click opening a row without fighting cell clicks.
- Closed 2026-11-06: the two "opening a menu redraws nothing" hosted tests now have a negative control (done by the
  reviewer).

**Capability set v2 (2026-11-06, ADR 0034).**

The closed `Capability` set grows from 20 to 49 (fans, climate, coverings, security, water, air quality; 20 writable,
D-109 to D-113; PRD §12 edited). The slug list the code follows is ADR 0034 §3, verbatim. Waves 1 and 1b merge before
2 and 3; 2 and 3 share no file and run in parallel; 4 after everything.

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| CS.0 | Docs: ADR 0034, ADR 0025 note, PRD §12 sentence, D-109 to D-113, DESIGN §10, this block | `docs/adr/0034-capability-set-v2.md`, `docs/adr/0025-homekit-adapter-design.md`, `docs/adr/README.md`, `docs/PRD.md`, `docs/DECISIONS.md`, `docs/DESIGN.md`, `docs/CLAUDE.md`, `docs/PLAN.md` | Fable | ☑ |
| CS.1 | DeviceKit model: 29 cases in every switch, words, codecs, scopes (Active in five more services), `security_system` pairing, `Capability.writableValues`, per-device writability from `isWritable`, step snapping, new types and descriptors, Wi-Fi Router / Satellite informational, delete `capabilitiesByService` | `Packages/DeviceKit/Sources/DeviceKit/Capability.swift`, `CapabilityValueFormatter.swift`, `DeviceType.swift`, `HAPTypes.swift`, `HomeKit/HomeKitMapping.swift`, `HomeKit/HomeKitValues.swift`; tests `CapabilityTests`, `CapabilityDisplayTests`, `HomeKitServiceTableTests`, `HomeKitValueTests`, `HAPTypesTests` (delete), new `HomeKitClimateMappingTests`, `HomeKitCoverMappingTests` | Opus | ☑ `25a7023` |
| CS.1b | Legacy aliases: `Capability+Legacy.swift`, FlowStore `v009_capability_aliases` (`LegacyCapabilityRewrite`, re-runnable per device), recorder re-run on a type change, trigger and executor fallback, `FlowExporter` raises `app_min_version` for new slugs | `Packages/DeviceKit/Sources/DeviceKit/Capability+Legacy.swift`, `Triggers/DeviceTriggerRegistration.swift`, `Executors/DeviceActionExecutor.swift`, `Executors/DeviceActionExecutor+Get.swift`; `Packages/FlowStore/Sources/FlowStore/Migrations/V009CapabilityAliases.swift`, `Migrations/Migrator.swift`, `Tests/FlowStoreTests/Fixtures/schema-v9.sql`, `SchemaFixtureTests`, `AppDatabaseTests`, `MigrationTests`; `Packages/FlowServices/Sources/FlowServices/DeviceLog/DeviceEventRecorder.swift`; `Packages/FlowFormat/Sources/FlowFormat/FlowExporter.swift`, `FlowFormat.swift`; tests in each | Opus | ☑ `0ba59fb` |
| CS.2 | FlowUI: a glyph per capability and type, slider tracks from the new bounds, subsets from `writableValues`, "Read only" per device, the locale temperature unit in the Devices view and `value_text` (D-111), capability help lines | `Packages/FlowUI/Sources/FlowUI/Devices/DeviceLabels.swift`, `Devices/DeviceControls.swift`, `Devices/DeviceReadings.swift`, `Controls/Fields/CapabilityValueField.swift`; tests `DeviceFormattingTests`, `CapabilityValueFieldTests`, `SetToTests`, `DiscreteControlWriteTests`; then `scripts/build-app.sh --no-sign` by the orchestrator | Opus | ☑ `fef52ad` |
| CS.3 | Fixtures and simulator: a fan, a thermostat, a blind, a security system, a CO sensor; 0xCA moves from custom to `humidifier_threshold`; the probe's write list gains `fan_speed` and `position` | `Fixtures/devices.json`, `Packages/DeviceKit/Tests/DeviceKitTests/Resources/devices.json`, `Fixtures/README.md`, `App/Sereno/HomeKitProbeView.swift`; re-run every package suite (fixture counts are asserted in FlowUI tests) | Sonnet | ☑ `d9dd7d0` |
| CS.4 | Agent docs and release note: DeviceKit invariants and gotchas, the slice-4 items closed, CHANGELOG with the moved slugs and the dashboard-SQL note | `Packages/DeviceKit/CLAUDE.md`, `Packages/FlowStore/CLAUDE.md`, `CHANGELOG.md`, `docs/PLAN.md` (this block), `Packages/FlowFormat/CLAUDE.md`, `Packages/FlowServices/CLAUDE.md`, `Packages/FlowUI/CLAUDE.md`, `ImportPlan.swift` (version check before the mapping) | Sonnet | ☑ |
| CS.5 | Review: independent read-only pass over CS.1 to CS.3 (migration correctness, no value logged, writability intersection, step snapping), full checks, CI | review | Fable | ☑ 2026-11-07, independent read-only review (Fable): 0 HIGH, 2 MEDIUM, 9 LOW; MEDIUM 1 (snapped writes reported unverified) and 2 (per-device rewrite vs open editor and inspector) plus LOW 3, 4, 8, 11 fixed the same day in `p1/caps-fix-core` / `p1/caps-fix-runtime` (merged `79555d6` core, `f249d50` runtime; notes `2002be5`) |
| CS.6 | Hardware checkpoint (ADR 0034 §10): read-only probe on the owner's Home, then one real write each to a fan's speed and a covering's position, owner present; result recorded in `docs/research/` | `docs/research/2026-11-07-capability-set-v2-hardware.md` | Fable with the owner | ☑ 2026-11-09, fan speed written by the owner 2026-11-07 (25 %, read back 25 %); the covering write is NOT verifiable on the owner's Home (no covering) — validated by tests and the simulator only, called out in the research note for a future user |
| CS.7 | Device ranges + verification fix (D-114, D-115): `Device.capabilityRanges` from HAP metadata, the device page verifies against the written value, "Rounded to … by the device", sliders take the device's min / max / step with ticks, temperatures to a display step | `Packages/DeviceKit/Sources/DeviceKit/CapabilityRange.swift`, `Device.swift`, `HomeKit/HomeKitMapping.swift`, `SimulatedBackend/SimulatedBackend.swift`; `Packages/FlowUI/Sources/FlowUI/Devices/DeviceControls.swift`, `DeviceVerification.swift`, `DevicesModel.swift`, `LatestWinsWriter.swift`, `Theme/DesignTokens.swift`; both `devices.json`; tests `DeviceCapabilityRangeTests`, `DeviceStepsTests`; docs (ADR 0034 §6, §9, §10, D-114, D-115, DESIGN §10, guides, research record) | Opus | ☑ `2bb744b`, `d2393a4`, `918beec` |
| CS.8 | Set to takes the devices' range (D-115 note 2026-11-09; the owner kept sliders): the inspector's "Set to" slider uses `SliderScale` (moved to `Controls/Fields/SliderScale.swift`) for one device's range or the shared range of several (narrowest bounds, coarsest step), °F at the display step with °C stored; every temperature in the Mac's unit with or without a range (D-111 note); the "Now" line of one device rounds the same way | `Packages/FlowUI/Sources/FlowUI/Controls/Fields/SliderScale.swift`, `CapabilityValueModel+Range.swift`, `CapabilityValueField.swift`, `SetToControls.swift`, `CapabilityNowLine.swift`, `Devices/DeviceControls.swift`, `Inspector/InspectorFieldRow.swift`; tests `SetToRangeTests`; docs (D-115 note, DESIGN §8, ADR 0034 §6, this block, CHANGELOG, FlowUI guide) | Opus | ☑ `6c27f02` |

Hardware checkpoint (CS.6) is closed: fan speed confirmed, coverings not verifiable on the owner's Home. For his
word: the Home wordings ADR 0034 §1 could not verify (fan direction, humidifier thresholds, position state, VOC),
~~whether the inspector's "Set to" temperature should show °F as the device page does (D-111)~~ (decided
2026-11-09: it does, D-111 note), and whether a faucet or irrigation system should get its own type instead of
`valve` (D-113).

Open items (ADR 0034):
- Closed in CS.4: `FlowImporter` reads `requires.app_min_version` (`checkAppVersion`, `requiresNewerApp`), and
  the import sheet refuses a too-new file before the mapping (`ImportPlan.make`). `FlowFormat.currentAppVersion`
  ("0.2.0") must be raised with the app's version.
- Deferred (review 2026-11-07, ADR 0034 §9): per-device HAP `validValues` not honoured (a heat-only thermostat
  accepts "cool" until HomeKit refuses); the display temperature unit is read once at launch (a locale change
  applies at relaunch); `devices_cache.capabilities` / `capability_names` keep old custom slugs until the first
  enumeration (cosmetic, nothing reads them for validation).
- The app declares no version: `FlowFormat.currentAppVersion` must move with the first real bundle version.
- Set to with devices of mixed types offers Off for `thermostat_mode` (`CapabilityChoice.sharedType` is nil); the
  executor refuses it at run time on a heater-cooler.
- ~~The inspector's "Now" shows the display unit next to a °C "Set to" (D-111 open question, owner's word).~~
  Resolved 2026-11-09 (CS.8, D-111 note): "Set to" shows the Mac's unit too, with or without a device range; the
  stored and exported value stays °C.
- A Flow editor already open during the migration may save an old `custom(…)` slug back; the run-time fallback
  (`resolvedCapability`, trigger `legacyAlias`) resolves it. Since `f249d50` an open editor also adopts the
  per-device rewrite (`adoptRewrittenCapabilities`) and the inspector resolves legacy slugs.
- Canvas node text (`CanvasDeviceNames`, `DeviceConditionWording`) reads the raw stored slug until the rewrite
  reaches the open document.
- Log rows moved to an enum or boolean capability keep their raw HAP numbers (a security system's 0 to 4, booleans
  0 / 1) while new rows carry words, so history for a moved characteristic mixes forms. FlowStore has no DeviceKit,
  so a value conversion would need the codec tables copied.
- FlowStore's rewrite returns counts, not Flow ids; the recorder reads the Flows before and after. Returning ids
  would remove that.
- PRD §12 still shows `DeviceBackend.write` returning nothing; the edit to `-> JSONValue` awaits the owner.
- Dashboard panels and saved Data queries that filter `capability = 'custom(…)'` for a moved characteristic are not
  rewritten (release note).
- Covering, door and garage-door position writes are tests and simulator only; a future user with one is asked to
  confirm (research note, "Not verified on hardware").
- Home wordings for fan direction, humidifier thresholds, position state and VOC are still unverified against a
  running Home (CS.6 closed without them).
- Per-device ranges: `Device.capabilityRanges` exists since CS.7 (2026-11-07) and the device page uses it, but Flow
  validation still uses the static bounds, so a thermostat whose metadata is wider than 10–38 °C cannot be driven
  past them from a Flow. ~~The inspector's "Set to" slider does not take the device's range or step yet.~~ Resolved
  2026-11-09 in CS.8 (`6c27f02`): it does, for one device or the range several share.
- The owner's fans and the ecobee: which step their metadata reports is unknown (research record 2026-11-07); with
  none the fan row reads "Rounded to … by the device" after a write, and the ecobee would step in whole °F.
- D-114 and D-115 are Proposed (owner's word); the tick inset under the system slider
  (`Metrics.SliderSteps.trackInset`) is a guess until the on-app pass.
- Two Macs with different locales read the same temperature event differently in `value_text` (the number is the
  same); notifications follow the Mac that sends them.

**OAuth 2.0 credentials (2026-11-09, ADR 0035).**

The owner's first non-HomeKit Flow checks an email inbox daily; it needs a credential whose token the provider
refreshes. ADR 0035 (Proposed) adds the credential kind `oauth2` (Authorization Code + PKCE, loopback redirect on the
fixed port 8644, the user's own Google client, tokens in the Keychain under the credential's name, one refresh actor);
D-116 to D-118 (Proposed) give the sheet, the table and the run wording; `docs/guides/google-oauth.md` is the owner's
end-to-end check. No new action, no HTTP Request config change, nothing in FlowEngine or FlowFormat. Order: OA.1 merges
before OA.2 (FlowServices compiles against the new FlowStore API), OA.2 before OA.3; OA.4 after the owner accepts the
ADR and the PRD sentences in the OA.0 report; OA.5 is the owner's own sign-in on main.

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| OA.0 | Docs: ADR 0035, index row, D-116 to D-118, DESIGN §10 Credentials, `docs/CLAUDE.md` (`guides/`, last D), the Google how-to, this block; PRD sentences proposed in the report, not edited | `docs/adr/0035-oauth2-credentials.md`, `docs/adr/README.md`, `docs/DECISIONS.md`, `docs/DESIGN.md`, `docs/CLAUDE.md`, `docs/guides/google-oauth.md`, `docs/PLAN.md` (this block) | Fable | ◐ on `p1/oauth-adr`; ⏸ owner's acceptance of ADR 0035, D-116 to D-118 and the PRD sentences |
| OA.1 | FlowStore: `CredentialKind.oauth2`; `CredentialRecord` gains `oauthProvider`, `oauthClientId`, `oauthScopes`, `oauthStatus` (`OAuthCredentialStatus`: `signed_in` / `needs_sign_in`), `oauthRefreshedAt`, `oauthEndpoints` (JSON); migration `v010_oauth_credentials` (nullable columns only); repository setters `setOAuthStatus(_:refreshedAt:named:)`; fixture `schema-v10.sql`, head assertions, upgrade test from v9 with rows, record round trip | `Packages/FlowStore/Sources/FlowStore/Records/CredentialRecord.swift`, `CredentialRepository.swift`, `Migrations/V010OAuthCredentials.swift`, `Migrations/Migrator.swift`; `Tests/FlowStoreTests/Fixtures/schema-v10.sql`, `SchemaFixtureTests.swift`, `AppDatabaseTests.swift`, `MigrationTests.swift`, `CredentialRepositoryTests.swift`; `Packages/FlowStore/CLAUDE.md` | Sonnet | ☐ |
| OA.2 | FlowServices `OAuth/`: `OAuthProvider` + `OAuthProviderPresets` (Google, Custom), `PKCE` (CryptoKit SHA-256, `SecRandomCopyBytes`), `OAuthTokenSet` (JSON in the Keychain item), `OAuthClient` (exchange, refresh, revoke over `HTTPTransport`; https only; never `insecureTLS`), `OAuthTokenService` (actor: 60 s skew, single-flight per name, rotation, `invalid_grant` → `needs_sign_in`), `OAuthCallbackListener` (`NWListener` on `.ipv4(.loopback)`, port injected, one callback, constant-time `state`, static pages, 5 min), `OAuthSignIn` (one sign-in, outcome enum), `OAuthAwareSecretStore` (wraps the runtime's store; error codes `credential_needs_sign_in`, `credential_refresh_failed` on `HTTPRequestExecutor.ErrorCode`); `AppRuntime.start` wraps `makeSecrets`; `CredentialMetadata` carries the OAuth fields; logger category `oauth`, reasons only; the package's allowed frameworks gain CryptoKit (`Package.swift` needs nothing; `check-imports.sh` forbids nothing here; root `CLAUDE.md` line "FlowServices may use …" is updated in OA.4). Tests: RFC 7636 appendix B vectors, exchange / refresh / rotation / `invalid_grant` / 5xx over the transport twin, listener on an ephemeral port (one callback, mismatch, second request, timeout with an injected clock), single-flight (10 readers, 1 refresh), pass-through for other kinds, `SecretRedactor` masks `access_token` / `refresh_token` / `client_secret` | `Packages/FlowServices/Sources/FlowServices/OAuth/*` (new), `Secrets/KeychainSecretStore.swift` (`CredentialMetadata` only), `HTTP/HTTPRequestExecutor.swift` (two `ErrorCode` constants), `Runtime/AppRuntime.swift` (the wrap in `start`); `Tests/FlowServicesTests/OAuth/*` (new); `Packages/FlowFormat/Tests/FlowFormatTests/SecretRedactorTests.swift` (three cases); `Packages/FlowServices/CLAUDE.md` | Opus | ☐ after OA.1 |
| OA.3 | FlowUI: Credentials sheet gains the OAuth 2.0 kind (D-116: provider popup, client id, write-only client secret, scopes, Custom endpoints, Sign in / Waiting… / Cancel / result lines), `CredentialsModel` gains status, `signIn(name:)` and `cancelSignIn()` over `OAuthSignIn` and opens the URL as `SystemSettingsLink.open` does, table kind text and the "Sign in again" `BadgePill` + row menu item (D-117), `CredentialsFormat.kindLabel` for `oauth2`, the Webhook Secret popup filters `oauth2` out (D-118); tokens for new sizes; hosted tests with a fake sign-in | `Packages/FlowUI/Sources/FlowUI/Credentials/CredentialSheets.swift`, `Credentials/OAuthCredentialForm.swift` (new), `Credentials/CredentialsModel.swift`, `Credentials/CredentialsTable.swift`, `Credentials/CredentialTableListing.swift`, `Credentials/CredentialsContentView.swift`, `Inspector/InspectorData.swift` and `Inspector/InspectorFieldRow.swift` (the Webhook secret popup's names, `credentialNames`, drop `oauth2`), `Theme/DesignTokens.swift` (additions at the end); `Tests/FlowUITests/Credentials/*`; `Packages/FlowUI/CLAUDE.md` | Opus | ☐ after OA.2 |
| OA.4 | Docs close: PRD sentences applied after the owner's approval (§5.4 port 8644, §5.5, §6, §7.2 A1, §9.1), root `CLAUDE.md` framework line, DESIGN §12 rows 32 and 43, D-116 to D-118 status, ADR 0035 Status, `CHANGELOG.md`, this block | `docs/PRD.md`, `CLAUDE.md` (root), `docs/DESIGN.md`, `docs/DECISIONS.md`, `docs/adr/0035-oauth2-credentials.md`, `CHANGELOG.md`, `docs/PLAN.md` (this block) | Sonnet | ☐ after the owner's word |
| OA.5 | Owner's end-to-end check on main: `docs/guides/google-oauth.md` parts 1 to 3 with his own Google project and account; result (sign-in, first run, a refresh after an hour, and the 7-day Testing-status expiry if he keeps the project in Testing) recorded in `docs/research/2026-MM-DD-google-oauth-check.md`; takes the screenshots listed in `docs/guides/images/google-oauth/README.md` | `docs/research/2026-MM-DD-google-oauth-check.md` | Jorge with Fable | ⏸ |
| OA.6 | Review: independent read-only pass over OA.1 to OA.3 (no token, code, `state` or account in any log, event, error or document; constant-time `state`; one callback; https-only endpoints; single-flight under contention; migration from v9 with rows), full checks, CI | review | Fable | ☐ |
| OA.7 | Guide screenshots: the owner takes the Google Cloud shots while doing OA.5 and the Sereno sheet shots after OA.3, per `docs/guides/images/google-oauth/README.md`; an agent then swaps the comment slots in the guide for image lines | `docs/guides/google-oauth.md`, `docs/guides/images/google-oauth/*.png` | Jorge, then Sonnet | ⏸ after OA.3 and OA.5 |

Open questions for the owner (ADR 0035): the HTTP Request `credential` field (ADR §1, deferred; a D-row if wanted);
best-effort revoke on delete (ADR §6, proposed yes); the "Sign in again" pill versus a Status column (D-117); whether
the Google project stays in Testing (7-day sign-ins) or is published unverified; a model step over the emails
(a later ADR).

**Custom capability aliases (2026-11-15, ADR 0037).**

The owner asked for "a capabilities mapper" so vendor characteristics "show up pretty in the rest of the app" (his
words in ADR 0037 and D-130). Mockup `mockups/08-capability-mapper.html` (branch `p1/capability-mapper-mockup`) drew
it; he said "it looks good. prepare to implement while I do a final review on my phone." ADR 0037 (Proposed) is one
alias per characteristic type UUID (name, unit, kind, Treat as, Writable, Hidden) in a FlowStore table, a Settings pane,
the backup at `format_version` 3 and a `sereno.capability_aliases` document; slugs never change. D-130 to D-132
(Proposed) are the pane, the sheet and where the name shows. Code starts on the owner's go. Order: CA.1 merges before
CA.2 and CA.3 (both compile against the DeviceKit types), CA.4 after CA.2 and CA.3, CA.5 after CA.4, CA.6 last; CA.2
and CA.3 share no file. This block takes the `CA.` prefix like `CS.` and `OA.`: "slice 9" is the marketing page in the
2026-10-29 note above. About two Opus days.

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| CA.0 | Docs: ADR 0037, index row, D-130 to D-132, `docs/CLAUDE.md` D counter, this block | `docs/adr/0037-custom-capability-aliases.md`, `docs/adr/README.md`, `docs/DECISIONS.md`, `docs/CLAUDE.md`, `docs/PLAN.md` (this block) | Fable | ◐ on `p1/adr-0037`; ⏸ owner's acceptance of ADR 0037 and D-130 to D-132, and his two answers (ADR §12) |
| CA.1 | DeviceKit model and resolution (ADR 0037 §1 to §3, §7): `CapabilityAlias` (kind, range, list, treat_as, writable, hidden; `validate`), `CapabilityAliasTable`; `HAPMetadata.format`, `Device.characteristicMetadata`, `Device.capabilityAliases`, `Device.aliasedCapabilities` (none in `Codable`), `Device.displayName(of:)` prefers the alias, `canWrite` reads Writable for a custom under HomeKit's flag; `DeviceHub.setCapabilityAliases(_:)` applied to every device handed out, `read` / `write` translate a treated slug; a Device Event registration on a treated slug also watches the custom slug; `DeviceActionExecutor.check` resolves legacy then alias and validates a custom write against the alias. Tests: `CapabilityAliasTests` (validate, name rules, kind and Treat-as agreement), `DeviceAliasResolutionTests` (names, treated capability present, translation, `canWrite`, Writable off refused, HomeKit read-only wins), a trigger test in `Triggers/` (treated slug fires from the custom event), a fixture device with two custom characteristics in both `devices.json` | `Packages/DeviceKit/Sources/DeviceKit/CapabilityAlias.swift` (new), `Device.swift`, `DeviceHub.swift`, `HomeKit/HAPSnapshots.swift`, `HomeKit/HomeKitMapping.swift` (metadata of customs only), `Triggers/DeviceTriggerRegistration.swift`, `Triggers/DeviceEventSource.swift`, `Executors/DeviceActionExecutor.swift`, `Sources/HomeKitAdapter/HomeKitValueCoding.swift` (format only); `Tests/DeviceKitTests/CapabilityAliasTests.swift` (new), `DeviceAliasResolutionTests.swift` (new), `Triggers/`, `Executors/DeviceActionExecutorTests.swift`, `Resources/devices.json`, `Fixtures/devices.json`, `Fixtures/README.md`; `Packages/DeviceKit/CLAUDE.md` | Opus | ☑ on `p1/ca1` (also: hub refuses a custom write without a Writable alias; HomeKit custom bindings write when HomeKit marks them writable; `SimulatedBackend` writes customs the hub let through (6c5541d)) |
| CA.2 | FlowStore (ADR 0037 §5): migration `v011_custom_capability_aliases` creating `capability_aliases`, `CapabilityAliasRecord`, `CapabilityAliasRepository` (list, upsert, remove, replace-all for restore; `StoreTimestamp`), `SchemaMigrator.latestVersion` 11. Tests: `schema-v11.sql`, head assertions in `SchemaFixtureTests` and `AppDatabaseTests`, upgrade test from v10 with rows in `MigrationTests`, `CapabilityAliasRepositoryTests` (round trip, list JSON, Writable default 0), the query guard refusing `capability_aliases` by name | `Packages/FlowStore/Sources/FlowStore/Migrations/V011CustomCapabilityAliases.swift` (new), `Migrations/Migrator.swift`, `Records/CapabilityAliasRecord.swift` (new), `CapabilityAliasRepository.swift` (new); `Tests/FlowStoreTests/Fixtures/schema-v11.sql` (new), `SchemaFixtureTests.swift`, `AppDatabaseTests.swift`, `MigrationTests.swift`, `CapabilityAliasRepositoryTests.swift` (new), `UserTablesQueryTests.swift` (one case); `Packages/FlowStore/CLAUDE.md` | Sonnet | ☑ |
| CA.3 | FlowFormat (ADR 0037 §6): `CapabilityAliasesDocument` (`sereno.capability_aliases` v1, strict keys, deterministic encoding, `writable` always written false and ignored on read), `CapabilityAliasesValidator` (UUID shape, name rules, Kind and Treat-as agreement, `treat_as` in the 49 slugs), `BackupDocument` `format_version` 3 with `capability_aliases` optional on read, `SecretRedactor` over both, `sereno-validate` picking the format, `DocumentReport` lines. Tests: `CapabilityAliasesDocumentTests` (round trip byte-equal with a fixture the app exports, unknown key refused, Writable true read as off), `CapabilityAliasesValidatorTests`, `BackupDocumentTests` (v1, v2, v3 decode), `SecretRedactorTests` (a token-shaped label is masked), `DocumentReportTests` (one aliases case); fixture `Fixtures/samples/eve-energy.capability_aliases.json` | `Packages/FlowFormat/Sources/FlowFormat/CapabilityAliasesDocument.swift` (new), `CapabilityAliasesValidator.swift` (new), `BackupDocument.swift`, `SecretRedactor.swift`, `DocumentReport.swift`, `Sources/sereno-validate/main.swift`; `Tests/FlowFormatTests/CapabilityAliases*.swift` (new), `BackupDocumentTests.swift`, `SecretRedactorTests.swift`, `DocumentReportTests.swift`, `Fixtures/`; `Fixtures/samples/eve-energy.capability_aliases.json` (new), `Fixtures/README.md` (one row); `Packages/FlowFormat/CLAUDE.md` | Sonnet | ☑ |
| CA.4 | FlowServices wiring (ADR 0037 §7): `AppRuntime.start()` loads the table and pushes it into the hub; `AppRuntime+CapabilityAliases` (list with device counts and last values, save, remove, import with Replace / Keep mine, export, restore from a backup with Writable off), every change pushed into the hub at once and a `RuntimeEvent` posted; the backup export and import carry `capability_aliases`; the diagnostics document does not. Tests: `CapabilityAliasRuntimeTests` (load at start, change reaches `hub.devices()`, treated slug readable through the runtime, Writable off after import and restore, no alias text in any log line), `AppRuntimeExportTests` and `AppRuntimeImportTests` (a v3 backup with aliases, a v2 one without) | `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime.swift` (`start` only), `Runtime/AppRuntime+CapabilityAliases.swift` (new), `Runtime/AppRuntime+Export.swift`, `Runtime/AppRuntime+Import.swift`, `Runtime/RuntimeEvent.swift`; `Tests/FlowServicesTests/Runtime/CapabilityAliasRuntimeTests.swift` (new), `Runtime/AppRuntimeExportTests.swift`, `Runtime/AppRuntimeImportTests.swift`; `Packages/FlowServices/CLAUDE.md` | Opus | ☑ |
| CA.5 | FlowUI (D-130 to D-132): `SettingsPane.customCapabilities` with its deep link, `CustomCapabilitiesPane` on `SectionGrid` with the D-106 header menus, the D-103 Filter, the inline Name field, the copy cell (`CopyButton`), the ⋯ menu, ⌘C / ⌘V in `ShellKeyCommands` and the paste sheet in `Import/`; `CustomCapabilitySheet` (D-131) with the Kind segments, the Values table, the Treat-as popup filtered by kind and unit, the Writable and Hidden switches and the confirm sheet naming Flows; the device page Other rows with the pill, "Name this…" and the ⋯ menu, treated rows in Controls / Readings; the Devices table Readings cell; the pickers' rows and last row; the node subtitle; the Device events tooltip; `value_text` with labels; tokens for the new sizes at the end of `DesignTokens`. Tests: `CustomCapabilitiesPaneTests` (listing, order, count line, search, filters), `CustomCapabilitySheetTests` (defaults from metadata, validation, Treat-as filtering), `DeviceFormattingTests` (label and unit), `CanvasSubtitleTests`, `CapabilityChoiceTests` (groups, pill, hidden), hosted counts in `SectionGridInvalidationTests`, `FormChecklistTests` for the sheet | `Packages/FlowUI/Sources/FlowUI/Settings/SettingsPane.swift`, `Settings/SettingsView.swift`, `Settings/CustomCapabilitiesPane.swift` (new), `Settings/CustomCapabilitySheet.swift` (new), `Settings/CustomCapabilitiesModel.swift` (new), `Shell/ShellKeyCommands.swift`, `Import/CapabilityAliasesPastePlan.swift` (new), `Devices/DevicePageView.swift`, `Devices/DeviceReadings.swift`, `Devices/DeviceLabels.swift`, `Controls/Fields/CapabilityListing.swift`, `Controls/Fields/CapabilityPickerPopover.swift`, `Canvas/CanvasSubtitles.swift`, `Data/BuiltInTable.swift`, `Theme/DesignTokens.swift` (additions at the end); `Tests/FlowUITests/Settings/CustomCapabilit*.swift` (new), `Devices/DeviceFormattingTests.swift`, `Canvas/CanvasSubtitleTests.swift`, `Controls/CapabilityChoiceTests.swift`, `Controls/SectionGridInvalidationTests.swift`, `Inspector/FormChecklistTests.swift`; `Packages/FlowUI/CLAUDE.md`, `Settings/` guide line in `Sources/FlowUI/Devices/CLAUDE.md` | Opus | ☐ after CA.4 |
| CA.7 | Deep link `custom-capabilities/<UUID>` (`SettingsPane.init(deepLink:)`) so "Edit custom capability…" and "Name this…" on a device page open the pane with that row selected (ADR 0037 notes (h)) | `Packages/FlowUI/Sources/FlowUI/Settings/`, `Packages/FlowUI/Sources/FlowUI/Devices/` (the two menu actions), their tests | Sonnet | ☐ |
| CA.8 | Rows expand to the devices that use them (D-135, owner 2026-11-16): per-row expansion in `SectionGrid` (`SectionGridExpansion`, `SectionGridDetail`, nested rows as keyboard stops), the pane's Device · Room · Value table, a nested row opens the device page (`AppModel.showDevicePage`), open rows kept for the window (`AppModel.customCapabilitiesExpanded`, so Back from a device page finds them open); sheet fixes: Hidden row "On" / "Off" so its label sits on the switch's line, Used-by on its own truncated line above the buttons, the Writable band inset and cleared by any edit (D-131 note) | `Packages/FlowUI/Sources/FlowUI/Settings/{CustomCapabilitiesPane,CustomCapabilitySheet,CustomCapabilitiesModel}.swift`, `Packages/FlowUI/Sources/FlowUI/Controls/SectionGrid/`, `Theme/DesignTokens.swift` (append), tests, docs | Opus | ☑ on `p1/ca-usage` |
| CA.6 | Skill and docs close (ADR 0037 §9, ADR 0036 contract): the custom slug paragraph in `SKILL.md` and `references/actions.md`, the aliases document in `references/` with the `eve-energy` example (asserted byte for byte by `SkillExamplesTests`), DESIGN §10 (the pane, the sheet, the device page and table rules from D-130 to D-132) and §12 rows 30, 27, 28 plus a row for the pane, D-130 to D-132 status, ADR 0037 Status and notes, `CHANGELOG.md`, `README.md` (one line), this block; then the independent read-only review (no alias text in logs, Writable off on every entry path, HomeKit's flag wins, migration from v10 with rows, no device name in the document), full checks, CI, signed build | `.claude/skills/sereno-flows/SKILL.md`, `.claude/skills/sereno-flows/references/actions.md`, `references/capability-aliases.md` (new), `references/examples/eve-energy.capability_aliases.json` (new), `Packages/FlowFormat/Tests/FlowFormatTests/SkillExamplesTests.swift`, `docs/DESIGN.md`, `docs/DECISIONS.md` (status only), `docs/adr/0037-custom-capability-aliases.md`, `CHANGELOG.md`, `README.md`, `docs/PLAN.md` (this block) | Sonnet, then Fable | ☐ after CA.5 |

Open questions for the owner (ADR 0037 §12): energy readings (`power`, `energy`, `voltage`, `current`) as standard
capabilities in an ADR 0034 follow-up, or kept custom and only named; whether the sereno-flows skill should write
`sereno.capability_aliases` documents itself or only read the ones pasted into the conversation. Departures from the
mockup, for his eye: a List alias has no Treat as in this release (ADR §2); the table's Writable switch opens the sheet
instead of flipping (pin 3); a Hidden switch exists (pin 4); the pane's row opens on ↩ or a double click because the
Name cell takes the single click (D-130).

Still open for the owner, as built (ADR 0037 notes, 2026-11-16): the two ADR §12 questions above (energy readings; the
skill writing alias files, the skill's reference says "owner decision pending" and allows writing only when asked);
and whether unnamed customs should stay out of the Devices table's Readings cell, "+N other" count included (a literal
reading of D-132 that replaces D-83's table clause; ADR notes (i)).

**Touch ID confirmation (2026-11-15, ADR 0038).**

The owner asked to "add the touchid as a verification step if it's not too bad" (2026-11-15). ADR 0038 (Proposed) is a
confirmation step, not a login: `LocalAuthentication`'s device-owner policy (Touch ID, else the account password; an
Apple Watch counts) on five UI gestures only (enabling a Flow with a lock / security-system / garage-door write, or
saving an enabled Flow that gained one; binding the webhook server to `0.0.0.0`; Export everything and Export
diagnostics; Delete credential; turning the setting off), never in the runtime. D-133 (Proposed) is the Settings ›
General switch and the prompt's place. The owner asked for it, so TI.1 starts without waiting for the acceptance; the
ADR and D-133 stay Proposed until he says so (both Accepted 2026-12-06). One Opus day; TI.2 after it. This block takes the `TI.` prefix.

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| TI.0 | Docs: ADR 0038, index row, D-133, `docs/CLAUDE.md` D counter, this block | `docs/adr/0038-touch-id-confirmation.md`, `docs/adr/README.md`, `docs/DECISIONS.md`, `docs/CLAUDE.md`, `docs/PLAN.md` (this block) | Fable | ◐ on `p1/touchid-adr`; ⏸ owner's acceptance of ADR 0038 and D-133 |
| TI.1 | Code (ADR 0038 §2 to §4): FlowUI `HostStatus.sensitiveConfirmation` (`unavailable` / `off` / `on`), `HostServices.setConfirmSensitiveActions(_:)` and `confirmSensitiveAction(reason:) async -> Bool` with additive defaults (`NoHostServices` never prompts); `SensitiveWrites.find(in:deviceType:)` (pure; `lock`, `security_system`, `target_position` on a `garage_door` or "any device", `mode: set` only, disabled nodes count) and the reason builder in product words; `AppModel.confirmSensitive(_:)` (returns `true` unless `on`, one prompt at a time, blocks Back / Forward while up); the gates: `AppModel.setEnabled(true, for:)`, `EditorDocument.performSave()` for an enabled Flow that gained a sensitive write (cancel restores the saved version as one undo entry, no retry until the next edit), `SettingsModel.applyWebhook()` when `bindLAN` turns on, `ExportModel.exportEverything()` / `exportDiagnostics()`, `CredentialsModel.delete(name:)` after the uses check, the setting's own off; Settings › General "Security" group (D-133) in `GeneralPane` over `StartupModel`; App: `SerenoHostServices` reads `canEvaluatePolicy` at launch and on pane appearance, persists `ui.confirmSensitiveActions` (default on), `SensitiveActionConfirmer` runs a fresh `LAContext` per prompt (`deviceOwnerAuthentication`; every error is `false`; refusals logged as a count, no names), then `xcodegen generate --spec App/project.yml`; `check-imports.sh` rule: `import LocalAuthentication` only under `App/Sereno/`. Tests: `SensitiveWritesTests` (new), `SensitiveActionsTests` (new; `StubHostServices` records reasons: each gesture asks once with its reason, cancel changes nothing, `off` / `unavailable` never ask, a second gesture during a prompt is refused), `StartupModelTests` (row hidden when `unavailable`, setter called), `ExportModelTests`, `CredentialsModelTests`, `SettingsTests` (webhook) | `Packages/FlowUI/Sources/FlowUI/App/HostServices.swift`, `App/SensitiveWrites.swift` (new), `App/AppModel+SensitiveActions.swift` (new), `App/AppModel+Flows.swift`, `App/AppModel+Navigation.swift` (`isNavigationBlocked` only), `App/EditorDocument.swift`, `Settings/StartupModel.swift`, `Settings/GeneralPane.swift`, `Settings/SettingsModel.swift`, `Settings/ExportModel.swift`, `Credentials/CredentialsModel.swift`, `Credentials/CredentialSheets.swift`; `Tests/FlowUITests/App/SensitiveWritesTests.swift` (new), `App/SensitiveActionsTests.swift` (new), `Settings/StartupModelTests.swift`, `Settings/ExportModelTests.swift`, `Settings/SettingsTests.swift`, `Credentials/CredentialsModelTests.swift`; `Packages/FlowUI/CLAUDE.md`; `App/Sereno/HostServices.swift`, `App/Sereno/SensitiveActionConfirmer.swift` (new), `App/CLAUDE.md`; `scripts/check-imports.sh`, `scripts/CLAUDE.md` | Opus | ☑ on `p1/ti1` (list extended by the orchestrator with `Settings/SettingsView.swift` and `Credentials/CredentialsView.swift`, one argument each, to wire the webhook and credential gates) |
| TI.2 | Docs close: DESIGN §10 (the Security group, the hidden-switch note, where the prompt appears) and §12 row 30, D-133 status, ADR 0038 Status and notes, ADR 0016 (the import rule, dated note), `CHANGELOG.md`, `README.md` (one line), this block; then the independent read-only review (no Flow, device or credential name in any log line; the runtime has no prompt path; `NoHostServices` never prompts; cancel on each of the five gestures changes nothing; the Keychain items are untouched), full checks, CI, signed build | `docs/DESIGN.md`, `docs/DECISIONS.md` (status only), `docs/adr/0038-touch-id-confirmation.md`, `docs/adr/0016-package-layering-homekit-import-rule.md`, `CHANGELOG.md`, `README.md`, `docs/PLAN.md` (this block) | Sonnet, then Fable | ☑ docs on `p1/launch-close` (2026-11-15); ADR/D-133 acceptance awaits the owner's hands-on; the independent review and CI stay with Fable |

Open for the owner (ADR 0038): whether a cancelled save of an enabled Flow should instead save the Flow disabled
(the ADR reverts to the last saved version, one ⌘Z away); whether Exporting one Flow should prompt too (the ADR says
no: names and device refs only); whether the Delete Flow confirmation should join the list (the ADR leaves it to
D-105). Hands-on after TI.1: Touch ID, the password fallback, an Apple Watch, cancel on each gesture, the switch off.

**Trigger options (owner, 2026-11-16).**

The owner wants Device Event triggers that say more without a new node type (the eleven actions stay, ADR 0005):
first a state that must last ("toilet light off for 10 minutes → read fan → fan on? → fan off": one run per real
ten-minute-off, not a run per light-off plus a Delay). Semantics in ADR 0025 §3, notes 2026-11-16; UI rule D-136.
This block takes the `TO.` prefix.

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| TO.1 | `held_for` on the Device Event trigger: `DeviceEventConfig.heldFor` (`DurationLiteral`, at least 1 s, state conditions only, not with `debounce_ms`; shape gains `held_since`, `held_for_seconds`), holds in `DeviceEventSource` (start on true, cancel on false, no restart while true, fire once, re-arm after false → true, per device for `any`, cancelled on unregister and stop, armed at registration from the time the source saw the value change, else registration time; one stretch never fires twice), refused on a button; inspector "Held for" row and canvas "for 10 min" (D-136, `FieldSchema.isDisabled`); skill reference and the `fan-off-after-light` example; ADR 0025 note, DESIGN §3 and §8, CHANGELOG | `Packages/FlowEngine/Sources/FlowEngine/Config/DeviceEventConfig.swift`, `Packages/DeviceKit/Sources/DeviceKit/Triggers/`, `Packages/FlowUI/Sources/FlowUI/Inspector/{ActionSchemas,FieldSchema,InspectorFieldRow}.swift`, `Packages/FlowUI/Sources/FlowUI/Canvas/CanvasSubtitles.swift`, tests in FlowEngine, DeviceKit, FlowServices, FlowUI and `SkillExamplesTests`, `.claude/skills/sereno-flows/`, docs | Opus | ☑ on `p1/held-for` |
| TO.2 | Device Event on several devices: `device_ids` like Device Action (one subscription per device, each device holds and debounces on its own; the inspector's multi-device field), skill reference | DeviceKit `Triggers/`, FlowEngine `DeviceEventConfig`, FlowUI `ActionSchemas`, skill | Opus, ~half a day | ☐ |
| TO.3 | Device Action `history` read mode: a capability and a window ("30m"); the readings from the device log returned as a list so templates can count, average or filter them; keeps "no SQL in a Flow". Needs an ADR first | ADR, FlowEngine `DeviceActionConfig`, DeviceKit or FlowServices executor over the device log, FlowUI, skill | Opus, ~a day (the owner likes the idea) | ☐ |

**Inspector redesign (owner, 2026-11-16, mockup 09).**

The owner: "for http requests, I like the postman like, option A. but only for http requests, I don't like this
option for device events. I still like 'alt b' for device actions just cleaned up." B for every node and Flow
settings (D-137), A for HTTP Request (D-138); one inspector shell, two bodies. This block takes the `I.` prefix.

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| I.1 | The cleaned-up form (B): header with "<Type> · <slug> auto/edited" and no description; `InspectorProblems` replaces `InspectorBanner` (each problem once: under its field with the control outlined, or the thin top line with "Show on canvas ›", "Jump to first ›" only while the field is scrolled away; the open-device line only by the Device field); hairlines instead of CONFIGURATION / SETTINGS; key/value sections (`KeyValueEditor` `.compact`, `KeyValueRows`) with the one-line empty state and the ⋯ menu; labels stay leading (D-60 note) | `Packages/FlowUI/Sources/FlowUI/Inspector/**`, `Theme/DesignTokens.swift` (append), `Tests/FlowUITests/Inspector/**`, docs | Opus | ☑ on `p1/inspector` |
| I.2 | HTTP Request (A): `FieldSchema.httpPlacement` / `HTTPRequestLayout`, request bar, tab strip with counts and problem dots, ⌘⌥← / ⌘⌥→, the grid (`KeyValueEditor` `.grid`: tick box, ghost row, Table / Raw; unticked rows only in `InspectorViewState`), Auth (`HTTPAuth`, no config field, "Custom"), Settings with On error / Retry / Timeout (footer keeps Test), the problems pill | same | Opus | ☑ on `p1/inspector` |
| I.4 | Follow-ups: the ⌘⌥← / ⌘⌥→ "Switch inspector tab (HTTP Request)" row in the help overlay (`KeyboardMap`, `MenuTests`); ↩ in the last grid row's value starts a row and focuses its key (`KeyValueRows.returnInValue(of:)`; ↩ elsewhere unchanged), plain-value cells here, template cells in I.5; Auth's Basic help line "The credential holds the base64 of user:password; Sereno sends it as-is." | Inspector, `Palette/KeyboardMap.swift`, `Tests/FlowUITests/Palette/MenuTests.swift` | Opus | ☑ on `p1/inspector` |
| I.5 | ↩ in a template-valued grid cell: `TemplateEditorController.onReturn` takes a lone ↩ (single-line, autocomplete closed, no modifier; `takesReturn`), wired through `TemplateEditor` / `TemplateTextView`; ⇧↩ and ↩ in the open list keep their meaning | `Template/TemplateEditorController.swift`, `TemplateEditor.swift`, `TemplateTextView.swift`, Inspector, `TemplateEditorControllerTests` | Opus | ☑ on `p1/inspector` |
| I.3 | Left out: ⇥ from the last value into the ghost row (⇥ follows the system order); the mockup's "A GET request sends no body" note in the Body tab; the problem list's "Jump ›" focuses only template fields (others are scrolled to); the Sample event and Test result keep their capitalised headings (outside the form); a hands-on pass on the app (built `--no-sign`, not launched) | Inspector | — | ☐ |

**MCP server (owner, 2026-11-17, ADR 0039).**

The owner, 2026-11-17: "It would help continue developing this platform by giving you the ability to actually check
or create stuff", then on the design: "HTTP is great. Read and author only. Go ahead." ADR 0039 (Proposed) puts a
Streamable HTTP MCP server inside the app on `127.0.0.1:8643` (the port ADR 0020 reserved), bearer token in the
Keychain behind its own `MCPTokenStore` (not a credential), ten read-and-author tools (`list_devices`, `list_flows`,
`get_flow`, `validate_flow`, `create_or_update_flow`, `list_runs`, `get_run`, `query_table`, `runtime_status`,
`list_credentials`), no run, enable, delete or device write; every Flow it writes lands disabled. It supersedes ADR
0008 (stdio) and moves the server up from phase 2 to the end of phase 1. D-139 (Proposed) is the Settings › Claude
pane; ADR 0038 gains the four Touch ID gestures. v1 speaks the handshake revisions `2025-11-25`, `2025-06-18` and
`2025-03-26`; the `2026-07-28` era is a follow-up (ADR 0039 "Negative / risks"). This block takes the `M.` prefix.

| id | task | files (exclusive) | owner model | status |
|---|---|---|---|---|
| M.0 | Docs: ADR 0039, index row, ADR 0008 superseded, ADR 0036 and 0038 dated notes, D-139, `docs/CLAUDE.md` D counter, this block | `docs/adr/0039-mcp-server-loopback-http.md`, `docs/adr/README.md`, `docs/adr/0008-*.md`, `docs/adr/0036-*.md`, `docs/adr/0038-*.md`, `docs/DECISIONS.md`, `docs/CLAUDE.md`, `docs/PLAN.md` (this block) | Fable | ☑ on `p1/mcp-adr`; ⏸ owner's acceptance of ADR 0039 and D-139, and the three PRD sentences below |
| M.1 | Protocol, token store, tools, tests (ADR 0039 §1 to §5): `MCPServer` actor copying `WebhookServer`'s lifecycle over the shared `HTTPRequestParser` / `HTTPResponseWriter` / `NetworkIO`; `MCPProtocol` (the six checks in order, `initialize` / `notifications/initialized` / `ping` / `tools/list` / `tools/call`, the empty `400` for an unsupported `MCP-Protocol-Version`); `MCPTokenStore` with Keychain and in-memory stores; the ten tools as pure functions over runtime seams, `isError` rules, redaction and caps on `get_run`, candidate ranking on `create_or_update_flow`, refusal to replace an enabled Flow; `AppRuntimeConfiguration.mcp`, `AppRuntime+MCP.swift` (`start()` / `stop()` wiring, `reconfigureMCP`, `mcpToken`, `rotateMCPToken`), `RuntimeStatus.mcp` + `consoleLines` + `RuntimeStatusReport` mirror, `RuntimeEvent.mcpChanged`; FlowStore `SettingsKey.mcpEnabled` / `mcpPort` and the bound-parameter accessors over `builtin_flows` / `builtin_flow_runs`; tests per the ADR's test plan | `Packages/FlowServices/Sources/FlowServices/MCP/**` (new), `Runtime/AppRuntime+MCP.swift` (new), `Runtime/AppRuntime.swift` (configuration, start/stop, status), `Runtime/RuntimeStatus.swift`, `Runtime/RuntimeEvent.swift`, `Diagnostics/RuntimeStatusReport.swift`, `Packages/FlowStore/Sources/FlowStore/SettingsKeys.swift`, one new FlowStore view accessor file, `Packages/FlowServices/Tests/FlowServicesTests/MCP/**` (new), FlowStore tests for the accessors | Opus | ☐ |
| M.2 | Settings › Claude pane (D-139), `SensitiveReason` cases and the four gates (ADR 0038 note 2026-11-17), `SettingsPane.claude` with its deep links, `SettingsModel` apply / rotate / reveal / copy, DESIGN §10 one sentence, D-139 status note; tests over `StubHostServices` | `Packages/FlowUI/Sources/FlowUI/Settings/**`, `Packages/FlowUI/Sources/FlowUI/App/SensitiveWrites.swift`, `Packages/FlowUI/Sources/FlowUI/App/AppModel+SensitiveActions.swift`, `Packages/FlowUI/Tests/FlowUITests/Settings/**`, `docs/DESIGN.md` (§10 one sentence), `docs/DECISIONS.md` (D-139 status only) | Opus | ☐ |
| M.3 | Skill §11 "With the Sereno MCP server connected" (ADR 0036 note), `Packages/FlowServices/CLAUDE.md` (the `MCP/` row, invariants: token never logged, run payloads redacted on this surface), `README.md` "Claude access" under "Writing Flows with Claude" (the connect line, Rotate), `CHANGELOG.md` | `.claude/skills/sereno-flows/SKILL.md`, `Packages/FlowServices/CLAUDE.md`, `README.md`, `CHANGELOG.md` | Sonnet | ☑ |
| M.4 | Client-generic naming (owner, 2026-11-17): Settings › MCP (`SettingsPane.mcp`, `MCPPane`, deep links `mcp`, `mcp-server`, aliases `claude`, `claude-access`), no string names a client as the thing allowed; Connect group with the URL (Copy, no prompt), "Copy for Claude Code" and "Copy JSON for other clients" (`AppRuntime.mcpConnectJSON`, `SettingsModel.copyMCPConnectJSON()`, same `mcpCopy` gate); `SensitiveReason` words; ADR 0039 §6 note, D-139 note, DESIGN §10, README "MCP access", CHANGELOG | `Packages/FlowUI/Sources/FlowUI/Settings/**`, `Packages/FlowUI/Sources/FlowUI/App/SensitiveWrites.swift`, `Packages/FlowUI/Tests/FlowUITests/Settings/**`, `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime+MCP.swift`, `Packages/FlowServices/Tests/FlowServicesTests/MCP/MCPRuntimeTests.swift`, `docs/adr/0039-*.md`, `docs/DECISIONS.md`, `docs/DESIGN.md`, `docs/PLAN.md`, `README.md`, `CHANGELOG.md`, `Packages/FlowUI/CLAUDE.md` | Opus | ☑ on `p1/mcp-generic` |

Open for the owner (ADR 0039): the three PRD sentences the ADR needs (`docs/PRD.md` is edited only with his approval):
line 32, D8 "MCP server: phase 2, local stdio only." → "MCP server: end of phase 1, local only, Streamable HTTP on
loopback (ADR 0039); read and author tools, never run, enable or write."; line 129, §5.4 "8643 reserved for a future
MCP socket transport (ADR 0008 keeps MCP on stdio)" → "8643 for the MCP server (ADR 0039; loopback only, no LAN
option)"; line 481, the §16 Phase 2 MCP bullet → the ADR §4 tool list with "saves disabled; `run_flow` and every
device or enable write stay out". Also his call: whether `create_or_update_flow` may replace an enabled Flow (the
ADR refuses and asks the user to disable it first); whether a replace should keep the stored name when the document
renames it (the ADR takes the document's); when to add the `2026-07-28` era (the ADR defers it until Claude Code
stops falling back to `initialize`).
Applied 2026-12-06 (owner's approval): D8, §5.4 and the §16 bullet now follow ADR 0039; `docs/PRD.md` also drops the
stale "no MCP" and "MCP later" phrases. ADR 0039 and D-139 are Accepted.

**UI pass follow-ups (2026-11-05).**

- Verified on the running app (build of `3855901`): one Esc closes the command palette; one Esc clears the sidebar
  search; Esc from the panel editor's SQL field cancels the sheet; the Data table view is pinned top-leading with
  the second column in full; dashboard table panels are pinned top-leading; "Add device"; distinct exclusion picker
  headings; the "Table" segment shows in full.
- Merged after that, not yet verified on the app:
  - One Esc in the Add table, Rename table, Add dashboard and credential sheets, including the secret field, plus a
    `\.submitAction` path for Return (`DataSheets.swift` split, `RoundedTextField`): `bedb050`, merge `294b7e7`.
  - SQL suggestions placed below the caret line: `d77f8ac`, merge `cff27dd`. Three candidate causes were addressed;
    the root cause is not proven.
  - D-76 runs drawer only in Flows (the sidebar "Runs" row now switches to Flows first; the selected run is not kept
    across a section switch) and D-77 Flow chooser only when the sidebar is collapsed: `914aaef`, merge `4c4a4e3`.
  - D-78 one header pattern for section list pages (`SectionListHeader`, Dashboards search): `9f99ca3`, merge
    `1234890`.
  - D-79 capability chips never truncate: `b36e112`, merge `e05cb7f`; the column widths are tokens
    (`p1/cleanup-1105`).
- Owner answers (2026-11-05):
  - Drawer only in Flows: agreed. The sidebar Flows list stays in every section as today.
  - Capability chips: agreed, and the capabilities display needs a design pass ("top tier"); mockup
    `mockups/05-device-capabilities.html` is in progress on `p1/mock-device-capabilities`.
  - One toolbar pattern: agreed.
  - Flow chooser: the owner asked whether it is redundant. Orchestrator's answer: yes while the sidebar is open, so
    it shows only when collapsed; pending the owner's word on removing it entirely.
- Open: PRD §11.1 wireframe still shows `[Flows ▾]` permanently in the toolbar and lists ⌘J for the drawer (stale
  since D-55); the PRD is not edited, awaiting the owner.
- Hand checks owed on the next build: Flow rename Esc cancels; Return in a sheet field confirms exactly once;
  exclusion picker and device picker close on one Esc; Filter and Columns popovers in the Data table view.
- Not covered: light theme, canvas drag.
- Observed:
  - The window reopened at 1024 × 768 instead of its last size; at that size dashboard panel titles truncate and the
    sidebar Flows list is pushed out.
  - Two near-identical search fields: `SectionListHeader`'s and `Data/DataView.swift` `DataSearchField`.
  - Inline fields that still take two Esc presses, by design scope: toolbar Flow name, inspector inline fields,
    JSON editor and viewer, Data table search.

Working rule: hands-on steps are written as outcomes a user can recognise ("Add a dashboard and open it"), one action
per line, no slugs or internal names; the orchestrator keeps the detailed verification for itself. The owner found
the Dashboards page and panel editor steps above "so confusing".

### Open items surfaced in slice 8 wave 1

- Launch-time user-table retention was added in 8.4 (`AppRuntime.swift`); ADR 0032 §3 covered only Prune now.
- `ensureHomeDashboard` can race on first launch; the UI handles it by reloading the dashboard.
- `AppRuntime.dashboards()` lists rows whose definition does not decode, with 0 panels.
- The "Prune now" text was claimed by both list I and list D; it was done in 8.4 (D-68).
- `DataGrid` is bound to `DataModel`, so panels reuse `DataGridHeaderCell` and `DataGridCell`, not the grid
  (ADR 0031 §4 note).
- The grid resize corner shows the column cursor: the macOS bridge has no diagonal cursor (`GridResizeCursor`).
- A bare `dashboards` table is refused by the query allowlist (tested).
- Debounce windows are keyed by trigger and device since 8.10.
- `AppRuntime+TriggerSamples`, `FlowExporter` and `SymbolicFlowExport` needed guards for the `any` sentinel
  (outside list J, accepted).
- FlowEngine's "10 000 parse + render passes under 2 s" timing test fails under full-suite load and passes alone
  (flaky, not a regression).
- `DashboardModel` keeps its own `SQLAutocompleteModel` schema builder that duplicates `DataModel.rebuildSchema()`;
  a shared factory in `Data/` would remove the drift risk.
- The panel card ⋯ menu sits inside a grid slot with tap gestures; unverified by eye.
- The exclusion picker popover placement and the `.help` tooltips on Catalyst are unverified.
- Which HomeKit characteristic names the owner's Home returns is unknown until hands-on.
- ADR 0033 (Device Action `get`/`set`) was accepted by the owner on 2026-11-05 (slice 8b below).
- Run now with a Store action writes placeholder rows into a user table. By design, Run now uses the declared output
  shape as the trigger event (`AppRuntime+UI.swift`, `sample(of:marker: "synthetic")`), so the owner's first run wrote
  a row of `"string"` placeholders and `value: null` into `user_humidity`. Proposal: Run now uses the live trigger
  sample (`AppRuntime+TriggerSamples`, the same sample autocomplete shows, real device values when the Home has one)
  and keeps the `synthetic: true` marker; fall back to the declared shape only with no device. Needs the owner's yes;
  small Opus task (8.23).
- The toolbar Import… and Add table › From CSV file… are two paths that both create a table from a CSV; decide
  whether to merge them.
- Column growth edge (`UserTables.addMissingScalarColumns`): only top-level scalar keys (string, number, boolean)
  get a generated column. A key first seen as null, an array or a nested object gets none and stays in `data`;
  when a scalar later arrives for the same key, the column is added then, typed by that first scalar. Existing
  columns are never altered.
- Proposed slice task: an XCUITest target against the simulated Home with screenshot attachments, so UI passes do
  not depend on the owner's running app (see (g) above).

**Follow-ups from dash-perf (2026-11-14, branch `p1/dash-perf`).** The owner found the dashboard "a bit laggy" while
just looking at it; his 5 s sample showed Swift Charts rebuilding line marks with no pointer movement. Measured on
generated data (`DashboardInvalidationTests`, `DashboardPerfTests`, `DashboardQueryPlanTests`; `DASH_PERF_PRINT=1`
prints the numbers) and fixed, each pinned by a count test:
- The idle lag was device-log refreshes, not the footer tick: the recorder flushes every second while the Home
  reports and every panel on `builtin_device_events` re-runs a second later; each re-run rebuilt its chart even with
  the same rows (8 log line charts, 3 refreshes: 24 rebuilds, now 0). The footer tick touches only the footer text
  (16 ticks in 2.2 s over 8 cards, 0 cards or charts, before and after).
- Hover rebuilt the line chart's marks on every move (about 23 ms a move at 1,800 points); the guide, dots and callout
  are now an overlay (0 rebuilds, about 0.9 ms a move).
- One panel's run redrew every card twice (16 card bodies); now that card only (2). Results are shaped off the main
  actor (about 6 ms per 1,000-row line in a debug build). The table panel's sort is cached. Typing in the panel
  editor's SQL no longer re-shapes the preview (20 keys: 20 shapes and chart rebuilds, now 0).
- SQL is not a bottleneck: the six humidity sample queries seek `observed_at` (user table) or the v008 index (device
  log), 1 to 38 ms at 90 days over 100,000 log rows and 50,000 user rows; no migration added.

Left for the owner or an ADR:
- The humidity "over time" sample with 5 rooms returns 1,440 (24 h) to 1,800 (30 d, 90 d) rows and the 1,000-row cap
  cuts it (the oldest buckets survive, the newest are dropped, and the card says "Truncated"); with three or more
  rooms it is cut at 7 d and longer. Options: a coarser `:bucket_seconds` rule per series count, a higher panel cap,
  or `ORDER BY bucket DESC` in the sample. Touches D-119 and ADR 0031 §3. ☑ 2026-11-14 (owner: coarser buckets,
  no higher cap): a truncated bucketed result climbs to coarser `:bucket_seconds` and the card says "2-h buckets"
  (D-119 note, DESIGN §14.10, PLAN 8.22).
- Refresh cadence (ADR 0031 §6): any device event re-runs every panel that reads the device log about every 1 to 2 s
  (8 queries, 8 shapes off the main actor, 2 card bodies each). Charts no longer redraw when the rows are unchanged,
  but a moving "Last 24 h" or a new reading still redraws them that often. A longer coalesce window, or refreshing
  only panels whose capability changed, would cut it. ☑ 2026-11-14 (owner: the longer window): device-log panels
  re-run at most once per 10 s, at the window's end; user refreshes stay immediate (D-119 note, PLAN 8.22).
- `ChartBucketer` caps each series at 500 points, not the chart: 8 series × 1,000 points draw 4,000 marks (first draw
  61 ms against 25 ms at 1,000 in a debug build). A total cap of about 1,000 changes how dense multi-series charts
  look (D-119 says 500 a series).
- A bar chart redraws its bars on each hovered category (the dimming of D-120 is per bar); cheap at bar counts seen.
- `user_*.created_at` has no index (only declared columns get one); the samples filter `observed_at`, which has one.
  A `created_at` index would need an ADR (user tables are not engine tables).

### Future (post Phase 1)

- LLM-assisted SQL in the panel editor and Data query bar (owner, 2026-11-04: "write a SQL query that will do xyz").
  Decided by the owner on 2026-11-04: any LLM feature runs on an on-device model with a SKILL package, nothing
  leaves the Mac (PRD §5), and it needs an ADR before any code. Not scheduled.

## Phase 1 — slice 8b: Device Action get mode (designed 2026-10-31)

ADR 0033 (Accepted 2026-11-05): `mode: set | get` on Device Action, live reads with no fallback to an old value, one
event per action (`readings[]` for several devices), Store `each` for one row per element, and the
`humidity-sampler` sample Flow. Owner's request of 2026-10-31 ("Get state, set state … copy the functionality in a
Shortcut"). Jorge accepted ADR 0033 on 2026-11-05 with the failure policy changed (one device asked for and not
answering fails the action; in a list that reading is null with an error; never the last known value, ADR 0033 §2),
and its PRD edits are applied; its D row is D-95. Shared rules as in slice 8. LOE ≈ 3 orchestrated days.

| id | task | files (exclusive, lists below) | owner model | status |
|---|---|---|---|---|
| 8b.1 | `DeviceActionConfig.mode`, config-aware shape, executor get branch (ADR 0033 §1–§3) | P | Opus | ☑ |
| 8b.2 | Read path review: `DeviceHub.read`, HomeKit `readValue` cost, research note (no seam) | Q | Opus | ☐ (research note needs the real Home) |
| 8b.3 | Store `each`: config, a row per `item`, one transaction, cap, `row_ids` (ADR 0033 §4) | R | Opus | ☑ |
| 8b.4 | Mode control, per-mode rows, picker, Store "For each", `item` root, subtitles, sample | S | Opus | ☑ |
| 8b.5 | `humidity-sampler.flow.json`, Fixtures README, TEMPLATE, DESIGN §8, D row, CHANGELOG, PRD | T | Sonnet | ☑ (docs pass B closes what is left) |
| 8b.6 | Integration: merge `--no-ff`, swiftformat, check-imports, CI, build, security, D number | — | Fable | ◐ (integration done 2026-11-06; final checks run after docs pass C) |

8b.1 and 8b.3 touch FlowEngine configs in different files. 8b.2 (2026-11-05): the per-read timeout moved into the
executor (8b.1, ADR 0033 §2), so the hub, the adapter and the simulated backend are not changed for it and 8b.2 is
read-only on DeviceKit; its read-latency research note stays open, because it needs the real Home.

### Exclusive file lists

- **P** (8b.1): `Packages/FlowEngine/Sources/FlowEngine/Config/{DeviceActionConfig,ActionConfig,ActionConfigs}.swift`
  (`declaredOutputShape(for config:)` default),
  `Packages/DeviceKit/Sources/DeviceKit/Executors/DeviceActionExecutor.swift`,
  `Packages/FlowEngine/Tests/FlowEngineTests/Config/DeviceActionConfigTests.swift` (new),
  `Packages/DeviceKit/Tests/DeviceKitTests/Executors/{DeviceActionExecutorTests,DeviceReadExecutorTests}.swift`.
- **Q** (8b.2): `Packages/DeviceKit/Sources/DeviceKit/DeviceHub.swift`,
  `Packages/DeviceKit/Sources/HomeKitAdapter/{HomeKitAdapter,HomeKitBridge}.swift` (read only since 2026-11-05),
  `Packages/DeviceKit/Sources/SimulatedBackend/SimulatedBackend.swift`, the matching DeviceKit tests,
  `docs/research/2026-11-NN-homekit-read-latency.md` (new).
- **R** (8b.3): `Packages/FlowEngine/Sources/FlowEngine/Config/StoreConfig.swift`,
  `Packages/FlowStore/Sources/FlowStore/Executors/StoreExecutor.swift`,
  `Packages/FlowEngine/Tests/FlowEngineTests/Config/StoreConfigTests.swift` (new),
  `Packages/FlowStore/Tests/FlowStoreTests/StoreExecutorTests.swift`.
- **S** (8b.4): `Packages/FlowUI/Sources/FlowUI/Inspector/{ActionSchemas,FieldSchema,InspectorFieldRow,
  EditorDocument+Inspector}.swift`, `Controls/FieldKind.swift`,
  `Controls/Fields/{PickerFields,CapabilityValueField}.swift`, `Canvas/CanvasSubtitles.swift`,
  `Template/TemplateContext.swift` (`item` root),
  `Packages/FlowServices/Sources/FlowServices/Runtime/AppRuntime+DeviceReadSample.swift` (new),
  `Packages/FlowUI/Tests/FlowUITests/{Inspector/ActionSchemasTests,Canvas/CanvasSubtitleTests}.swift`,
  `Packages/FlowUI/Tests/FlowUITests/Controls/AnyDevicePickerTests.swift`,
  `Packages/FlowServices/Tests/FlowServicesTests/Runtime/AppRuntimeDeviceReadSampleTests.swift` (new).
- **T** (8b.5): `Fixtures/samples/humidity-sampler.flow.json` (new), `Fixtures/README.md`, `docs/TEMPLATE.md`,
  `docs/DESIGN.md` (§8 Device Action and Store rows), `docs/DECISIONS.md` (the D row), `docs/CLAUDE.md` (D counter),
  `CHANGELOG.md`, `docs/PRD.md` (only the edits Jorge approves from ADR 0033), `docs/adr/0033-device-action-modes.md`
  (status line).

### Proposed decision row (append to `docs/DECISIONS.md`; the orchestrator assigns the number at merge)

- **D-next** (2026-10-31) Device Action form: a Mode segmented control (Set state · Get state, stored as `mode`,
  default `set`) is the first configuration row; Set state shows Device, Capability (writable only), Value,
  Transition, Verify after write; Get state shows Device (with "Any device" first) and Capability (every capability
  the devices report), and switching to it removes `value`, `verify` and `transition_ms` from the config. Store
  gains an optional "For each" template row above Row; while it is set, the Row autocomplete offers `item` first,
  sampled from the first element. Canvas subtitles: `set` unchanged (`<device> · <capability> → <value>`); `get`
  reads `Get · <Capability name> · Any device` / `· N devices` / `· <device id>`. Spec §8. Proposed.

### Hands-on checklist for Jorge (after 8b.6)

1. Open any Flow, add a Device Action: the form starts in Set state and looks as before; existing Device Actions
   show Set state and run unchanged (`verified` still reported).
2. Switch to Get state: Value, Transition and Verify disappear; the device picker offers "Any device"; the
   Capability popup lists Humidity and Temperature (not writable today). The canvas subtitle reads
   `Get · Humidity · Any device`.
3. Test this action with "Any device" + Humidity: the result lists one reading per humidity sensor with `room`,
   `value`, `observed_at`, `error: null`; the test takes about one read time, not one per sensor.
4. Pull a sensor's battery (or move it out of range), test again: that reading has `value: null` and an
   `error.code` of `device_unreachable`, never the last value; `failed_count` is 1; the run succeeds. With that
   sensor alone chosen as the Device, the test fails with `device_unreachable`.
5. File › Import… `Fixtures/samples/humidity-sampler.flow.json` imports without a mapping sheet, enable it, Run
   now: Data › humidity gains one row per sensor with the same columns the `humidity-history` rows use; the three
   dashboard panels include them.
6. Store inspector of the sampler: the "For each" row shows `{{ get_humidity.readings }}`; typing `{{` in Row
   offers `item` with a sampled reading; the SAMPLE EVENT of the Device Action shows the live readings.
7. Leave the sampler running 2 hours on the always-on Mac: four runs, every one succeeded, Settings › HomeKit
   health shows no subscription loss; HomeKit on the hub shows no "no response" tiles afterwards.
8. Export the Flow: `device_id` stays `"any"`, `mode` is present; re-import on the same Mac without a mapping.
9. Set state regression: Device Action on a lamp with brightness 40 still verifies within 5 s.

### Open items surfaced while designing slice 8b

- The canvas subtitle cannot show device names or units ("Set Brightness 40 % · Kitchen lamp"): `CanvasSubtitles`
  has no device list by design (header comment) and shows raw ids. A name lookup injected into the subtitle is a
  separate decision, not in 8b.
- Closed 2026-11-05: ADR 0032 §2's `"any"` sentinel is now in PRD §7.1 T1 (applied with ADR 0033's PRD edits).
- `Capability.isWritable` doubles as the Devices view manual-control rule (D-31) and the Device Action `set`
  filter; `get` needs no flag, every capability is readable.

### Open items surfaced in slice 7d

- Esc root cause is a hypothesis (disabled SwiftUI shortcut still registering a `UIKeyCommand`); confirmed only by
  the owner's hands-on on the 2026-10-31 build.
- `App/macOSBridge/SleepSettingsReader.swift` uses SPI (owner decision pending, explained 2026-10-31):
  `IOPMCopyActivePMPreferences` via `dlsym` (exported by IOKit,
  declared only in Apple's open-source `IOPMLibPrivate.h`). It must be removed or replaced before any Mac App Store
  submission (PRD §15 Phase 3); the fallback is the generic banner, so removal is a one-file change.
- No notification exists for Energy-settings changes (`IOPMPrefsNotificationCreateRunLoopSource` is not exported), so
  the policy refreshes only on power-source change, wake and app activation.
- Banner behaviour on battery, the live refresh and the Settings › General sleep line are unverified by eye.

### Open items surfaced in slice 7

- Security sweep (2026-10-01, Fable): `SecretRedactor` masks `Bearer`/`Basic` tokens, ≥ 32-char hex and mixed-case
  base64 runs, values under secret-named keys and `key=value` pairs in text, keeping `{{ }}` regions, `$device.`
  refs and credential names; a long lowercase passphrase typed into a config would survive unless its key is
  secret-named (documented limit). Diagnostics carry the webhook state as a label, run summaries without payloads,
  settings without coordinates, device ids and names (user-chosen export). Import refuses > 10 MB before reading,
  reads inside the security scope, decodes through `FlowFormat.decode` (depth-capped). The status item lists only
  enabled Flows; `runFlow(flowID:)` itself does not check `enabled` (manual runs of disabled Flows are allowed by
  design). Clean.
- `AppRuntime.exportedSettingKeys` enumerates the 8 settings keys; FlowStore should gain `allSettings()` so a new
  key cannot be forgotten by the backup and diagnostics.
- `SymbolicFlowExport` (FlowServices) duplicates `AppModel.deviceRefs(for:)`; `AppModel` should delegate to it.
- `UserTableSummary.createdAt` (FlowStore `UserTables+Query.swift`) still means "oldest row"; the Data overview
  prefers `UserTableInfo.createdAt` from `meta_user_tables`. Make the store summary use the metadata.
- Backfilled `meta_user_table_columns` rows carry the SQLite affinity type, so a pre-v004 `datetime` column reads
  back as `text` (the information was never stored); "Promote to column" again or edit the row to fix it.
- A user table literally named `table_meta`/`table_columns` no longer collides (metadata tables moved outside
  `user_*`).
- Import: replacing a Flow gives every action a fresh `ActionID`, so the old runs' steps no longer map onto the new
  nodes by id (slugs still match). Backup restore is Phase 2 (PRD §16). A Finder drop on Catalyst arriving as a
  file `URL` through `dropDestination(for: URL.self)` is unverified until the hands-on pass.
- Host services: `.accessory` hides the Dock icon but the UIKit window stays on screen (fine). Login item
  registration points at the current `App/DerivedData` build. "Settings…" from the status item opens a new window
  when none exists; the open-Flow restore no longer steals the section. `exit(0)` after `stop()` on Quit (UIKit has
  no public terminate). `RuntimeStatus.lastRun` covers only the current session, so the status item says "no runs
  yet" after a relaunch.
- Sleep banner: no API reads the sleep timer (ADR 0028 §5); evidence comes only from a sleep observed while the app
  ran. A real sleep/wake has not been exercised (observer registration verified).
- Palette: `CanvasView` retries a pending centre request every 50 ms for ≤ 2 s instead of a first-layout hook;
  `CanvasPreviewHost` gets no live option/centre updates (observation needs an `EditorDocument`).
- Flaky tests fixed at integration: three `AppRuntimeUITests` needed the `ManualClock` advanced between
  same-millisecond runs (the cursor tie-breaks by id); `storeWriteFailuresAreCounted` now waits for the counter
  (`lastRun` is updated before the final write fails). One unidentified FlowUI failure appeared once in a 672-test
  run and never again (3 reruns) — watch for it.

### Slices after (c) (outline; detailed rows are written when each slice starts)

3. FlowEngine runner + scheduler; typed per-action configs; FlowStore records + queries; `JSONValue` decoder
   depth cap (slice-2 security follow-up). FlowFormat template validation landed in slice 2.
4. HomeKitAdapter — checkpoint (d) before the first real write. Spike (1 day): `HMAccessorySetupManager` on Catalyst 26/27 (PRD §3 C3).
5. Actions: Condition, Transform, Delay, Send to Flow, Store, HTTP, Webhook (ADR 0020), Notify.
6. Canvas UI port from the mockups (seed: `LayerTreeRenderer`; binding: level-of-detail below ~35% zoom and a
   `scripts/perf-canvas.sh` re-measure recorded in `docs/research/`, ADR 0015); inspector; autocomplete; runs
   drawer; devices; data view.
7. Export/import + mapping sheet; launch at login; menu-bar mode (macOSBridge); diagnostics export — **merged 2026-10-02**, rows above.
8. Dogfood 2 weeks with real household use cases; the marketing page only after Jorge calls the app ready to publish (2026-10-29).

### Open items surfaced in slice 1 (for the checkpoint (b) report)

- ~~Ports~~ Resolved 2026-09-30 (Jorge): fixed defaults — 8642 Webhook, 8643 reserved for MCP; PRD §5.4 and ADRs 0018/0020 edited.
- PRD §10 has no field for the Flow-return marker (D-06) or per-action `enabled`; the schema adds optional `flow.return_action` and `actions[].enabled` (default true). Confirm.
- Imported Flows start **disabled** (`FlowImporter`), so nothing fires before the user reviews the mapping and the canvas. PRD §10 is silent; confirm.
- Mockup Flow slugs use hyphens (`evening-motion-lights`); the action-slug grammar is `[a-z][a-z0-9_]*`. The fixtures use one grammar for both (`evening_motion_lights`). Confirm (proposed D-37).
- `on_error` defaults chosen by the orchestrator (PRD §7 is silent): absent/unknown → `stop`; `retry` without a count → 3 attempts, `exponential` backoff. Confirm.
- ~~Deployment floors~~ Resolved 2026-09-30 (Jorge): macOS 26 / iOS 26 / Catalyst 26; manifests, project.yml and ADR 0021 updated.
- ADR orchestrator choices (0019 keychain class + metadata, 0020 body cap, 0014, 0016–0018, 0021): accepted by Jorge 2026-09-30 ("only surface the ones you're not sure about").
- FlowStore follow-ups (not blockers): `datetime` and `text` columns both declare `TEXT`, so a promoted timestamp reads back as text — a `user_table_columns` metadata table lands with the Data tab (slice 6); `credentials` metadata (kind, created, last used) lands as migration v002 with the Credentials view (ADR 0019); Store `upsert` with `key_fields` needs a UNIQUE index over generated columns and arrives with the Store action.
- ~~Signing~~ Resolved 2026-09-30: Jorge enrolled in the paid program (the existing team was upgraded in place; the id read earlier as a second team was a certificate id) and enabled HomeKit on the app's App ID in the portal (automatic signing did not add it to the pre-existing App ID). `scripts/build-app.sh --open` now produces a dev-signed app carrying `com.apple.developer.homekit`; verified launched and quit. `--without-homekit` remains for contributors on free teams.
- PRD §3 C2 and ADR 0011 say a free account works with 7-day re-signing; on Xcode 26.4 a free Personal Team is refused the HomeKit entitlement for the Catalyst target. README states the observed behaviour; PRD/ADR 0011 need a one-line correction if Jorge confirms.
- No GitHub remote: CI, label sync and component issues are verified locally only. Need the repo (org/name, visibility) to go green for real.

## Approvals (ADR 0040)

Owner's go 2026-11-29: build it all, log decisions, revisit at the end
(`docs/plans/2026-11-30-approvals-build-log.md`, which also lists what the owner reviews). Work items are ADR 0040's
"Work breakdown". Each wave had a QA pass.

| # | Item | Status |
|---|---|---|
| 1 | FlowEngine: `approval` type, ports, waiting runs, `resume`, `ignore_flow_writes` | ☑ |
| 2 | FlowStore: migration v012, approval repositories, run-tree load | ☑ |
| 3 | DeviceKit: flow-write guard (`WriteOrigin`, `attributedToFlow`) | ☑ |
| 4 | FlowFormat and the skill: schema, validator, format 0.3.0, example | ☑ |
| 5 | FlowServices: coordinator, executor, `ApprovalServer` on 8645, Mac channel, signatures, reachability | ☑ |
| 6 | Slack channel | ☑ |
| 7 | Discord channel | ☑ |
| 8 | FlowUI and App: D-142 to D-148, Settings › Approval channels, guides, notifications | ◐ Settings, guides and App done; Flow-side surfaces (palette, node, inspector, drawer, trigger row) in progress |
| 9 | Docs: ADR status, CLAUDE.md, CHANGELOG, DESIGN lines, PLAN, build log | ☑ (this change; PRD sentences applied 2026-12-06) |
| 10 | Teams channel (token service, JWT verifier, Adaptive Card, install capture) | ☑ built, not tried on a live tenant |
| 11 | Final QA, then the owner's hands-on pass | ⏸ |

Open for the owner: the nine PRD sentences (ADR 0040 §11), accepting D-142 to D-148, the unconfirmed vendor details
and the hands-on test plan (all in the build log). Note 2026-12-06: the PRD sentences are applied and D-142 to D-148
are Accepted; the vendor details and the hands-on pass stay open.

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

