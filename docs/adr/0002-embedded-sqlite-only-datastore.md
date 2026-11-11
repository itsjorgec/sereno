# 0002. Embedded SQLite as the only datastore

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D2, §5.1, §9

## Context

Goal 3 is to "persist sensor data locally without external services," replacing the author's existing cloud pipeline (a phone shortcut posting to a cloud function that appends a CSV in a cloud drive). §9 defines the engine tables, migrations, and user-data ("Store" action) tables the datastore must support; §9.4 places the database at `~/Library/Application Support/Sereno/app.sqlite` in WAL mode, backed up via an "Export everything" folder copy.

## Decision

SQLite, embedded and file-based, is the only datastore for MVP — used for both engine tables (flows, actions, runs, etc.) and user tables created by the Store action. Postgres is noted as an optional future connector, not built now. The specific Swift SQLite library (GRDB.swift vs SQLite.swift vs raw `sqlite3`) is deliberately left open — see ADR 0014.

## Consequences

### Positive
- Zero-install: nothing to stand up or operate, satisfying the stated rationale directly.
- Satisfies goal 3: sensor data persists locally, replacing the author's existing cloud pipeline.
- Simple backup story — "Export everything" copies the whole store to a folder (§9.4).
- Enables the Store action's user tables with generated/indexed columns for scalar fields (§9.3).

### Negative / risks
- Single-file storage requires active retention management: `runs`/`action_executions` pruned by age (30 days default) and size (500 MB default), and payloads over 256 KB truncated (§9.1).
- No built-in multi-Mac sync; that's deferred to a future Postgres connector or cloud service (§17).
- Migrations must be numbered, applied at launch, and tested in CI against fixture DBs from each prior release (§9.2) — an ongoing engineering cost.

## Alternatives considered

- **Postgres (or another server-based DB) as the primary store** — rejected; it breaks the zero-install goal and adds an operational burden the rationale explicitly rules out. Kept as a possible future *optional* connector.
- **Choice of embedded SQLite library** — not decided here; see ADR 0014.

## Related

- 0014 (which SQLite library implements this decision)
