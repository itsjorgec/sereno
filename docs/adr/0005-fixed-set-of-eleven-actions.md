# 0005. Fixed set of 11 action types for MVP

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D5, §7, §7.3

## Context

§7 specifies the complete MVP action vocabulary: three triggers (Device Event, Schedule, Webhook) and eight actions (HTTP Request, Device Action, Condition, Transform, Delay, Store, Notify, Send to Flow), each fully defined with config, emitted event shape, and error handling. §7.3 states the count explicitly — "3 triggers + 8 actions = 11. No others in MVP." §2.4 lists related non-goals (no community library, no dashboards, etc.).

## Decision

Ship exactly the 11 action types enumerated in §7 for MVP. This set is closed: anything not covered becomes a plugin mechanism later, not an MVP addition.

## Consequences

### Positive
- Mirrors node-graph tools' proven minimalism, keeping the vocabulary learnable in one sitting.
- A closed, small set simplifies the inspector's per-action schema forms (§11.6), the export/import JSON Schema (§10), and the future MCP tool surface (§16 Phase 2) — all of which enumerate over this list.
- Keeps the codebase small enough to remain "easy to contribute to" (goal 5).
- Reduces MVP scope risk given the stated priority order (canvas UX → HomeKit reliability → action reliability).

### Negative / risks
- Users hit a hard ceiling for anything the 11 don't cover (custom integrations, arbitrary logic) until a plugin mechanism exists — and that mechanism is undesigned as of this decision.
- Some real-world automations may require workarounds (e.g., chaining Transform + Condition) that a bespoke action would express more directly.

## Alternatives considered

- **Open/extensible action library from day one** — rejected; conflicts with the stated node-graph minimalism rationale and would slow MVP delivery.
- **A general scripting/code action** — rejected, consistent with ADR 0003's no-scripting-language decision.

## Related

- 0003 (the event/template model shared by all 11 actions)
- 0009 (export format that serializes actions of these 11 types)
