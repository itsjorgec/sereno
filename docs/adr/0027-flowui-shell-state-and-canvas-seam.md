# 0027. FlowUI: app shell, editor state, the runtime seam and the canvas contract

- Status: Accepted
- Date: 2026-09-30
- Deciders: orchestrator (Claude Fable 5.1); Jorge (slice order and location decision, 2026-09-30)
- PRD: §5.1, §5.2, §11; DESIGN §2.5, §5, §8–§10, §12; ADR 0015, 0016, 0017, 0022 §6, 0023, 0026 §6

## Context

Slices 2–5 built everything below the UI: engine, stores, device hub, services and `AppRuntime`. Slice 6 ports
the four Phase 0 mockups into `FlowUI` (DESIGN §12, 33 components) with several subagents working in parallel.
They need one answer to four questions before any of them starts: where UI state lives and how a Flow edit
becomes a saved, registered Flow; how views reach the runtime without importing HomeKit or GRDB; how the
UIKit canvas and the SwiftUI chrome talk; and how any of it is tested by `swift test` on a plain macOS runner
(ADR 0021), where UIKit does not exist.

## Decision

### 1. Shell

`FlowUI` exports one entry point, `AppShellView(runtime: AppRuntime)`; the App target's `ContentView` becomes
a thin host (diagnostics stay behind a launch flag). The shell is SwiftUI: toolbar (DESIGN §12 #12), sidebar
(#13), main area (canvas · Devices · Data · Credentials · Settings), inspector (#14) and the runs drawer (#21),
laid out by hand with the D-28 resize handle (6 pt strip, `accentSoft` on hover/drag, double-click reset,
arrow nudge) — `NavigationSplitView` cannot honour D-19/D-28. Pane sizes and collapsed states persist in
`UserDefaults` under `ui.*`; "per window" (PRD §11.1) waits for a second window to exist.

### 2. Editor state

`AppModel` (`@MainActor @Observable`) is the root: the Flow list, the open `EditorDocument`, and the
per-section models (runs, devices, data, credentials, settings). `EditorDocument` owns one `Flow` **value**
and is the only writer of it:

- **Undo** is snapshot-based: `UndoStack<Flow>` records the value before each edit; typing and dragging
  coalesce into one entry within 500 ms (DESIGN §5). The document also registers with the window's
  `UndoManager` so the Edit menu's Undo/Redo and ⌘Z/⇧⌘Z are the same stack.
- **Validation** re-runs `flow.validate(context:)` after every edit; the inspector banner and the pills read
  the resulting `[FlowIssue]` (ADR 0022 §6). The context (location known, credential names, Flow slugs) comes
  from the runtime.
- **Autosave** debounces 1 s after the last edit and calls `FlowRepository.save` (version bump, snapshot,
  50 kept), then `AppRuntime.apply(flow:)` so triggers follow the saved Flow. ⌘S saves at once. Every
  persisted state is a version; if the snapshot table churns in dogfooding, `save` gets a `snapshot:` flag.
- **Clipboard** (D-09) is `{ format, format_version, actions, edges }` through `FlowFormat`; paste assigns
  fresh slugs and rewrites references with `Template.renaming`.

### 3. Runtime seam

Views never see GRDB, HomeKit or `URLSession`. `AppRuntime` (ADR 0026 §6) is the one object FlowUI receives,
and it exposes what the UI needs: `flowRepository`, `runRepository`, `credentialRepository`, `secretStore`,
`userTables`, `database` (settings), `deviceHub`, `status`, and two event paths — `events()`
(an `AsyncStream<RuntimeEvent>` from the new `RuntimeEventBus`, one per subscriber, in order) for the runs
drawer and status dots, and `RuntimeObserver` (1 s polling of `status`) for the health pill and Settings.
Commands the UI needs that the runner lacks (`runFlow`, `rerun`, `testAction`, `reconfigureWebhook`,
`pruneNow`) are added to `AppRuntime` as thin wrappers, never re-implemented in views. Notification
authorization is requested at `start()` when an enabled Flow has a Notify action, and from Settings.

### 4. Canvas contract

The canvas is UIKit (ADR 0015): `CanvasView` (`UIViewRepresentable`) hosts `CanvasController`, which owns the
promoted `LayerTreeRenderer` plus gestures, hit-testing, marquee, guides, snap, connection and splice drags,
context menus (`UIContextMenuInteraction`), key commands and the minimap. It talks to the document only
through `CanvasHost` (`Canvas/CanvasContract.swift`): the canvas reads `flow`/`selection`, asks for every edit
(`moveActions`, `connect`, `splice`, `deleteActions(reconnecting:)`, …) and never mutates a `Flow`. The
document pushes changes back with `apply(flow:)`, `apply(selection:)` and `apply(runOverlay:)`; the renderer
diffs the new `CanvasScene` against the old one and touches only changed layers. Level-of-detail below 35%
zoom (no text, no port labels) is part of the component, and the ADR 0015 re-measure is its acceptance test.

### 5. Inspector forms

One `FieldSchema` per `ActionType` in FlowUI (`Inspector/ActionSchemas.swift`) lists fields and their
`FieldKind` (DESIGN §8 "Field kinds → controls"). The form edits the raw `[String: JSONValue]` config and lets
the engine judge it (`ActionConfigs.issues(for:)` → `invalid_config`), so there is one source of validation.
Template fields use `TemplateEditor`; `on_error`/`timeout_seconds` are footer-only (D-11).

### 6. Testing

Everything below the view layer — `EditorDocument`, undo, clipboard, schemas, run overlay mapping,
autocomplete item generation, pill segmentation, filters/sorts — is UIKit-free and tested by `swift test` on
macOS against an in-memory `AppRuntime` on `SimulatedBackend`. UIKit and SwiftUI views are compiled and
exercised by the Catalyst build (`scripts/build-app.sh --no-sign` in CI), previews, and the perf script.

## Consequences

### Positive
- Five components can be built concurrently against three small contracts (`CanvasHost`, `AppRuntime`'s
  exposures, `FieldKind`), with no shared files.
- One mutation path (`EditorDocument`) gives undo, autosave, validation and trigger re-registration for free
  to every surface (canvas, inspector, palette, paste, auto-layout).
- The engine remains the single validator; the UI never grows a second config grammar.

### Negative / risks
- Snapshot undo copies the whole `Flow` per edit; at 500 nodes that is a few hundred KB per entry, bounded by
  session length. Acceptable; a diff-based stack is a drop-in later.
- Autosave bumps the version on every debounced save, so `flow_versions` churns faster than a manual-save
  model; capped at 50 snapshots.
- `RuntimeEventBus` uses a `Mutex` (Synchronization) because the producer is a synchronous closure on the
  store's actor; it lives in FlowServices, outside ADR 0017's engine rule, with the `EventFanOut` precedent.

## Alternatives considered

- **`NavigationSplitView` + `.inspector`** — free sidebar/inspector, but no 6 pt handle, no double-click
  reset, no D-19 limits, and the drawer would still be hand-made. Rejected.
- **Command-based undo (one `Command` type per edit with inverse)** — more code per edit and easy to get an
  inverse wrong; the Flow is a small value type, snapshots are simpler and always correct.
- **A redux-style single store for all UI state** — the runtime already is the source of truth for runs,
  devices and status; duplicating it into a store adds a sync problem without removing one.
- **Canvas edits applied inside the canvas, then reported** — would put undo and validation in two places.

## Related

ADR 0015 (renderer, LOD binding), 0016 (import rule), 0017 (actors), 0019 (secrets never in views), 0022 §6
(edit-time API), 0023 (runs), 0026 §6 (`AppRuntime`); DESIGN §2.5 (D-28), §5, §8, §9, §10; D-09, D-11,
D-19, D-20.
