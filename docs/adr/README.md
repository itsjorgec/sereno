# Architecture Decision Records

This directory records the significant architectural decisions for Sereno, in [MADR](https://adr.github.io/madr/)-style format. It exists so a contributor can understand *why* the codebase looks the way it does without re-deriving it from the PRD or git history.

Start with `docs/PRD.md` for full product context — these ADRs summarize and justify individual decisions from PRD §1 (the D1–D13 decisions log) and PRD §18 (open questions), not the product as a whole.

Product and UI decisions that are not architectural (canvas rules, inspector behavior, control styles) are
logged in `docs/DECISIONS.md` instead.

## Numbering

- ADRs are numbered sequentially with a 4-digit, zero-padded prefix: `0001`, `0002`, ...
- `0000-template.md` is reserved for the template and is not itself a decision.
- Numbers are never reused. A decision that changes gets a **new** ADR number; the old one is marked `Superseded by NNNN` rather than edited or deleted.
- Filenames are `NNNN-kebab-case-slug.md`, where the slug is a short, descriptive title.

## Status vocabulary

| Status | Meaning |
|---|---|
| `Proposed` | Options and criteria are recorded, but the decision has not been made yet. |
| `Accepted` | The decision is locked in and reflects the current design. |
| `Deprecated` | The decision no longer applies and has not been replaced by a specific alternative ADR. |
| `Superseded by NNNN` | The decision has been replaced by ADR `NNNN`, which should be read instead. |

## Writing a new ADR

Copy `0000-template.md` to the next available number, fill it in, and add a row to the index below. Keep each ADR short (150–400 words) — link to the PRD or other ADRs for detail rather than restating it.

## Index

| # | Title | Status | Date |
|---|-------|--------|------|
| 0000 | Template | — | — |
| 0001 | Native Swift/SwiftUI app on a Mac Catalyst target | Accepted | 2026-09-19 |
| 0002 | Embedded SQLite as the only datastore | Accepted | 2026-09-19 |
| 0003 | JSON events between actions, addressed by a small `{{ }}` template language | Accepted | 2026-09-19 |
| 0004 | First-class step-reference autocomplete from real run data | Accepted | 2026-09-19 |
| 0005 | Fixed set of 11 action types for MVP | Accepted (amended by 0040 and 0042: thirteen types, still closed) | 2026-09-19 |
| 0006 | Send to Flow: wait and fire-and-forget, with a call-depth limit | Accepted | 2026-09-19 |
| 0007 | HomeKit-only device backend, with a Device Abstraction Layer designed for more | Accepted | 2026-09-19 |
| 0008 | MCP server deferred to phase 2, local stdio only | Superseded by 0039 | 2026-09-19 |
| 0009 | Versioned Flow export format ships in MVP; community sharing deferred to phase 2 | Accepted | 2026-09-19 |
| 0010 | macOS-only local notifications in MVP, channel-based for future push | Accepted | 2026-09-19 |
| 0011 | Apache-2.0 license; no Mac App Store for MVP; dev-signed builds | Accepted | 2026-09-19 |
| 0012 | Simple marketing site at end of MVP; open-core plus optional paid cloud services as the future business model | Accepted | 2026-09-19 |
| 0013 | Phase 0 HTML/JS mockups before any SwiftUI canvas code | Accepted | 2026-09-19 |
| 0014 | SQLite library choice — GRDB.swift | Accepted | 2026-09-28 |
| 0015 | Canvas rendering strategy — `CALayer` per node | Accepted | 2026-09-30 |
| 0016 | Package layering and the HomeKit-import rule | Accepted | 2026-09-28 |
| 0017 | Actor-based concurrency model | Accepted | 2026-09-28 |
| 0018 | Sandbox-readiness constraints adopted in MVP | Accepted | 2026-09-28 |
| 0019 | Keychain-only secrets | Accepted | 2026-09-28 |
| 0020 | Webhook trigger ships in MVP, loopback by default | Accepted | 2026-09-28 |
| 0021 | Build tooling: XcodeGen-generated project, toolchain baseline, deployment floors, Swift Testing | Accepted | 2026-09-28 |
| 0022 | Template language: grammar, evaluation semantics, and the edit-time validation API | Accepted | 2026-09-30 |
| 0023 | Runner execution model: event trees, executor registry, run records | Accepted | 2026-09-30 |
| 0024 | Scheduler: cron grammar, solar events, catch-up and clocks | Accepted | 2026-09-30 |
| 0025 | HomeKit adapter: mapping, subscriptions, write verification, health, and the testing seam | Accepted | 2026-09-30 |
| 0026 | FlowServices package: HTTP Request, Webhook listener, Notify, secrets, and the app runtime | Accepted | 2026-09-30 |
| 0027 | FlowUI: app shell, editor state, the runtime seam and the canvas contract | Accepted | 2026-09-30 |
| 0028 | Host services: launch at login, menu-bar mode, wake and sleep through one seam | Accepted | 2026-10-01 |
| 0029 | Import with a mapping sheet; backup and diagnostics documents | Accepted | 2026-10-01 |
| 0030 | Device event log: a built-in table of every HomeKit event | Accepted | 2026-10-30 |
| 0031 | Dashboards: SQL panels on a 12-column grid, drawn with Swift Charts | Accepted | 2026-10-31 |
| 0032 | Sensor history: capture Flow per capability, per-table retention, SQL rollups | Accepted | 2026-10-31 |
| 0033 | Device Action modes: `set` and `get`, Store `each` | Accepted | 2026-10-31 |
| 0034 | Capability set v2: 29 standard capabilities for fans, climate, coverings, security, water and air | Accepted | 2026-11-06 |
| 0035 | OAuth 2.0 credentials: sign in once, tokens refresh themselves | Accepted (2026-12-06) | 2026-11-09 |
| 0036 | Flows written by an assistant: a Claude skill, a validator command, paste to import | Accepted (2026-12-06) | 2026-11-14 |
| 0037 | Custom capability aliases: name a vendor characteristic once, see the name everywhere | Accepted (2026-12-06) | 2026-11-15 |
| 0038 | Touch ID confirmation for sensitive actions | Accepted (2026-12-06) | 2026-11-15 |
| 0039 | The Sereno MCP server: loopback HTTP inside the app, read and author only | Accepted (2026-12-06) | 2026-11-17 |
| 0040 | Approvals: an `approval` action, waiting runs, Slack / Discord / Teams buttons over the user's tunnel, the flow-write guard | Accepted (2026-11-29) | 2026-11-28 |
| 0041 | Multiple homes: a home picker, Flows owned by one home, "Duplicate to home…", per-home dashboards | Accepted (2026-11-30) | 2026-11-30 |
| 0042 | Run Command: a thirteenth action that runs approved scripts from the user scripts folder | Accepted (2026-12-05) | 2026-12-05 |
| 0043 | In-app Docs: the repository's Markdown guides, bundled at build time and rendered natively | Accepted (2026-12-06) | 2026-12-06 |
| 0044 | MCP: dashboards and capability aliases | Accepted (2026-12-06) | 2026-12-06 |
| 0045 | iPhone companion: a read-only viewer and widgets, fed by encrypted snapshots in the user's iCloud | Proposed | 2026-12-08 |
| 0046 | Webhook test listener: see test requests in the trigger's inspector, run nothing; the webhook response standard | Accepted (2026-12-15) | 2026-12-14 |
| 0047 | Webhook secrets Sereno generates: copy any time behind Touch ID, never reveal | Accepted (2026-12-17) | 2026-12-15 |
