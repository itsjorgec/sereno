# 0016. Package layering and the HomeKit-import rule

- Status: Accepted
- Date: 2026-09-28
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1)
- PRD: §5.1, §12, §14

## Context

§5.1 splits the app into independently testable Swift packages and restricts HomeKit imports to
`DeviceKit`/`HomeKitAdapter`; §14 lists `Packages/` as the open-source layout contributors build against (goal 5,
"easy to contribute to"). §12 defines the `DeviceBackend` protocol and the `SimulatedBackend` fixture backend that
let contributors and CI run without real HomeKit devices. The layering below is fixed at Phase 1 slice 1 start
(`docs/PLAN.md`) so every later slice builds against a stable graph.

## Decision

Five local SPM packages under `Packages/`, an acyclic dependency graph:

```
FlowEngine   ← (nothing; Foundation only)
FlowFormat   ← FlowEngine
FlowStore    ← FlowEngine, GRDB (ADR 0014)
DeviceKit    ← FlowEngine
  targets: DeviceKit (protocols/models/DeviceHub) · HomeKitAdapter · SimulatedBackend
FlowServices ← FlowEngine, FlowFormat, FlowStore, DeviceKit   (added 2026-09-30, ADR 0026; FlowFormat since slice 6 for
                                                   symbolic export and import, ADR 0029; graph corrected 2026-10-29)
FlowUI       ← FlowEngine, FlowFormat, FlowStore, DeviceKit, SimulatedBackend, FlowServices
App          ← FlowUI, HomeKitAdapter          (composition root; only place that links the adapter)
macOSBridge  — AppKit bundle inside App/, loaded at runtime, no package deps
```

`JSONValue` lives in `FlowEngine` and is the shared event/config currency, which is why `DeviceKit` depends on
`FlowEngine` rather than the reverse. `HomeKitAdapter` is the only module in the repository that imports `HomeKit`;
every file is wrapped in `#if canImport(HomeKit)`, so a plain `swift build` on a macOS CI runner compiles it to an
empty module while the Catalyst app build compiles the real adapter. `scripts/check-imports.sh` enforces this in
CI — failing on `import HomeKit` outside the adapter directory, UI-framework imports (UIKit/AppKit/SwiftUI) or
GRDB/Combine inside `FlowEngine`/`FlowFormat`, UI-framework imports in any package but `FlowUI`, and
`import HomeKitAdapter` outside `App/` — alongside `swift test` for every package on a plain macOS runner. Platform
floors and toolchain are ADR 0021.

## Consequences

### Positive
- Each layer builds and tests in seconds with `swift test`, independent of Xcode, Catalyst, or HomeKit — matching
  §5.1's testability rule and goal 5.
- HomeKit isolation is mechanical (a lint script), not a code-review convention.

### Negative / risks
- `DeviceKit` carries an engine dependency it doesn't otherwise need.
- Every `HomeKitAdapter` file must carry the `#if canImport` guard; a missed guard breaks the plain macOS build, so
  the lint script must stay in CI.

## Alternatives considered

- **One package, many targets** — rejected: contributors couldn't build or test one layer in isolation, which
  §5.1 asks for.
- **A sixth "Core" package for `JSONValue`** — rejected: one type doesn't justify a package; revisit if `DeviceKit`
  ever needs to be engine-free.
- **`FlowEngine` depending on `DeviceKit`** — rejected: it would pull the device layer and HomeKit-adjacent targets
  into the engine's `swift test`.

*Note (2026-11-15, ADR 0038, Proposed):* `import LocalAuthentication` may appear only under `App/Sereno/` (the host;
`SensitiveActionConfirmer.swift`). No package imports it, so FlowUI reaches the Touch ID dialog through
`HostServices` and tests use a fake host. `scripts/check-imports.sh` rule (vi) enforces it.

## Related

- 0007 (HomeKit-only backend and the DAL this layering builds on)
- 0014 (GRDB choice for FlowStore)
- 0017 (concurrency model for `DeviceHub` and the runtime actors)
- 0021 (toolchain, platform floors, project generation)
