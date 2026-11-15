# 0023. Runner execution model: event trees, executor registry, run records

- Status: Accepted
- Date: 2026-09-30
- Deciders: Jorge (fan-in semantics, 2026-09-30); orchestrator (Claude Fable 5.1)
- PRD: §5.2, §5.3, §6, §6.1, §7 (common fields), §7.2 A3/A5/A8, §9.1, §11.8; ADR 0006, 0017, 0019, 0022

## Context

§5.2–5.3 fix the shape of the runtime (a `FlowRunner` actor per Flow, a global concurrency cap of 8,
structured-concurrency cancellation, Delay as a cancellable sleep) and §6 defines a Run as "a tree of Action
Executions". They do not say what happens when an action has several incoming edges, how the template context
of §6.1 is assembled, how `on_error`/`timeout_seconds` interact with the `error` port, what the runner does
with `credentials`, or where run records are written. Slice 3 builds the runner, so those rules are fixed here
before any executor is written.

## Decision

### 1. A Run is an event tree (no joins)

A trigger emits one event; every edge leaving an action on the port its execution chose delivers that
execution's output to the target action as a **separate execution**. An action with two incoming edges runs
once per arriving event and its two executions are independent siblings in the tree. There is no join,
barrier or merge in MVP (Jorge, 2026-09-30; node-graph automation semantics, and the only reading under which §6's "tree" and
§6.1's "actions on the executed path" are well defined). Execution order within a run is depth-first in edge
declaration order; sibling executions do not run concurrently (a `FlowRunner` serialises its Flow, §5.2).

### 2. Template context of an execution (§6.1)

For an execution E, `context[slug] = output` for every execution on the path from the trigger to E's parent,
`trigger` is the trigger's output, `flow` is `{ name, slug, run_id, started_at }`, `now` is the ISO-8601
UTC instant at the start of E, `env` is `{ timezone, sunrise, sunset }` from an injected `RunEnvironment`,
and `credentials` is an object whose values are **opaque placeholders** `"$credential:<name>"` for every
credential name the Keychain lists. An action referencing a slug that is not on E's path gets `null`
(PRD §8; the edit-time warning is ADR 0022 §6). The placeholders are resolved only by executors that send
them out of process (HTTP Request headers/body, slice 5) at send time; a Transform that copies
`{{ credentials.x }}` into an event copies the placeholder, so secrets never enter run records or exports
(PRD §5.5, ADR 0019).

*Note (2026-11-15, security review):* a bare `$credential:<name>` was an in-band token, so third-party text a Flow
forwarded into an HTTP value (a webhook body, a feed title, a device name, a CSV cell) that read
`$credential:slack_token` was resolved and the secret sent. Placeholders are now `$credential:<nonce>:<name>`, the
nonce being 128 random bits minted per run (`CredentialPlaceholder.makeNonce`), and a sending executor resolves only
the exact placeholders its own context's `credentials` object holds (`CredentialPlaceholder.trusted(in:)`); any other
`$credential:` text, a bare one or one carrying another run's nonce, is sent as literal text. A `$credential:<name>`
typed into an HTTP Request config value is bound to the run's placeholder before rendering, so it keeps working;
Notify and Store still refuse any `$credential:` text. Consequence: a placeholder does not carry across runs, so one
passed to a child through Send to Flow, or read from a recorded run by the inspector's Test, stays literal text
(the child and the Test have their own `credentials`).

### 3. Errors, ports, `on_error`, timeouts

An executor either returns `(output, port)` or throws `ActionError(code, message)`. A `TemplateError` is
`template_error` with its position; a timeout (`timeout_seconds`, default 30) is `timeout`; cancellation is
`cancelled`. On error the runner applies the action's `OnErrorPolicy`: `retry` re-runs the executor up to
`count` more times (`fixed`: 1 s between attempts; `exponential`: 1, 2, 4 … s, capped at 60 s), each attempt a
new `ActionExecution` row with `attempt` incremented. When attempts are exhausted the execution is recorded
`failed` with the error event `{ "error": { "code", "message", "action" } }`; that event is delivered to every
edge on the action's `error` port regardless of policy. Then `stop` ends the run as `failed`: after the `error`-port
delivery no new execution starts anywhere in the run (PRD §7 "abort the Run"); `continue` also delivers the
error event down the `default` port and the run status is unaffected. A run whose trigger execution fails is
`failed`. A failed action's error event is its output in the context, so `{{ fetch.error.message }}` works in
`error`-port handlers. **Delay is exempt from `timeout_seconds`** (its `duration`/`until` is its own bound,
PRD §7.2 A5); every other type times out. A disabled action (`enabled: false`) records no execution: its
incoming event passes straight through to its successors on every non-error port (decided 2026-09-30).

### 4. Actors and the cap

`FlowRunner` (one per Flow, created by a `RunCoordinator`) owns that Flow's queue: runs of one Flow execute
one at a time in arrival order. `RunLimiter` caps runs executing concurrently across all Flows at 8
(settings key `runner.max_concurrent_runs`). A parent run waiting on a Send to Flow `wait` call releases its
slot while it waits and re-acquires it after, so nested waits cannot deadlock the limiter; recursion is bounded
by ADR 0006 (depth 8, self-wait forbidden, run-time cycle stop → `flow_cycle`). `fire_and_forget` enqueues
the child run and emits `{ "run_id" }`; it is bounded only by the depth cap. A `wait` child that ends `failed`
or `aborted` fails the calling action with `flow_failed` (so the `error` port can handle it) rather than
returning `null`; a `wait` that times out or whose parent is cancelled cancels the child run. Known
limitation: two unrelated runs that `wait` on each other's Flow (A→B while a separate B→A) block until
`timeout_seconds` breaks one, because the ancestor-chain cycle check cannot see across runs. **Payload delivery:** the rendered `payload` becomes the child run's
trigger event — the child run starts with one synthetic, already-succeeded execution per enabled trigger
action of the child whose output is the payload, so inside the child `trigger` is the payload and every
subtree hanging off a trigger runs. A child with no enabled trigger fails the call with `flow_no_trigger`.
`wait` returns the output of the child's `return_action` execution (the last completed execution when none
is marked, PRD §7.2 A8); if the marked action ran more than once (fan-in), the last completion wins. Cancellation is structured: cancelling a run cancels its task tree;
Delay is `Task.sleep`; on launch every run still `running` in the store is marked `aborted` with error code
`app_restart` (PRD §7.2 A5).

### 5. Executors are injected

`FlowEngine` defines `ActionExecutor` and a registry keyed by `ActionType`; it implements Condition,
Transform, Delay and Send to Flow (pure Swift). Store lives in `FlowStore`, Device Action in `DeviceKit`,
HTTP Request and Notify in FlowUI/App (they need `URLSession` and `UserNotifications`). An action whose type
has no executor registered fails with `executor_unavailable`. Triggers are not executors: a trigger source
(scheduler, device hub, webhook listener) calls `RunCoordinator.start(flow:trigger:event:)`.

### 6. Records

`Run` and `ActionExecution` are `FlowEngine` value types mirroring PRD §9.1's `runs` and
`action_executions` rows, plus `parent_execution_id` and `port` so the tree can be rebuilt for the runs
drawer (DESIGN §9). The runner writes them through the `RunStore` protocol (start/finish of a run, start/
finish of an execution); `FlowStore` implements it over GRDB and `InMemoryRunStore` serves tests. Payloads
larger than 256 KB are truncated by the store with a `{ "$truncated": true, "bytes": n }` marker (PRD §9.1);
retention (30 days / 500 MB) is the store's job.

## Consequences

### Positive
- Every rule an executor author needs is in one place; executors stay ten-line functions.
- The context rule makes ADR 0022 §6's static "upstream" approximation exactly the run-time truth.
- Secrets cannot reach run records by construction.

### Negative / risks
- `RunCoordinator` keeps the last 512 completed outcomes in memory for `outcome(of:)`; history beyond that is
  the store's.
- No joins: fan-in patterns ("wait for both branches") need a Store table plus a second Flow in MVP.
- Retry re-runs a whole executor, so a Send to Flow `wait` retry starts a fresh child run.

## Alternatives considered

- **DAG execution with joins** — rejected for MVP: needs a join concept in the PRD, the UI and the export
  format, and PRD §6 already says "tree".
- **Resolving credentials into the context** — rejected: a Transform or Store could persist them (PRD §5.5).
- **Executors as a closed enum inside FlowEngine** — rejected: HTTP, Notify and Device need frameworks
  FlowEngine must not import (ADR 0016).

## Related

- 0006 (Send to Flow bounds), 0017 (actors), 0019 (secrets), 0022 (templates), 0024 (scheduler)
