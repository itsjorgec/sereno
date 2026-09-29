# 0014. SQLite library choice

- Status: Accepted
- Date: 2026-09-28 (proposed 2026-09-19)
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §18 Q1, §5.1, §5.3, §9

## Context

§5.1 lists `FlowStore`'s SQLite dependency as *open*: "GRDB.swift or SQLite.swift (*open*: pick one)." §18 Q1
restates this as an open question to be decided in the first week of Phase 1, leaning GRDB. §9 defines the
schema this library must serve: engine tables (§9.1), numbered migrations applied at launch and tested in CI
against fixture DBs (§9.2), and user tables with generated, indexed columns for top-level scalar fields (§9.3).
§5.3 requires Swift 6 strict concurrency, so the library's `Sendable` story matters as much as its SQL story.

## Decision

Use **GRDB.swift 7.x** (7.11.1 at the time of writing) as `FlowStore`'s only dependency. Codable
`FetchableRecord`/`PersistableRecord` structs for the fixed engine tables; raw SQL through GRDB for DDL,
migrations and the user tables, whose columns are unknown at compile time. `DatabasePool` (WAL) for the app's
file database, an in-memory `DatabaseQueue` for tests and previews.

**Spike result (Phase 1 slice 1, `Packages/FlowStore`, 39 tests).** GRDB 7.11.1 ships `swiftLanguageModes: [.v6]`
and builds warning-free inside our strict-concurrency target; `DatabaseReader`/`DatabaseWriter` are declared
`Sendable`, so an actor can own an `AppDatabase` with no `@unchecked` escape hatch (proved by a 16-task
concurrent-write test). The linked system SQLite is 3.51.0 on macOS 26: `ALTER TABLE … ADD COLUMN … GENERATED
ALWAYS AS (json_extract(data, '$.col')) VIRTUAL` works and the planner uses the index on it (`SEARCH … USING
INDEX`), which is exactly what §9.3 and "Promote to column" (D-33) need — `VIRTUAL` is mandatory there because
SQLite refuses `STORED` in `ADD COLUMN`. `PRAGMA journal_mode` on a file pool returns `wal`. GRDB's
`DatabaseMigrator` gives numbered migrations and a ledger table (`grdb_migrations`), and a committed
`schema-v1.sql` dump turns any schema edit into a reviewed diff. License MIT (Apache-2.0 compatible). Cold
build of the package including GRDB: 22.5 s debug; GRDB adds about 2.0 MB of code before dead-stripping.
`dbstat` is available, so the Data tab can show real table sizes. No blocker found.

## Consequences

### Positive
- Every §9 requirement is met by the library or by one small extension (`JSONValue` ⇄ `DatabaseValueConvertible`).
- Swift 6 isolation is checked at compile time all the way into database closures (ADR 0017).
- Migrations, WAL, record mapping and value observation come from a widely used, current library instead of
  in-house code, which keeps `FlowStore` small and contributor-friendly (goal 5).

### Negative / risks
- A single well-known maintainer; the mitigation is that `FlowStore` is the only package that imports GRDB
  (ADR 0016), so a replacement would be contained.
- Generated columns tie the app to SQLite ≥ 3.31, which every supported macOS ships.

## Alternatives considered

- **SQLite.swift** — a query-builder DSL with weaker migration tooling and a less explicit Swift 6 story; nothing
  it does better mattered for §9.
- **Raw `sqlite3`** — maximum control, but migrations, record mapping, WAL configuration and Sendable
  wrappers would all be written and maintained here; rejected against goal 5.

## Related

- 0002 (embedded SQLite as the datastore this library accesses)
- 0016 (FlowStore is the only package that depends on GRDB)
- 0017 (actor ownership of the database)
