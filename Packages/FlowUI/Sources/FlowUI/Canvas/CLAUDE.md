# Canvas

The node canvas: a UIKit view tree (one `CALayer` per node, one `CAShapeLayer` per edge) wrapped for SwiftUI, with
gestures, hit-testing, context menus, key commands, a minimap and the action tray. It must never mutate a `Flow`:
every edit goes to the document through `CanvasHost`, and the document pushes the new state back. The rendering
choice is ADR 0015; the seam with the document is ADR 0027 §4. Package rules: see `Packages/FlowUI/CLAUDE.md`.

## Layering

- Imports `FlowEngine`, `FlowFormat`, `CoreGraphics`, `Foundation`; UIKit and QuartzCore only inside
  `#if canImport(UIKit)`. No HomeKit, AppKit, GRDB, `FlowServices` or `FlowStore` (the runtime reaches the canvas
  as a `CanvasRunOverlay` value built by the document).
- Pure logic is UIKit-free so `swift test` on macOS covers it: `CanvasContract.swift`, `CanvasScene*.swift`,
  `CanvasRunStyle.swift`, `CanvasCommands.swift` and all of `Interaction/`. Controller, layer tree, tray, minimap and
  harness need UIKit and are verified by the Catalyst build and by hand.

## Map

All under `Sources/FlowUI/Canvas/`.

| Part | Responsibility | Key types |
|---|---|---|
| Contract (`CanvasContract.swift`) | The seam with the document | `CanvasHost`, `CanvasOptions`, `CanvasRunOverlay` |
| Scene (`CanvasScene*.swift`) | Immutable picture of a Flow; diff of two | `CanvasScene`, `CanvasNode`, `CanvasBadge` |
| `Controller/` | Owns renderer and overlays; gestures to host calls | `CanvasController`, `CanvasContainerView` |
| `LayerTree/` | The renderer: layers, edges, states, LOD, hit-test | `LayerTreeRenderer`, `NodeLayer`, `EdgeLayerSet` |
| `Interaction/` | Pure drag, hit, menu, navigation math | `CanvasDragMath`, `CanvasMenuModel`, `CanvasPortHitMath` |
| `CanvasSubtitles.swift`, `CanvasDeviceNames.swift` | Node second line. Device nodes read names and formatted values (D-93): `CanvasDeviceNames` is the id to name/room/type lookup (kept current by `CanvasDeviceDirectory` from the hub's add/remove events and the first backend state event that answers (`HomeAnswer`); `isLoaded` is an explicit flag, set by that answer or by any non-empty list, never by list size alone; no live values, readings and reachability events schedule nothing, so a state change never touches node text); `CanvasSubtitles.subtitle(for:devices:aliases:measure:)` returns a `CanvasSubtitle` (drawn text, full text, warning, `isShortened`); `aliases` (a `CapabilityAliasTable`, by default `CanvasDeviceNames.aliases`, built from the devices' `capabilityAliases`; ADR 0037, D-132) names a custom capability and writes its value with the unit ("Eve Energy · Consumption is above 120 W"; without one, "Characteristic E9A1C40D is above 120"). `CanvasTextMeasure` measures the real 11 pt width; the device name is shortened in the middle, never below 3 characters (`minimumNameLength`), so capability and value stay whole. Beside a run's duration label the measure is `narrowed(by: CanvasGeometry.durationReserve)` (146 pt, not 218); `CanvasGeometry.subtitleWidth(withDuration:)` is the one source of the width for the fit and for `NodeLayer`. The width cache (`SubtitleWidthCache`) belongs to one measure, is not `Sendable` and has no lock; `CanvasController` holds one measure for its lifetime and passes it to every `CanvasScene` | `CanvasSubtitles`, `CanvasSubtitle`, `CanvasDeviceNames` |
| `Tray/` | 44 pt left rail of the 13 action types (`ActionType.allCases`, grouped by category) | `ActionTrayView` |
| `Minimap/`, `Preview/` | Viewport thumbnail; in-memory host for previews | `CanvasMinimapView`, `CanvasPreviewHost` |
| `Harness/` | Scripted perf run and interactive mode | `CanvasPerfDriver`, `PerfCanvasLaunch` |

Entry points: `CanvasView` (`UIViewRepresentable`) hosts a `CanvasController`; `CanvasRenderer` is the protocol the
harness drives and `CanvasRenderers.all` lists the one implementation, `LayerTreeRenderer`.

## Invariants

- Data flow is one way: gesture, key or menu calls a `CanvasHost` method; `EditorDocument` edits the `Flow`; the
  controller receives `apply(flow:)`, `apply(selection:)`, `apply(selectedEdge:)`, `apply(runOverlay:)`; the renderer
  diffs `CanvasScene`s and touches only changed layers. Undo, validation and autosave stay in the document.
- Everything is `@MainActor`. No `@unchecked Sendable`, no locks, no `DispatchQueue` (ADR 0017).
- Disable implicit `CATransaction` actions on every mutation; animate only with the explicit DESIGN §2.3 motions.
- Hit-testing uses the spatial index in `CanvasScene` (ports, then nodes, then edges), never `CALayer.hitTest`.
- Edge paths are cached and rebuilt only when an endpoint moves; hit paths are built lazily.
- Text `contentsScale` is re-applied at least 150 ms after the last zoom change (`LayerTreeOptions.rescaleDelay`).
  Below `CanvasOptions.levelOfDetailZoom` (0.35) text, port labels and shadows are dropped.
- Colours and sizes come from DESIGN tokens: `CanvasPalette` reads the same asset catalog as `DesignTokens`;
  `LayerTreeStyle` resolves tokens per appearance. No literal colours in layer code.
- Accessibility: nodes and ports are `UIAccessibilityElement`s (`LayerTreeCanvasView`); menus add custom actions.
- Device node text: `NodeLayer` draws "Choose a device" / "Missing device" as a leading run in `warning`; a shortened
  node shows the full line as a hover tooltip (`CanvasController+Menus`); VoiceOver reads the full line with the warning
  in words (`CanvasSubtitle.Warning.spoken`). `CanvasSceneDiff` restyles a node when its text or warning changes.
- Previews: use `CanvasPreviewHost`; every canvas view must keep a compiling `#Preview`.

## How to extend

**Add a node badge or state.** Badge: add a case to `CanvasBadge` (`CanvasScene.swift`), map it in
`CanvasRunStyle.swift` and `LayerTreeStyle.badge(_:)`, and cover it in `CanvasRunStyleTests`. Visual state
(hover, selected, dimmed): add it in `NodeLayer+States.swift` / `LayerTreeRenderer+States.swift`; if it changes node
text or geometry, update `CanvasSceneDiff.needsRebuild` so the diff rebuilds instead of patching.

**Add a context-menu item.** Add a case to `CanvasMenuCommand` and place it in the right `CanvasMenuModel` builder
(`node`, `edge`, `canvas`, `outputPort`, `inputPort`) with its DESIGN §6 order and shortcut hint; handle it in
`CanvasController.run(_:)` (`Controller/CanvasController+Menus.swift`) by calling a `CanvasHost` method (add one to
the protocol, `EditorDocument+CanvasHost.swift` and `CanvasPreviewHost` if none fits). Extend `CanvasMenuModelTests`.

**Add a gesture or key.** Put decisions in a pure function in `Interaction/` with tests; install the recognizer in
`CanvasController+Gestures.swift` (pan, zoom, tap, hover) or `+Drags.swift` (move, connect, marquee), or the
key command in `+Keyboard.swift`. Keep shell-level keys (⌘Z, ⌘K) in `MenuCommand`, not here. Update DESIGN §5/§7.

## Testing / running

```sh
cd Packages/FlowUI && swift test --filter Canvas   # pure canvas logic, macOS only
scripts/build-app.sh --no-sign                 # compiles the UIKit parts
scripts/perf-canvas.sh --runs 3                # Release, signed build, 500 nodes
scripts/perf-canvas.sh --interactive           # the real canvas on the fixture
```

The perf run needs the window frontmost on the built-in 120 Hz display and an idle Mac. It reads
`Fixtures/perf-500x800.flow.json` and writes JSON to `docs/research/canvas-perf/`. Targets (PRD §11.11): at most 1%
dropped frames while panning, hit-test p99 under 1 ms, first paint of 100 nodes under 100 ms.

## Gotchas

- `swift test` does not compile the UIKit files; the Catalyst build is the only compile check for them.
- The perf harness drives the bare renderer; gestures and the controller are not part of the measurement.
- `CanvasView` retries a pending "centre on" request every 50 ms for up to 2 s instead of using a layout hook.
- Dimmed nodes in a run overlay are by design (D-23, `CanvasRunStyle.dimmedOpacity`), not a bug.
- The opening fit follows the canvas's size until the user moves the view (D-126): `CanvasController.fitFollow`
  (`Interaction/CanvasFitFollow.swift`, tested in `CanvasFitFollowTests`) is set by `fitToScreen` and cleared by
  `userMovedViewport()`, which every user zoom or pan calls (scroll, pinch, drag-pan, `zoom(to:)`, `center(on:)`);
  `canvasAreaDidResize` re-fits while it is set, else keeps the centre (`CanvasViewport.recentred`). A new way to
  move the view must call `userMovedViewport()`, or a later resize undoes it.
- Pointer scroll and pinch zoom around the cursor; rates live in `CanvasNavigationMath`, tested in
  `CanvasPointerMathTests`.
- The tray hover card (D-52) is driven by one `UIHoverGestureRecognizer` on the whole rail; the pure
  `TrayHoverSchedule` decides show/hide and `CanvasContainerView` hosts the SwiftUI card. Keep the card
  non-interactive so it never blocks a drag.

## Read next

ADR 0015 (and `docs/research/2026-09-30-canvas-rendering-prototype.md`, `2026-09-30-canvas-lod-remeasure.md`),
ADR 0027 §4; DESIGN §3 nodes, §4 edges, §5 interactions, §6 menus, §7 keys, §9 run styling; D-02 to D-10, D-23.
