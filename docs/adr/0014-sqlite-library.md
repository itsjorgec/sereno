# 0014. SQLite library choice

- Status: Proposed
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §18 Q1, §5.1, §9

## Context

§5.1 lists `FlowStore`'s SQLite dependency as *open*: "GRDB.swift or SQLite.swift (*open*: pick one)." §18 Q1 restates this as an open question to be decided "in first week" of Phase 1, leaning GRDB. §9 defines the schema this library must serve well: engine tables (§9.1), numbered migrations applied at launch and tested in CI against fixture DBs from each prior release (§9.2), and user tables with generated/indexed virtual columns for top-level scalar fields (§9.3).

## Decision

Not yet decided. This ADR is a placeholder to be resolved in the first week of Phase 1 (§18 Q1), before `FlowStore` implementation begins.

**Options under consideration** (from §18 Q1 and §5.1):
- **GRDB.swift** — the PRD's stated lean.
- **SQLite.swift** — the named alternative.
- **Raw `sqlite3`** (C API) — maximum control, most implementation and maintenance burden.

**Criteria that will decide it** (against §9 and §5.1/§5.3):
- Numbered-migration support and testability against fixture DBs from prior releases (§9.2).
- Support for SQLite generated/virtual columns needed by user tables (§9.3).
- WAL mode behavior under the actor-based, Swift 6 strict-concurrency runtime (§5.3).
- JSON column ergonomics for the `config`/`snapshot`/`data` JSON fields used throughout §9.1.
- Maintenance activity, Swift Package Manager support (packages are local SPM packages, §5.1), and Apache-2.0 license compatibility.
- Contribution-friendliness (goal 5: "easy to contribute to").

## Consequences

None yet — no code depends on this choice until `FlowStore` implementation begins.

## Alternatives considered

See Options above; this ADR exists to record the eventual choice, not to make it.

## Related

- 0002 (embedded SQLite as the datastore this library will access)
