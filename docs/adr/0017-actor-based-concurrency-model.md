# 0017. Actor-based concurrency model

- Status: Accepted
- Date: 2026-09-28
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §5.2, §5.3

## Context

§5.2 requires the app to restore Flows, connect `DeviceKit` to HomeKit, register triggers, and run Flows "on a
serial-per-Flow actor with a global concurrency cap (default 8)." §5.3 mandates Swift 6 strict concurrency, an
actor-based `FlowEngine` (`FlowRunner` per Flow, `Scheduler`, `DeviceHub` in DeviceKit), and cancellable structured
concurrency for Delay. This ADR fixes the concrete actor boundaries and the coding policy that keeps §5.3
enforceable as the codebase grows.

## Decision

Swift 6 language mode with complete strict concurrency across every package and the app target. Runtime actors:
`FlowRunner` (one instance per Flow, serializing that Flow's runs), `Scheduler` (time-based triggers), `DeviceHub`
in DeviceKit (backend registration, the merged `AsyncStream<DeviceEvent>`, last-known device state), and a global
run limiter capping concurrent runs at 8 by default, user-configurable. Runs are structured-concurrency `Task`
trees only — cancellation propagates, `Delay` is a cancellable `Task.sleep`, and detached tasks appear only at
app-lifecycle roots. Every model type is a `Sendable` value type; events are immutable `JSONValue`; UI code is
`@MainActor` and consumes snapshots, never shared mutable state. No `@unchecked Sendable` or
`nonisolated(unsafe)` without a code comment citing this ADR and a reviewer sign-off; no locks or dispatch queues
inside engine code. Tests use Swift Testing's async support.

## Consequences

### Positive
- Data races become compile errors instead of runtime bugs.
- Per-Flow isolation matches §5.2 directly: a slow or stuck Flow cannot block any other Flow.

### Negative / risks
- Every cross-actor hop is an `await`; call sites that look synchronous in other languages are not.
- Third-party types (GRDB) must be used only through their documented `Sendable` APIs, constraining `FlowStore`'s
  implementation choices.

## Alternatives considered

- **GCD serial queues** — rejected: no compile-time isolation checking, the opposite of what §5.3 asks for.
- **One global engine actor** — rejected: a slow Flow would serialize behind every other Flow, violating the
  per-Flow isolation §5.2 states.
- **Combine pipelines** — rejected: cancellation and back-pressure are cleaner with `AsyncSequence`, and actors
  compose directly with structured concurrency; Combine would add a second concurrency model alongside Swift 6's.

## Related

- 0016 (package graph these actors live in)
- 0007 (DeviceKit / HomeKitAdapter, the actor's data source)
