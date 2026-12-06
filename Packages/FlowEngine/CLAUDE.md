# FlowEngine

The pure-Swift core of Sereno: the Flow model, the `{{ }}` template language, the scheduler, the runner and the run
records. It is the shared vocabulary of every other package (`JSONValue`, `Flow`, `ActionType`). It must never do
I/O, import a UI framework, import HomeKit or GRDB, or depend on a third-party package. Anything that needs the
network, SQLite, the Keychain or a device is injected through a protocol defined here. Repo-wide rules are in the
root `CLAUDE.md`.

## Layering

- Imports: Foundation only. `Package.swift` declares no dependencies.
- Imported by: FlowFormat, FlowStore, DeviceKit, FlowServices, FlowUI (ADR 0016 has the graph).
- `scripts/check-imports.sh` fails the build on `UIKit`, `AppKit`, `SwiftUI`, `HomeKit`, `GRDB` or `Combine` imports
  under `Sources/`.
- Why: `JSONValue` is the shared currency, so everything depends on this package and it depends on nothing
  ([ADR 0016](../../docs/adr/0016-package-layering-homekit-import-rule.md)).

## Map

| Folder (`Sources/FlowEngine/`) | Responsibility | Key types |
|---|---|---|
| `JSON/` | The event and config value type | `JSONValue` |
| `Model/` | Flow document, ids, editing and validation; `HomeID` and the Flow's home (`Flow+Homes`: `deviceUses`, `webhookPaths`) | `Flow`, `Action`, `ActionType`, `FlowIssue`, `Slug`, `HomeID` |
| `Graph/` | Graph queries over a Flow | `FlowGraph` |
| `Config/` | One typed config per action type | `ActionConfig`, `ActionConfigs`, `ConfigIssue` |
| `Template/` | Lexer, parser, evaluator, filters, edit-time checks | `Template`, `FilterSignature`, `TemplateError` |
| `Schedule/` | Cron, interval, daily, solar; injected clock | `Scheduler`, `CronExpression`, `SchedulerClock` |
| `Runtime/` | Run execution, executor and store protocols | `RunCoordinator`, `ActionExecutor`, `RunStore`, `Run` |
| `Dashboard/` | Dashboard and panel model, grid math, validation, humidity samples, the seeded "Automation health" dashboard (ADR 0031, D-124) | `Dashboard`, `Panel`, `PanelOptions`, `GridLayout`, `GridFrame` |
| `Executors/` | Executors that need no framework | `ConditionExecutor`, `TransformExecutor`, `DelayExecutor` |
| `Command/` | Run Command's pure parts (ADR 0042): script file names, the `# sereno:` header parser and lint, typed parameters to argv, output caps, approval records and the store protocol, the host request/result types | `CommandHeader`, `CommandSpec`, `CommandArguments`, `CommandApprovalStore`, `RunCommandErrorCode` |

Executors for the other types live elsewhere: Store in FlowStore, Device Action in DeviceKit, HTTP Request,
Notify, Approval and Run Command in FlowServices (ADR 0023 §5). Triggers are not executors; a trigger source calls
`RunCoordinator.start(flow:trigger:event:)`.

## Invariants

- Swift 6 language mode, `ExistentialAny`. Model types are `Sendable` value types. No `@unchecked Sendable`, no
  `nonisolated(unsafe)`, no locks or dispatch queues ([ADR 0017](../../docs/adr/0017-actor-based-concurrency-model.md)).
- Actors: `RunCoordinator` (one per app), `FlowRunner` (one per Flow, runs of a Flow execute one at a time),
  `RunLimiter` (8 concurrent runs across Flows), `Scheduler`, `ManualClock` and the in-memory provider and store.
  Runs are structured `Task` trees, so cancellation propagates.
- A Run is an event tree walked depth first in edge declaration order; there are no joins (ADR 0023 §1).
- Templates are pure: no I/O, no logging of values, no access beyond the context passed in. Error messages name
  types, never values (ADR 0022 §7). Nesting caps are 32 (parentheses, `map:`/`filter:`) and 128 (tree).
- Errors: `TemplateError` (with `Code` and `SourceRange`), `ConfigIssue`, `FlowIssue` (errors block save, warnings
  do not), and `ActionError` codes in `ActionExecutor.swift` (`timeout`, `executor_unavailable`, `flow_cycle`, ...).
- Secrets: the template context holds `credentials` only as `CredentialPlaceholder` strings
  (`$credential:<nonce>:<name>`, one 128-bit nonce per run, minted in `RunExecution.execute`). Only sending executors
  outside this package resolve them, and only the exact strings `CredentialPlaceholder.trusted(in:)` returns for
  their own context; a bare `$credential:<name>` from data is literal text (ADR 0023 §2, 2026-11-15 note). Never
  add a path that renders a real secret here.
- Approvals (ADR 0040 §3): an executor returning `ExecutionResult.suspended` (only `approval` may) pauses the whole
  run: the execution and the run are recorded `waiting`, the task ends and the limiter slot is free.
  `RunCoordinator.resume(runID:decision:executionID:)` completes the stored tree (`RunExecution+Resume.swift`:
  the paused path is replayed from `RunStore.loadRunTree`, then each level visits only the targets it had not
  reached); `cancelWaiting(_:reason:executionID:)` ends it `aborted` (`cancelled`, `flow_disabled`,
  `flow_deleted`). `cancel(_:)` and `cancelAll()` never touch a waiting run. Bounds live in `Approvals`.
- Homes (ADR 0041): `Flow.homeID` (`nil` = unassigned) is set once and never changes; slugs are unique per home.
  Send to Flow resolves `target_flow` with `FlowProvider.flow(slug:in:)` in the caller's home only
  (`RunCoordinator.startChild(…caller:…)` reads the caller's `flow.homeID`); `flow(slug:)` is "any home" and kept
  only for providers written before homes (the protocol's default `flow(slug:in:)` filters it). `FlowValidationContext.forFlow(_:among:…)` builds the
  per-home context: `flowSlugs` of the Flow's own home, `webhookPaths` of every other Flow in any home
  (`webhook_path_taken`, an error), `deviceHomes` for `device_in_other_home` (a warning; never for a Flow with no
  home). The context root `flow` has `home` (name, from `RunEnvironment.homeName(of:)`, default `nil`) and
  `home_id`; `ShapeLeaf.device` has `home`. `Dashboard.homeID` (`nil` = All homes) is a row value, never in the
  Codable form; a `sereno.flow` document never carries a home either (`home_id` is encoded only when set, for
  the `flow_versions` snapshot).
- Send to Flow depth is capped at 8 (`Run.maxDepth`); `RunCoordinator.maxRetainedOutcomes` is 512.
- `GridLayout` functions are pure: they keep array order, change only frames and always return a floated-up layout.
- Determinism: validation order, filter output (`keys` sorted) and occurrences are reproducible. Scheduling time
  comes from `SchedulerClock`, never from `Date()`.

## How to extend

Adding a fourteenth action type is out of scope: ADR 0005 (amended by ADR 0040 §1 and ADR 0042 §1) fixes the set
at 13, enumerated in `ActionType` (`Model/ActionType.swift`). Extend the existing thirteen instead.

**Add a template filter** (ADR 0022 §4, `docs/guides/templates.md` §6):
1. Add the implementation and a `FilterSpec` row to `Filters.table` in `Template/Filters.swift` (arity is exact).
2. Add the matching `FilterSignature` to `Template.filterSignatures` in `Template/FilterSignatures.swift`; the
   autocomplete reads it.
3. Document it in `docs/guides/templates.md` §6 (table row and any subsection).
4. Test it in `Tests/FlowEngineTests/Template/TemplateFilterTests.swift`. A test there compares
   `Filters.table.keys` with `filterSignatures`, so a missed step fails.
5. Run the coverage gate (below). Every line under `Template/` must be covered.

**Add a config field to an action**:
1. Edit the config type in `Config/` (for example `HTTPRequestConfig`): parse it in `init?(config:)`, report problems
   in `issues(in:)`, and extend `declaredOutputShape` if the output changes.
2. Update the executor that reads it (here or in FlowStore, DeviceKit or FlowServices).
3. Update the JSON Schema and PRD §7 text if the field is part of the export contract; see
   `Packages/FlowFormat/CLAUDE.md`.
4. Tests in `Tests/FlowEngineTests/Config/` and the executor tests.

**Add an error code or validation rule**: constants sit in `Runtime/ActionExecutor.swift`; rules in
`Model/Flow+Validation.swift` with a case in `FlowIssue.swift`. Keep finding order stable and add a test.

## Testing

```bash
cd Packages/FlowEngine && swift test --parallel
scripts/coverage-gate.sh --package Packages/FlowEngine --min 100 Sources/FlowEngine/Template \
  Sources/FlowEngine/Schedule/CronExpression.swift Sources/FlowEngine/Schedule/CronField.swift \
  Sources/FlowEngine/Schedule/CronError.swift
```

- The gate invocation is copied from `.github/workflows/ci.yml`; add `--skip-test` to reuse a previous coverage run.
- Tests use Swift Testing. Runner tests load `Fixtures/runner/*.flow.json` from the repo root; the loader is
  `Tests/FlowEngineTests/Runtime/RunnerTestSupport.swift` and avoids FlowFormat on purpose.
- Scheduler tests use `ManualClock`; never sleep in tests. Every wait is bounded by `testWaitLimit` (5 s) and records an
  issue instead of hanging: `waitForSleeper(on:deadline:)`, `bounded(_:_:)` and `FirstOutcome` in
  `Tests/FlowEngineTests/Support/BoundedWaits.swift`. `ManualClock.waitForSleeper` returns `false` when its task is
  cancelled (and `true` once a sleeper is there), so a cancelled wait ends.
  `InMemoryRunStore` and `InMemoryFlowProvider` stand in for FlowStore.
- Wall-clock performance budgets (`elapsed < budget`) are written as `PerfBudget.scaled(<local budget>)`
  (`Tests/FlowEngineTests/Support/PerfBudget.swift`). The budget is what the code must meet on the developer's Mac
  and is enforced unchanged there; when `CI=true` (GitHub Actions sets it) it is multiplied by
  `PerfBudget.ciFactor` (3), because shared runners run the debug build about 2x slower and stall under
  `--parallel`. Never raise a local budget to make CI pass, never skip a budget on CI. FlowFormat, FlowStore,
  FlowServices and FlowUI carry the same file. Hang guards (`testWaitLimit`) are a different thing and are not scaled.
- Everything runs on plain macOS; nothing needs the app.

## Gotchas

- `matches_regex` is capped: left text over 64 KB or a pattern over 512 characters makes the rule `false` with a
  `warning` on that rule's output entry. Patterns built from event data are the user's risk.
- `map:` and `filter:` take an expression in a string literal; `item` is the element root and `true`, `false`,
  `null` and `item` are reserved slugs (`docs/guides/templates.md` §8).
- `format_date` uses the `env.timezone` root for its zone and falls back to `TimeZone.current`; a test that
  formats dates must set the zone explicitly.
- A string that is exactly one `{{ … }}` (no text, not even a space, around it) renders to the expression's
  JSON value, through `render` and `renderValue` alike: `"{{ trigger.value }}"` is a number, `"{{ trigger.value }} "`
  is text. Store rows rely on it for `REAL` columns (ADR 0022 §2).
- A filter argument is not an operator expression: `default: a + b` means `(x | default: a) + b`.
- Cron combines day-of-month and day-of-week with OR when both are restricted; no seconds field, no `@` macros
  (ADR 0024). A `daily_at` in a skipped DST hour fires at the next valid instant.
- A Send to Flow `wait` whose child pauses at an Approval fails with `flow_failed` at its `timeout_seconds`; the
  child stays `waiting` and can still be answered (`TimeoutExplaining`).
- Two unrelated runs that `wait` on each other's Flow block until `timeout_seconds` (ADR 0023 §4 limitation).
- Delay is exempt from `timeout_seconds` and does not survive an app restart; on launch the host marks
  `running` runs `aborted` with `app_restart`. Run Command is exempt from the runner's race too
  (`ActionType.boundsOwnTime`): its executor enforces the header `timeout` lowered by `timeout_seconds` (ADR 0042 §6).
- The runner swallows `RunStore` write failures on purpose so a store fault never stops automation (`docs/PLAN.md`,
  slice 3 open items).
- `Panel.refresh_seconds`: a missing key decodes to 60 but `null` means manual, so it is always encoded. A
  dashboard's `time_range` stays an opaque `JSONValue` here; its typed reading is FlowFormat's `DashboardTimeRange`
  (D-119). The humidity sample panels name `:from`, `:to` and `:bucket_seconds` (text only, bound in FlowStore).
- Config reader and spec parser share helpers: `ScheduleConfig` and the scheduler's `ScheduleSpec` read time zones
  through `TimeZone.sereno(parsing:)` (`""`, blank and `System` are the Mac's zone) and share the interval and
  offset bounds; `ScheduleParserAgreementTests` fails if they drift. Any new field read by both goes through one helper.
- Solar schedules need coordinates; `Flow.validate()` only reports `location_required` when given a
  `FlowValidationContext` (`validate(context:)`).

## Read next

- [ADR 0003](../../docs/adr/0003-json-event-model-and-template-syntax.md),
  [0005](../../docs/adr/0005-fixed-set-of-eleven-actions.md),
  [0006](../../docs/adr/0006-send-to-flow-wait-and-fire-and-forget.md),
  [0017](../../docs/adr/0017-actor-based-concurrency-model.md),
  [0022](../../docs/adr/0022-template-language-grammar-and-semantics.md),
  [0023](../../docs/adr/0023-runner-execution-model.md),
  [0024](../../docs/adr/0024-scheduler.md)
- `docs/guides/templates.md` (user-facing language reference), `docs/PRD.md` §5–§7 (event model, the actions;
  ADR 0040 and 0042 add Approval and Run Command).
