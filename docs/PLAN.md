# APP_NAME — Build plan

> **Start here (next session).** Phase 0 is complete and reviewed; checkpoint (a) is passed when Jorge says "go".
> Read this file, then `docs/DESIGN.md` and `docs/DECISIONS.md`. Phase 1 slice 1 = package skeleton + Catalyst app
> + CI + lint + ADRs 0016–0020, ending at checkpoint (b). Assumption unless Jorge says otherwise: paid Apple
> developer account (PRD §18 Q3). Review tooling: `scripts/lint-mockups.py`, `scripts/screenshot-mockup.sh`
> (headless Microsoft Edge; Chrome is not installed). Subagents work in worktrees on `p1/<task>` branches, merged
> with `--no-ff` after review.

Orchestrator: Claude (Fable 5.1). Source of truth: `docs/PRD.md`. Kickoff rules: `docs/PRD.md` §4 + the kickoff prompt.
Status: ☐ todo · ◐ in progress · ☑ done · ⊘ cut · ⏸ waiting on Jorge

Branching: orchestrator setup commits go to `main`; every subagent works on its own branch (`p0/<task>`) in a
git worktree and is merged after review. Conventional commits.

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
| 0.12 | Checkpoint (a): Jorge reviews `DESIGN.md` (Appendix A has the review script), says "go" | Jorge | — | ◐ all four mockups reviewed 2026-09-28; 36 decisions accepted (`docs/DECISIONS.md`); awaiting "go" |

Deviation from PRD §4.1: `DESIGN.md` lives at `docs/DESIGN.md` (kickoff prompt) rather than `mockups/DESIGN.md`.

## Decisions needed from Jorge

Resolved 2026-09-19: PRD §3 C3 note and C4 wording (approved by Jorge, applied).

Resolved 2026-09-28: D-32 (A8 timeout) and D-33 (Data tab scope) accepted; PRD §7.2 A8, §9.3 and §16 edited.


- **Store `read` mode.** The kickoff message says the PRD was updated with a `read` mode; the committed PRD
  (§7.2 A6) has only `insert | upsert`. Proceeding with the committed text. Send the updated A6 text and I will
  apply it and adjust the sample data / mockup 02 schema.

## Phase 1 — MVP (outline; detailed plan written before start, after checkpoint (a))

Phase 1 kickoff docs task (Sonnet): ADRs 0016–0020 documenting decisions that live in PRD §5/§18 but not in the
§1 table — package layering and the HomeKit-import rule (§5.1), actor-based Swift 6 concurrency model (§5.3),
sandbox-readiness constraints adopted in MVP (§5.4), Keychain-only secrets (§5.5), Webhook trigger in MVP with
loopback default (§18 Q5).

1. Package skeleton (`FlowEngine`, `FlowStore`, `DeviceKit`, `FlowFormat`, `FlowUI`), Xcode Catalyst app, CI, lint — checkpoint (b).
2. ADR 0014 SQLite library (lean GRDB); ADR 0015 canvas rendering after the perf prototype — checkpoint (c).
3. FlowEngine model + template parser (100% coverage) + runner + scheduler; FlowFormat schema + codecs.
4. SimulatedBackend; HomeKitAdapter — checkpoint (d) before first real write.
   Spike (time-boxed, 1 day): `HMAccessorySetupManager` on Catalyst 27 — can the app pair accessories? (PRD §3 C3 update, approved 2026-09-19.)
5. Actions: Condition, Transform, Delay, Send to Flow, Store, HTTP, Webhook, Notify.
6. Canvas UI port from mockups; inspector; autocomplete; runs drawer; devices; data view.
7. Export/import + mapping sheet; launch at login; menu-bar mode; diagnostics export.
8. Dogfood 2 weeks; marketing page.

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

