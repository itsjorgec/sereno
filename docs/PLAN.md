# APP_NAME — Build plan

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
| 0.4 | Mockup 01 — canvas editor | Opus | `mockups/01-canvas.html` | ◐ |
| 0.5 | Mockup 02 — inspector + `{{` autocomplete | Opus | `mockups/02-inspector-autocomplete.html` | ◐ |
| 0.6 | Mockup 03 — runs & events drawer | Sonnet | `mockups/03-run-and-events.html` | ◐ |
| 0.7 | Mockup 04 — Flows list, devices, data, settings | Sonnet | `mockups/04-flows-list-and-devices.html` | ◐ |
| 0.8 | ADRs 0001–0013 from PRD §1 decision table | Sonnet | `docs/adr/*` | ☑ |
| 0.9 | Repo hygiene: LICENSE, README, CONTRIBUTING, CODE_OF_CONDUCT, SECURITY, CHANGELOG, .gitignore, .editorconfig | Sonnet | root files | ☑ |
| 0.10 | Review every mockup against PRD §11 + brief; fix-up rounds | Fable | — | ☐ |
| 0.11 | `docs/DESIGN.md`: tokens (both themes), node anatomy, interaction rules, animation timings, final keyboard map, every context-menu item, component list for Phase 1 issues | Fable (structure + review), Sonnet (fill from mockups) | `docs/DESIGN.md` | ☐ |
| 0.12 | Checkpoint (a): Jorge reviews `DESIGN.md`, says "go" | Jorge | — | ⏸ |

Deviation from PRD §4.1: `DESIGN.md` lives at `docs/DESIGN.md` (kickoff prompt) rather than `mockups/DESIGN.md`.

## Decisions needed from Jorge

- **PRD §3 C3 / §2.4 — pairing from the Mac may have become possible.** Apple's doc metadata (verified 2026-09-19,
  `docs/research/2026-09-19-homekit-catalyst-verification.md`) lists `HMAccessorySetupManager` as available on
  Mac Catalyst from 27.0. Unannounced, untested. Proposal: keep "no device pairing" as the MVP non-goal, add a
  time-boxed spike to Phase 1 (after checkpoint (b)) and a note under C3. Needs your OK to edit the PRD.
- **PRD §3 C4 wording.** "macOS 26 (Tahoe) removed the legacy Home architecture" is imprecise: Apple ended legacy
  architecture support on 2026-02-10 across platforms (floor macOS 13.1), and macOS 27 is current as of
  2026-09-14. Proposed text: "The legacy Home architecture was retired by Apple in February 2026; assume the new
  architecture only (floor macOS 13.1)." Needs your OK to edit the PRD.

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
5. Actions: Condition, Transform, Delay, Send to Flow, Store, HTTP, Webhook, Notify.
6. Canvas UI port from mockups; inspector; autocomplete; runs drawer; devices; data view.
7. Export/import + mapping sheet; launch at login; menu-bar mode; diagnostics export.
8. Dogfood 2 weeks; marketing page.
