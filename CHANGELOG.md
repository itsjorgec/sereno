# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html)
once it has a first release.

## [Unreleased]

### Added — Phase 1 slice 5 (2026-09-30)

- `FlowServices`, a sixth package (ADR 0026) for the executors that need system frameworks, behind
  testable seams: `HTTPRequestExecutor` over `URLSessionTransport` (credentials resolved only at send time
  in header values, query values and string bodies; separate strict and insecure-TLS sessions; header
  injection guard; 10 MB response cap), `WebhookServer` over `NWListener` (loopback `127.0.0.1:8642` by
  default, hand-parsed HTTP/1.1 with body and header caps, constant-time secret check, `202`/`wait` modes,
  32-connection cap), `NotifyExecutor` with `MacNotificationChannel`, `KeychainSecretStore` per ADR 0019,
  and `AppRuntime`, the composition of engine, stores, device hub, scheduler, listener and executors that
  the app starts at launch.
- FlowStore migration v003: credential metadata (`kind`, `created_at`, `last_used_at`, `note`) and a
  `CredentialRepository` with the delete guard's reference scan.
- Device Action verify tuning: an early read-back at 1 s while still listening for the notification, and
  `confirmed_by` in the emitted event.

### Added — Phase 1 slice 4 (2026-09-30)

- `HomeKitAdapter` (ADR 0025): a `@MainActor` bridge owns `HMHomeManager` and every HomeKit delegate; the
  actor drives a pure `HomeKitSession` state machine and `HomeKitStateTracker`, enumerates every home,
  subscribes to characteristic notifications, tracks reachability, re-subscribes on reload and wake,
  reconciles missed transitions by diff, and maps HomeKit errors to `DeviceError`. Verified read-only on a
  real Home (2 homes, 63 accessories → 90 devices, 214 subscriptions).
- `HomeKitMapping`: complete HAP service and characteristic tables, value normalisation both ways
  (mireds/kelvin, HAP enums, `{h, s, b}` colour), `custom(UUID)` for every unmapped readable characteristic,
  informational services hidden. `HomeKitHealth` snapshot for the health pill and Settings › HomeKit.
- Device Event trigger (`DeviceEventSource`: seven conditions, debounce, `only_if_changed`, reconcile) and
  Device Action executor (write, verify by notification or read-back within 5 s, `verified` flag,
  `latency_ms`), both tested on the simulated backend with a manual clock.
- `--homekit-probe` diagnostics mode (read-only by default; a confirmed write path behind
  `--homekit-probe-allow-write` for checkpoint (d)), `scripts/homekit-probe.sh`, and the PRD §3 C3
  `HMAccessorySetupManager` spike button.

### Fixed

- A Catalyst app exec'd directly from a shell is attributed by TCC to the terminal and aborts on its first
  HomeKit access; every script now launches the app through LaunchServices.

### Added — Phase 1 slice 3 (2026-09-30)

- Runner (ADR 0023): `RunCoordinator`, one `FlowRunner` actor per Flow, a global limiter of 8 concurrent
  runs, event-tree execution (an action with two incoming edges runs once per event; no joins), PRD §6.1
  context assembly with opaque `$credential:` placeholders, `on_error` stop/continue/retry with bounded
  backoff, per-action timeouts (Delay exempt), cancellation, and run records through the `RunStore`
  protocol. Pure executors for Condition (13 operators, D-17 semantics), Transform (build/extract/pick),
  Delay and Send to Flow (wait/fire-and-forget, depth 8, cycle detection).
- Scheduler (ADR 0024): `Scheduler` actor with a hand-written five-field cron parser (100% line coverage,
  gated in CI), interval, daily_at, NOAA sunrise/sunset from the location in settings, time zone and DST
  rules, `days_of_week`, catch-up of at most one missed occurrence, and an injectable clock (`ManualClock`
  for tests).
- Typed configs for all 11 action types under `FlowEngine/Config` with `invalid_config` findings in
  `Flow.validate()`, declared output shapes for the autocomplete, and a shared duration grammar
  (`30s`, `5m`, `2h`, `1h30m`, seconds).
- FlowStore: migration v002 (run tree columns and runs-drawer indexes), `FlowRepository` (save/load,
  `flow_versions` kept to 50), `RunRepository` (records, queries, launch recovery to `aborted`/`app_restart`,
  retention by age and size, 256 KB payload truncation), the Store action executor (insert/upsert with
  `key_fields`), and typed settings keys (concurrency, retention, location).
- `JSONValue` decoding is capped at 64 nested levels (security follow-up from slice 2). Ten runner fixtures
  under `Fixtures/runner/`.

### Added — Phase 1 slice 2 (2026-09-30; checkpoint (c) passed the same day)

- `FlowEngine/Template`: the PRD §8 template language as a hand-written lexer, parser and
  evaluator (ADR 0022) — `{{ }}` delimiters, paths with bracket keys, literals, the operator set
  with D-17 comparison semantics, all 22 filters, typed whole-field values, `null` for unknown
  paths, `TemplateError` with UTF-16 positions, a 32-deep nesting cap and a 128-deep AST cap.
  Edit-time API: `Template.references`, `Template.validate` with `TemplateScope`
  (unresolved / off-path / unknown-path issues), `Template.renaming`. Every file under
  `Template/` is at 100% line coverage, enforced by `scripts/coverage-gate.sh` in CI.
- `Flow.validate()` now reports template issues (`template_syntax`, `unresolved_reference`,
  `off_path_reference`) with the config field path and source range, and `reserved_slug` for
  actions slugged `true`, `false`, `null` or `item`; `Slug.derive` never produces those.
  `Flow.renamingAction` rewrites references through the parser. `FlowImporter` rejects a
  document on errors only; warnings import with the Flow disabled.
- `docs/TEMPLATE.md`: the user-facing language reference (every example run through the engine).
- Canvas rendering decided (ADR 0015, PRD §11.11): both candidates were built behind one
  `CanvasScene`/`CanvasViewport`/`CanvasRenderer` contract and measured by a scripted harness
  (`--perf-canvas <renderer>` launch path, `scripts/perf-canvas.sh`, `CanvasPerfReport` JSON,
  reports under `docs/research/canvas-perf/`). The `CALayer`-per-node `LayerTreeRenderer` stays as
  the seed of the canvas components; the single custom-drawn-layer prototype was deleted after
  measurement (`docs/research/2026-09-30-canvas-rendering-prototype.md`). The placeholder root
  view has an interactive "Canvas prototype" section.

### Changed

- The app is named **Sereno** (2026-09-30); the `APP_NAME` placeholder is gone from
  code, docs, fixtures, mockups and the export format (`sereno.flow`).

### Added — Phase 1 slice 1 (2026-09-28)

- Five local Swift packages under `Packages/` (Swift 6 language mode, strict
  concurrency, Swift Testing): `FlowEngine` (`JSONValue`, `Slug`, the 11
  `ActionType`s, `Action`/`Edge`/`Flow`, graph queries, delete-with-reconnect,
  slug rename, `Flow.validate()`), `FlowStore` (GRDB 7.11.1, `AppDatabase` in
  WAL mode, migration v001 with the PRD §9.1 tables, Store-action user tables
  with generated, indexed columns and "Promote to column", schema-dump
  regression fixture), `DeviceKit` (`DeviceBackend` DAL per PRD §12,
  `Capability` with value kinds, `DeviceHub` actor with multi-subscriber
  events, HAP service table, guarded `HomeKitAdapter` stub, fixture-driven
  `SimulatedBackend`), `FlowUI` (`DesignTokens` mirroring DESIGN.md §2, a
  33-colorset light/dark Asset Catalog, placeholder `RootView` token gallery).
- `App/`: XcodeGen-generated Mac Catalyst app with the `.mac` idiom
  (`TARGETED_DEVICE_FAMILY` 6), the HomeKit entitlement, a runtime-loaded
  `macOSBridge` AppKit bundle, an xcconfig chain with a gitignored
  `Local.xcconfig` for the Team ID, `scripts/bootstrap.sh` and
  `scripts/build-app.sh`.
- `.github/`: CI on `macos-26` (`swift test` per package, unsigned `xcodebuild`,
  SwiftLint/SwiftFormat, mockup lint, `scripts/check-imports.sh` enforcing the
  PRD §5.1 import rules), issue and PR templates, `labels.yml` with a sync
  workflow, `scripts/seed-component-issues.sh` for the DESIGN.md §12 components.
- `Fixtures/`: `sample-flow.flow.json` (the 10-step sample Flow with symbolic
  device and credential references), `devices.json` (14 simulated devices),
  `perf-500x800.flow.json` generated by `scripts/flow-fixtures.py`; JSON Schema
  `flow.v1.schema.json` for the `.flow.json` format.
- ADRs 0016–0021 (package layering and the HomeKit-import rule, actor
  concurrency model, sandbox readiness, Keychain-only secrets, Webhook trigger in
  MVP, build tooling); ADR 0014 accepted (GRDB.swift).
- README "Build & run in 5 minutes"; CONTRIBUTING rewritten for Phase 1.

### Added — Phase 0

- Product Requirements Document (`docs/PRD.md`) covering scope, architecture,
  the 11-action specification, the template language, data model, export
  format, canvas UI/UX spec, and roadmap.
- Phase 0 design kit (`mockups/shared/`): design tokens, node styling, theme
  toggle, and sample Flow/event/device data shared across the interactive
  HTML mockups.
- Four interactive mockups (`mockups/01`–`04`): canvas editor, inspector with
  `{{ }}` autocomplete, runs and events drawer, Flows list / devices / data /
  settings.
- `docs/DESIGN.md`: the design specification derived from the mockups.
- ADRs 0001–0013 recording the PRD decision table; 0014–0015 proposed.
- `docs/research/`: HomeKit / Catalyst constraint re-verification (2026-09-19).
- `scripts/lint-mockups.py` and `scripts/screenshot-mockup.sh` for mockup review.
