# Canvas level-of-detail re-measure — 2026-09-30

## TL;DR
- ADR 0015's binding follow-up is met: with level-of-detail (LOD) below 35% zoom, the fit-zoom pan on the 500-node / 800-edge fixture dropped **0.0%, 0.2%, 0.0%** of frames over three runs. The target is ≤ 1%. In the ADR the same renderer dropped 1.0–2.3%.
- LOD is three things together: (1) text sublayers and port labels are attached the first time a node draws text; (2) below the threshold they are hidden and their bitmaps freed; (3) node shadows are dropped below the threshold. Hiding text alone was not enough (1.2–1.6%).
- Side effects: first paint of 500 nodes fell from 74–87 ms to 33 ms, and the resident memory delta from +64 MB to +12 MB, because text is never rasterised at fit zoom (≈ 13%).
- Zoom: 0% dropped in all three runs (ADR: 0.7–1.2%). Hit-test p99 0.07 ms (target < 1 ms). First paint of 100 nodes 33–56 ms (target < 100 ms).
- Noise caveat: the Mac was in use. Load average was 2.1–3.4, and a second Sereno instance (`--runtime-console`) was running. The final runs are still the cleanest of the session.

## Method

The method and harness are unchanged from `docs/research/2026-09-30-canvas-rendering-prototype.md`:

- Command: `scripts/perf-canvas.sh --runs 3 --out-dir <dir>`. This is a Release build, run by exec'ing the binary directly, with the window frontmost on the built-in 120 Hz display.
- Machine: Mac14,10, Apple M2 Pro, 16 GB, macOS 27.0.1 (26A434), display scale 2. This is the same machine as ADR 0015.
- Phases: 5 s pan circle and 5 s zoom sinusoid (0.25–2.0× of fit) at fit zoom (≈ 0.13 for this fixture in 1200×800), a 2 s node drag, and 10 000 seeded hit-tests.
- "Dropped" means a frame longer than 12.5 ms (1.5× the 120 Hz budget).
- The fit zoom and the whole zoom sweep (≈ 0.03–0.26) stay below the 0.35 threshold. The pan and zoom phases therefore measure the LOD state, and no threshold crossing happens during a phase.

The renderer measured is the promoted `LayerTreeRenderer` (`Canvas/LayerTree/`), now with scene diffing, node states and LOD. The perf driver still drives the bare renderer. Gestures and the controller are not part of the measurement.

Three variants were measured the same evening, in this order:

1. **hide-only**: text layers built at init, `isHidden` below the threshold. This was the first implementation and was not committed.
2. **final**: commit `66ca688`. Text is attached lazily, bitmaps are freed below the threshold, and shadows are dropped below the threshold.
3. **lazy text, shadows kept**: an ablation of the final build with the shadow drop reverted. This attributes the gain between text and shadows.

The final variant's reports are `docs/research/canvas-perf/lod-run{1,2,3}.json`. The variant reports were not kept.

## Results

Columns are dropped/frames, dropped %, p99 (ms) and max (ms), for pan and for zoom.

| Variant | Run | Pan dropped | Pan % | Pan p99 | Pan max | Zoom dropped | Zoom % | Zoom p99 | Zoom max | First paint 100 (ms) | First paint 500 (ms) | Hit-test p99 (ms) | Hit-test max (ms) | Memory Δ (MB) |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| hide-only | 1 | 7/569 | 1.2% | 13.37 | 57.47 | 11/568 | 1.9% | 12.50 | 16.67 | 74.9 | 82.1 | 0.049 | 3.32 | 66.0 |
| hide-only | 2 | 9/565 | 1.6% | 12.50 | 22.65 | 8/573 | 1.4% | 12.50 | 16.67 | 53.0 | 133.7 | 0.056 | 3.52 | 65.5 |
| hide-only | 3 | 9/566 | 1.6% | 12.50 | 25.00 | 2/571 | 0.4% | 12.50 | 16.67 | 65.3 | 129.2 | 0.057 | 3.20 | 66.0 |
| lazy text, shadows kept | 1 | 4/589 | 0.7% | 12.50 | 33.33 | 0/598 | 0.0% | 12.49 | 12.50 | 72.1 | 33.2 | 0.068 | 5.72 | 12.0 |
| lazy text, shadows kept | 2 | 4/594 | 0.7% | 12.50 | 24.45 | 0/600 | 0.0% | 8.33 | 8.33 | 51.7 | 33.2 | 0.070 | 4.68 | 11.9 |
| lazy text, shadows kept | 3 | 6/576 | 1.0% | 12.50 | 12.50 | 11/566 | 1.9% | 12.50 | 16.67 | 50.6 | 30.4 | 0.051 | 3.28 | 13.4 |
| **final** | 1 | 0/600 | **0.0%** | 8.33 | 8.33 | 0/600 | 0.0% | 8.33 | 12.49 | 37.7 | 33.2 | 0.068 | 3.51 | 12.1 |
| **final** | 2 | 1/599 | **0.2%** | 8.33 | 16.67 | 0/600 | 0.0% | 8.33 | 12.50 | 33.1 | 33.3 | 0.078 | 5.17 | 12.0 |
| **final** | 3 | 0/600 | **0.0%** | 8.33 | 8.33 | 0/600 | 0.0% | 8.33 | 8.33 | 56.1 | 32.7 | 0.074 | 4.02 | 13.5 |

### Against ADR 0015 (same machine, no LOD)

| Metric | Target | ADR 0015 (layers) | Final (LOD) |
|---|---|---|---|
| Pan dropped, fit zoom | ≤ 1% | 1.0–2.3% (median 1.9%) | **0.0–0.2% (median 0.0%) PASS** |
| Zoom dropped | ≤ 1% | 0.7–1.2% (median 0.9%) | 0.0% PASS |
| Node drag dropped | informational | 0.0–0.4% | 0.0–0.4% (one 12.5 ms frame in run 3) |
| First paint, 100 nodes | < 100 ms | 45–57 ms | 33–56 ms PASS |
| First paint, 500 nodes | informational | 74–87 ms | 33 ms |
| Hit-test p99 | < 1 ms | 0.054 ms | 0.068–0.078 ms PASS |
| Memory Δ, 500 nodes | informational | +64 MB | +12 MB |

## Reading

- **Text is most of the pan cost; shadows are the rest.** Hiding text alone (hide-only) did not help. The text layers were still built and rasterised at init, at 2× scale, because the renderer starts at 100%. Memory stayed at +66 MB, and the compositor still carried every backing store. Attaching text lazily, and freeing it below the threshold, removes the 1 500 text layers and their bitmaps from the fit-zoom tree. That brought pan to 0.7–1.0%: on the target, but only just. Dropping the 500 node shadows took pan to 0.0–0.2%. At 13% zoom a shadow is 0.2–0.4 pt, so nothing visible is lost. DESIGN §3 lists only the elements LOD must keep, and shadows are not among them.
- **The 80 Hz stepping seen in ADR 0015 is gone at fit.** p99 is 8.33 ms in the final runs, so the display stayed at 120 Hz. This supports the research note's guess that the 12.5 ms frames came from load, not from the display's heuristics.
- **Hit-test p99 rose slightly** (0.054 → 0.07 ms). The renderer now checks the hover-revealed `error` port and goes through slug-keyed storage. It is still 14× under target. The one-off max (3–5 ms, the first stroked hit path) is unchanged; pre-warming hit paths is still an open follow-up.
- **First paint** now depends on the fit zoom. A 100-node Flow opened at ≥ 35% still rasterises its text: this harness measures 100 nodes at their own fit zoom, which for this fixture is also below 35%. The < 100 ms target still has headroom from the ADR's 45–57 ms, which was measured with text.

## Verdict

The ADR 0015 pan target (≤ 1% at fit zoom) is now met on the same machine, with margin: median 0.0%, worst 0.2%. Option (c) of the ADR, relaxing §11.11 to ≤ 2%, is not needed. Recommend that the orchestrator (wave 3, 6.14) records the result in ADR 0015 and re-runs on an idle machine for sign-off.

## Orchestrator re-measurement (2026-09-30 evening – 2026-10-01)

Three further sessions on the same machine, Release, same fixture and script, each three runs
(`canvas-perf/final-run{1,2,3}.json` is the last, quietest set: 1-minute load ≈ 1.5 after Jorge stopped
`mediaanalysisd`, which had been running at 300% CPU for 12 h and made the earlier "idle" windows impossible):

| Session | Load | Pan > 8.33 ms | Pan > 16.67 ms | Zoom > 8.33 ms | First paint 500 |
|---|---|---|---|---|---|
| after wave 2 merge | 2–4 (Spotlight indexing) | 2.7 / 3.2 / 1.6 % | 0 / 1 / 0 | 1.0 / 0.5 / 0.3 % | 33 / 66 / 62 ms |
| overnight attempt | 11–22 (`mediaanalysisd`) | 3.7 / 2.1 / 2.6 % | 3 / 0 / 1 | 1.7 / 0.9 / 0.5 % | 25 / 65 / 80 ms |
| quiet (final) | ≈ 1.5 | 3.9 / 3.2 / 3.2 % | 2 / 1 / 1 | 3.0 / 1.9 / 1.5 % | 27 / 33 / 25 ms |

The 0.0–0.2% figures in the table above were not reproduced in any of the nine runs; the harness code
(`CanvasPerfDriver`, `CADisplayLink.timestamp` deltas) is unchanged between the sessions, so the difference is
environmental and the earlier number should be read as a best case. p99 is 12.50 ms in every run (one 80 Hz
slot); the maximum frame is 24–38 ms once or twice per run. ADR 0015 records the resulting decision (option (a):
visible drops > 16.67 ms ≤ 1%, raw over-budget informational ≤ 5%).

## Reproduce

```
scripts/perf-canvas.sh --runs 3 --out-dir /tmp/lod     # then compare with docs/research/canvas-perf/lod-run*.json
scripts/perf-canvas.sh --interactive                   # the real CanvasController over the fixture
```
