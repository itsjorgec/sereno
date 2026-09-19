# APP_NAME — Build plan

Orchestrator: Claude (Fable 5.1). Source of truth: `docs/PRD.md`. Kickoff rules: `docs/PRD.md` §4 + the kickoff prompt.
Status: ☐ todo · ◐ in progress · ☑ done · ⊘ cut · ⏸ waiting on Jorge

Branching: orchestrator setup commits go to `main`; every subagent works on its own branch (`p0/<task>`) in a
git worktree and is merged after review. Conventional commits.

## Phase 0 — Design (PRD §4)

Gate: Jorge reviews `docs/DESIGN.md` and says "go" before any Swift.

| # | Task | Model | Files | Status |
|---|------|-------|-------|--------|
| 0.1 | Init repo, move PRD to `docs/PRD.md` | Fable | `docs/PRD.md` | ☑ |
| 0.2 | Re-verify PRD §3 HomeKit/Catalyst constraints against current Apple docs | Sonnet | `docs/research/2026-09-19-homekit-catalyst-verification.md` | ◐ |
| 0.3 | Shared design kit: tokens, node anatomy, theme toggle, sample Flow/events/devices/runs, brief | Fable | `mockups/shared/*` | ☑ |
| 0.4 | Mockup 01 — canvas editor | Opus | `mockups/01-canvas.html` | ☐ |
| 0.5 | Mockup 02 — inspector + `{{` autocomplete | Opus | `mockups/02-inspector-autocomplete.html` | ☐ |
| 0.6 | Mockup 03 — runs & events drawer | Sonnet | `mockups/03-run-and-events.html` | ☐ |
| 0.7 | Mockup 04 — Flows list, devices, data, settings | Sonnet | `mockups/04-flows-list-and-devices.html` | ☐ |
| 0.8 | ADRs 0001–0013 from PRD §1 decision table | Sonnet | `docs/adr/*` | ◐ |
| 0.9 | Repo hygiene: LICENSE, README, CONTRIBUTING, CODE_OF_CONDUCT, SECURITY, CHANGELOG, .gitignore, .editorconfig | Sonnet | root files | ◐ |
| 0.10 | Review every mockup against PRD §11 + brief; fix-up rounds | Fable | — | ☐ |
| 0.11 | `docs/DESIGN.md`: tokens (both themes), node anatomy, interaction rules, animation timings, final keyboard map, every context-menu item, component list for Phase 1 issues | Fable (structure + review), Sonnet (fill from mockups) | `docs/DESIGN.md` | ☐ |
| 0.12 | Checkpoint (a): Jorge reviews `DESIGN.md`, says "go" | Jorge | — | ⏸ |

Deviation from PRD §4.1: `DESIGN.md` lives at `docs/DESIGN.md` (kickoff prompt) rather than `mockups/DESIGN.md`.

## Decisions needed from Jorge

- **Store `read` mode.** The kickoff message says the PRD was updated with a `read` mode; the committed PRD
  (§7.2 A6) has only `insert | upsert`. Proceeding with the committed text. Send the updated A6 text and I will
  apply it and adjust the sample data / mockup 02 schema.

## Phase 1 — MVP (outline; detailed plan written before start, after checkpoint (a))

1. Package skeleton (`FlowEngine`, `FlowStore`, `DeviceKit`, `FlowFormat`, `FlowUI`), Xcode Catalyst app, CI, lint — checkpoint (b).
2. ADR 0014 SQLite library (lean GRDB); ADR 0015 canvas rendering after the perf prototype — checkpoint (c).
3. FlowEngine model + template parser (100% coverage) + runner + scheduler; FlowFormat schema + codecs.
4. SimulatedBackend; HomeKitAdapter — checkpoint (d) before first real write.
5. Actions: Condition, Transform, Delay, Send to Flow, Store, HTTP, Webhook, Notify.
6. Canvas UI port from mockups; inspector; autocomplete; runs drawer; devices; data view.
7. Export/import + mapping sheet; launch at login; menu-bar mode; diagnostics export.
8. Dogfood 2 weeks; marketing page.
