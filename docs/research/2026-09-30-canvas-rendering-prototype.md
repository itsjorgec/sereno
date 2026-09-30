# Canvas rendering prototype measurements — 2026-09-30

## TL;DR
- Both prototypes were run three times each against the 500-node / 800-edge perf fixture. Option A (`CALayer` per node, `layers`) is at or near the PRD §11.11 targets. Option B (one drawn layer, `drawn`) fails zoom badly.
- Hit-test and first paint pass for both. Pan misses the strict 1% bar for both (A 1.9%, B 4.3% median), but A's misses are isolated single vsync slips.
- B's zoom phase ran at about 72 fps with 53.6% dropped frames (median). A's zoom stayed at about 116 fps with 0.9% dropped.
- A is cheaper on memory (64 MB vs 74 MB) and fits live-run animation and VoiceOver without a hybrid. The evidence favours A.

## 1. Purpose and targets

ADR 0015 (canvas rendering strategy) needs measurements, not opinions. PRD §11.11 sets three targets: 120 Hz-smooth pan/zoom with 500 nodes and 800 edges on an M-series Mac, hit-testing under 1 ms, and first paint of a 100-node Flow under 100 ms. The harness turns them into pass/fail as follows (`CanvasPerfTargets` in `Packages/FlowUI/Sources/FlowUI/Canvas/CanvasPerfReport.swift`):

- A frame is **dropped** when it lasts longer than 1.5x the 8.33 ms vsync budget (12.5 ms).
- Pan or zoom is **120 Hz-smooth** when at most 1% of frames are dropped.
- Hit-test passes when p99 is under 1 ms. First paint of 100 nodes passes under 100 ms.

Machine, from the `machine` block of every report: Mac14,10, Apple M2 Pro, 16 GB, macOS Version 27.0.1 (Build 26A434), built-in display at 120 Hz max, scale 2, Release build.

Caveat on the layers zoom phase. Its p99 of 12.5 ms is the ProMotion display stepping down to 80 Hz (1000/80 = 12.5 ms) for some frames, not a renderer stall. 12.5 ms sits exactly on the 1.5x threshold, so those frames straddle the dropped/not-dropped line, decided by sub-microsecond timestamp jitter (for example 12.500042 ms counts, 12.499709 ms does not). That is why the layers zoom rate (0.7–1.2%) sits right at the 1% bar. Read it as "about 1%, borderline", not as a precise pass.

## 2. Method

The scripted driver is `Packages/FlowUI/Sources/FlowUI/Canvas/Harness/CanvasPerfDriver.swift`, running inside a `CanvasHarnessView` that is on screen, driven by a `CADisplayLink`. Phases: a 5 s pan along a circle, a 5 s zoom following a sinusoid between 0.25x and 2.0x, a 2 s node drag, then 10 000 seeded hit-tests at the fit viewport. Frame durations are the deltas between consecutive `CADisplayLink.timestamp` values (the first tick is skipped). Hit-test samples are wall-clock latencies per call, and the hit tally shows both renderers classified the same 10 000 points identically.

First paint means opening a Flow in an already-running app, not window start-up. The empty container is presented and two display-link callbacks are awaited (warm-up). Then t0 is taken just before the renderer is created, the view is added, the viewport set to fit, and the layer tree flushed. First paint is the time to the first display-link callback after the flush. It is measured for the first 100 nodes (torn down afterwards), then for the full 500-node scene, which stays for the remaining phases. Memory is resident memory after the 500-node scene is on screen minus resident memory before it was created. `scripts/perf-canvas.sh` builds Release, signs, and runs the binary directly, writing `docs/research/canvas-perf/<renderer>-run<N>.json`.

## 3. Results

All numbers below are computed from the six JSON reports with a script; none were typed by hand. "Dropped" is frames over 12.5 ms.

### First paint and memory

| Renderer | Run | First paint 100 nodes (ms) | First paint 500 nodes (ms) | Memory delta (MB) |
|---|---|---|---|---|
| layers | 1 | 45.2 | 87.4 | 64.2 |
| layers | 2 | 56.6 | 74.4 | 65.3 |
| layers | 3 | 47.9 | 74.8 | 64.2 |
| drawn | 1 | 88.7 | 41.3 | 76.0 |
| drawn | 2 | 56.4 | 41.3 | 74.0 |
| drawn | 3 | 76.0 | 41.3 | 72.6 |

### Pan (5 s circle)

| Renderer | Run | p50 (ms) | p99 (ms) | max (ms) | Dropped/frames | Dropped % | fps |
|---|---|---|---|---|---|---|---|
| layers | 1 | 8.33 | 16.67 | 25.58 | 13/571 | 2.3% | 113.9 |
| layers | 2 | 8.33 | 12.50 | 33.87 | 6/576 | 1.0% | 115.1 |
| layers | 3 | 8.33 | 16.67 | 32.23 | 11/566 | 1.9% | 113.0 |
| drawn | 1 | 8.33 | 16.67 | 38.26 | 35/561 | 6.2% | 112.2 |
| drawn | 2 | 8.33 | 16.67 | 16.67 | 25/575 | 4.3% | 115.0 |
| drawn | 3 | 8.33 | 16.67 | 25.00 | 24/574 | 4.2% | 114.8 |

### Zoom (5 s, 0.25x to 2.0x)

| Renderer | Run | p50 (ms) | p99 (ms) | max (ms) | Dropped/frames | Dropped % | fps |
|---|---|---|---|---|---|---|---|
| layers | 1 | 8.33 | 12.50 | 12.50 | 7/583 | 1.2% | 116.4 |
| layers | 2 | 8.33 | 12.50 | 16.67 | 5/587 | 0.9% | 117.2 |
| layers | 3 | 8.33 | 12.50 | 12.50 | 4/582 | 0.7% | 116.3 |
| drawn | 1 | 16.62 | 32.72 | 45.00 | 196/351 | 55.8% | 70.1 |
| drawn | 2 | 16.24 | 26.40 | 31.18 | 192/361 | 53.2% | 72.1 |
| drawn | 3 | 15.88 | 26.32 | 29.32 | 193/360 | 53.6% | 72.0 |

### Node drag (2 s)

| Renderer | Run | p50 (ms) | p99 (ms) | max (ms) | Dropped/frames | Dropped % | fps |
|---|---|---|---|---|---|---|---|
| layers | 1 | 8.33 | 8.33 | 12.50 | 1/240 | 0.4% | 119.8 |
| layers | 2 | 8.33 | 8.33 | 12.50 | 1/240 | 0.4% | 119.8 |
| layers | 3 | 8.33 | 8.33 | 8.33 | 0/240 | 0.0% | 120.0 |
| drawn | 1 | 8.33 | 8.33 | 8.33 | 0/240 | 0.0% | 120.0 |
| drawn | 2 | 8.33 | 8.33 | 8.33 | 0/240 | 0.0% | 120.0 |
| drawn | 3 | 8.33 | 8.33 | 8.33 | 0/240 | 0.0% | 120.0 |

### Hit-test (10 000 seeded points, fit viewport)

| Renderer | Run | p50 (ms) | p99 (ms) | max (ms) | Hits node/edge/port/miss |
|---|---|---|---|---|---|
| layers | 1 | 0.0003 | 0.0544 | 4.074 | 1883/2178/152/5787 |
| layers | 2 | 0.0003 | 0.0532 | 3.857 | 1883/2178/152/5787 |
| layers | 3 | 0.0003 | 0.0537 | 4.265 | 1883/2178/152/5787 |
| drawn | 1 | 0.0008 | 0.0488 | 0.634 | 1883/2178/152/5787 |
| drawn | 2 | 0.0007 | 0.0485 | 0.634 | 1883/2178/152/5787 |
| drawn | 3 | 0.0008 | 0.0483 | 0.628 | 1883/2178/152/5787 |

### Summary (median of three runs)

| Metric | Target | layers (A) | drawn (B) |
|---|---|---|---|
| First paint, 100 nodes | < 100 ms | 47.9 ms PASS | 76.0 ms PASS |
| Pan dropped frames | <= 1% | 1.9% FAIL | 4.3% FAIL |
| Zoom dropped frames | <= 1% | 0.9% PASS | 53.6% FAIL |
| Node drag dropped frames | <= 1% (informational) | 0.4% PASS | 0.0% PASS |
| Hit-test p99 | < 1 ms | 0.054 ms PASS | 0.049 ms PASS |

Informational, median: layers first paint 500 74.8 ms, memory 64.2 MB, hit-test max 4.07 ms; drawn first paint 500 41.3 ms, memory 74.0 MB, hit-test max 0.63 ms.
Observations across the runs:

- Node drag is at 120 Hz for both (A: 0–1 dropped frames of 240; B: none).
- B's zoom is consistent across runs (53.2–55.8% dropped, 70–72 fps), so it is not noise. Its p50 frame is about 16 ms, i.e. the whole phase ran at roughly 60 Hz cadence.
- A's pan varies run to run (1.0%, 1.9%, 2.3%); B's pan is 4.2–6.2%. Neither reaches 1% except A's best run at exactly the bar.
- Hit-test p99 is about 0.05 ms for both, 20x under target, and the node/edge/port/miss tally is identical, so both classify the same points the same way.
- Memory is stable per renderer (A 64.2–65.3 MB, B 72.6–76.0 MB).

Reading the summary: A passes four of five rows, with pan at 1.9% against the 1% bar. B passes first paint, drag and hit-test and fails pan and zoom. The 100-node first-paint figure is noisy for B (56–89 ms across runs) while B's 500-node first paint is a stable 41.3 ms, so B's 100-node number is dominated by one-time set-up of the first drawn scene, not by drawing cost.

## 4. Qualitative comparison

Facts in this section come from the implementers' ad-hoc measurements and code reading, not from the harness.

| Aspect | A: `CALayer` per node (`LayerTreeRenderer`) | B: single drawn layer (`DrawnLayerRenderer`) |
|---|---|---|
| Rendering model | 5,099 layers with per-edge `CAShapeLayer`s (4,300 with one merged edge layer). Merged edges lost on pan and zoom because the render server re-renders one huge path, so per-edge ships. Pan and zoom are a container transform. | One layer. On macOS 27 Catalyst `draw(_:)` only records a Core Graphics display list; rasterisation happens later in the main-thread commit and cost 25–140 ms per frame synchronously (pan at 100% about 14 fps). Breakdown at 100%: grid about 4 ms, 28 nodes about 13 ms, about 290 visible edges 54–80 ms. `layer.drawsAsynchronously = true` moves rasterisation out of process and is the shipped default. |
| Invalidation | Per-node: moving a node touches its layers and its edges' paths. Text `contentsScale` is re-rasterised 150 ms after zoom settles, visible nodes first, 24 per frame (rescaling all 500 at once cost 30–65 ms). | Whole-layer redraw over the visible rect, with cached edge paths. Hybrid pan (translate the layer, redraw on pan end) was worse: 17.5% dropped at fit. Level-of-detail greeking was needed (names below 6 device px drawn as bars, grid skipped below 8 pt pitch); without it pan-at-fit dropped 23%. |
| Live-run animation (§11.8) | `lineDashPhase` `CABasicAnimation` on one edge layer, compositor-only, no main-thread cost. | Would redraw the animated edge's bounds every frame. Realistic only with an overlay layer, i.e. a hybrid. |
| VoiceOver (§11.12) | Each node and port is a `UIAccessibilityElement` built lazily from geometry. | Needs custom elements rebuilt on every pan and zoom. |
| Zoom text sharpness | Sharp after a 150 ms settle delay; transiently scaled text during the gesture. | Redrawn at the current scale every frame, so always sharp. Bitmap-cached nodes vs vectors (async): pan-at-fit 0% vs 5% dropped, zoom 24–25% vs 11–13%; vectors shipped. |
| Shadows / effects | `shouldRasterize` gave no gain; `shadowPath` shadows and the dot grid were within noise. | Shadows at pan-fit: none 2.3%, pre-rasterised image 5.6%, vector `setShadow` 100% dropped. |
| Hit-test | Spatial index p99 0.035–0.05 ms vs `CALayer.hitTest` p99 0.75 ms (per-edge) / 0.29 ms (merged). The spatial index ships. | Spatial index (same `CanvasSpatialIndex`). |
| Memory | Median 64.2 MB for 500 nodes. | Median 74.0 MB. |
| Code size | About 1,285 lines. | About 1,537 lines. |
| Risk | Layer count (5,099) and edge layers scale with the graph; text re-rasterisation needs scheduling. Level-of-detail was noted as a further win but not implemented. | Depends on a platform behaviour (`drawsAsynchronously` offloading rasterisation) that may change between macOS releases; the implementer could not independently confirm async-drawn frames reach the screen at 120 Hz. The harness is that confirmation, and it says they do not during zoom: display-link intervals sat at about 16 ms, the display falling to about 72 fps. |

## 5. Conclusion

The numbers favour option A. It stays within about one dropped frame in a hundred in zoom, has isolated single-vsync slips in pan, and passes hit-test and first paint with margin. Option B fails zoom outright (median 53.6% dropped, about 72 fps) and pan by a wider margin, even after async drawing, vector nodes and level-of-detail. A's ceiling is higher because the compositor moves the layer tree, where B must re-rasterise every frame. A also carries live-run animation and VoiceOver without a hybrid, is smaller, and uses less memory. The formal decision is recorded in ADR 0015; this note is the evidence.

### Follow-ups for the real component

- **Level-of-detail below about 35% zoom** (hide text), which the layers implementer identified as a further win but did not implement. Try it against the 1.9% pan number.
- **Pre-warm edge hit paths** to remove the about 4 ms first hit: the layers hit-test max is 3.9–4.3 ms while p99 is 0.054 ms, so the cost is one-off, most likely lazy path construction on first edge test. B's max is 0.63 ms.
- **The 80 Hz stepping question.** Establish whether ProMotion stepping to 80 Hz during zoom is caused by load, by power state, or by the display's own heuristics, and whether the dropped-frame threshold should be 1.5x the actual display interval rather than the 120 Hz budget.
- **Re-measure on a 60 Hz external display** and on an idle versus loaded machine, since every number here is one M2 Pro built-in display.
- Investigate the pan slips (single 12.5–16.7 ms frames, max 25–34 ms) for what runs on the main thread at those moments.

## 6. How to reproduce

Automated three-run measurement of both renderers (Release, default out dir `docs/research/canvas-perf`):

```
scripts/perf-canvas.sh --renderer both --runs 3 --configuration Release
```

Keep the app window frontmost on the built-in 120 Hz display and the Mac idle while it runs. Add `--no-build` to reuse the existing build. Interactive mode launches the app once with the canvas prototype picker so you can pan and zoom by hand:

```
scripts/perf-canvas.sh --interactive --renderer layers   # or drawn
```

The raw reports are `docs/research/canvas-perf/{layers,drawn}-run{1,2,3}.json`. The schema is `CanvasPerfReport.swift`.
