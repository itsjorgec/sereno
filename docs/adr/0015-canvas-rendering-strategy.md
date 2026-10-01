# 0015. Canvas rendering strategy

- Status: Accepted
- Date: 2026-09-19 (proposed); decided 2026-09-30
- Deciders: Jorge (author); orchestrator (Claude Fable 5.1) from the slice-2 prototypes
- PRD: §18 Q2, §11.11

## Context

§11.11 sets hard performance targets: 120 Hz-smooth pan/zoom with 500 nodes and 800 edges on an M-series Mac,
hit-testing under 1 ms, and first paint of a 100-node Flow under 100 ms. It states the canvas is a `UIView`
embedded via `UIViewRepresentable` (SwiftUI is used for inspector/sidebar/overlays only) and explicitly warns:
"Do not render 500 nodes as SwiftUI views." Two rendering approaches were named: `CALayer`-per-node, or a
single custom-drawn layer. §18 Q2 asked for both to be prototyped in week 1 of Phase 1 against the perf
fixture.

Both were built in Phase 1 slice 2 behind one `CanvasRenderer` protocol over one `CanvasScene`
(`Packages/FlowUI/Sources/FlowUI/Canvas/`) and measured by the same scripted harness
(`CanvasPerfDriver`, `scripts/perf-canvas.sh`) against `Fixtures/perf-500x800.flow.json`, three Release runs
each on an Apple M2 Pro with the built-in 120 Hz display. The numbers and the qualitative comparison are in
`docs/research/2026-09-30-canvas-rendering-prototype.md`; the raw reports in `docs/research/canvas-perf/`.

## Decision

**One `CALayer` per node, one `CAShapeLayer` per edge, pan/zoom by transforming a container layer** — the
`LayerTreeRenderer` prototype, which stays in the tree as the seed of DESIGN §12 components 1–3
(`CanvasView`, `NodeLayer`, `EdgeLayer`). The single custom-drawn-layer prototype is deleted.

Measured (median of three runs, 5 s phases at fit zoom, 1200×800 window):

| Target (PRD §11.11) | `CALayer` per node | Single drawn layer |
|---|---|---|
| Pan, 120 Hz-smooth (≤ 1% frames past 12.5 ms) | 113–115 fps, 1.0–2.3% dropped, p99 12.5–16.7 ms | 112–115 fps, 4.2–6.2% dropped |
| Zoom, 120 Hz-smooth | 116–117 fps, 0.7–1.2% dropped, p99 12.5 ms | **≈ 72 fps, 53–55% dropped**, p99 26–33 ms |
| Node drag | 120 fps, 0 dropped | 120 fps, 0 dropped |
| Hit-test p99 < 1 ms (10 000 points) | 0.054 ms | 0.049 ms |
| First paint, 100 nodes < 100 ms | 45–57 ms | 56–89 ms |
| First paint, 500 nodes | 74–87 ms | 41 ms |
| Resident memory, 500 nodes | +64 MB | +73–76 MB |

Why A over B:

- **Zoom is the discriminating case.** A per-frame Core Graphics redraw of ~380 visible nodes and ~800 edges
  cannot hold 120 Hz on this fixture: synchronously it costs 25–140 ms a frame (on macOS 27 Catalyst `draw(_:)`
  only records a display list; rasterisation lands in the main-thread commit), and even with
  `drawsAsynchronously` the display steps down to ~72 fps for the whole zoom. The layer tree hands zoom to the
  compositor and re-rasterises text after the gesture settles.
- **Pan is close on both** and A's residual 1–2% (single missed vsyncs, p99 16.7 ms) is addressable in the
  real component with level-of-detail below ~35% zoom; B needed greeking just to reach 4–6%.
- **Live-run animation** (DESIGN §4: a dashed edge moving at 20 pt/s, node spinners) is a `CABasicAnimation`
  on one layer under A — zero per-frame CPU. Under B it means redrawing the animated edge's bounds every frame,
  which the implementer could only make affordable by adding overlay layers, i.e. becoming A.
- **Invalidation** under A is "set one layer's frame, re-path its incident edges"; under B every dirty rect
  must account for shadows, port labels and cache invalidation, and the performance depends on knowledge
  (display-list recording vs rasterisation, batched vs per-edge strokes) invisible in the code's shape.
- **VoiceOver** needs custom `UIAccessibilityElement`s either way; A already ships them.
- B's advantages — sharper text during the zoom gesture, 41 ms first paint at 500 nodes, ~5 000 fewer layers —
  do not outweigh failing the zoom target.

Rules the real component inherits from the prototype:

- Implicit `CATransaction` actions stay disabled on every mutation; the only animations are the explicit
  DESIGN §2.3 ones.
- Edges are one `CAShapeLayer` each, framed to their bounds (compositor culling), paths cached and rebuilt only
  when an endpoint moves; hit paths (14 pt stroke) built lazily and cached.
- Hit-testing uses `CanvasSpatialIndex` over current geometry (ports, then nodes, then edges), never
  `CALayer.hitTest` (15× slower and ambiguous on port labels).
- Text `contentsScale` = screen scale × zoom, re-applied ≥ 150 ms after the last zoom change, visible nodes
  first, in chunks of ~24 per frame.

## Consequences

### Positive
- Every §11.11 target is met or within 1–2% on the fixture, with the simplest invalidation model.
- Compositor-driven animation, selection and hover cost nothing per frame.

### Negative / risks
- ~5 100 layers for the perf fixture and +64 MB resident (text backing stores at 2×). Level-of-detail (no text
  layers below ~35% zoom) and dropping port labels for unconnected ports are the mitigations if real Flows
  approach the fixture's size; a typical Flow is 10–40 nodes.
- Text is briefly soft during a zoom gesture until the re-rasterise pass runs.
- The pan verdict is marginal (1.0–2.3% vs ≤ 1%). Jorge accepted the decision on that basis on 2026-09-30
  (checkpoint (c)) rather than (b) holding the ADR to add level-of-detail to the prototype first, or (c)
  relaxing §11.11 to ≤ 2% at fit zoom. Binding follow-up for the real component (slice 6, DESIGN §12
  components 1–3): implement level-of-detail below ~35% zoom (no text layers, no port labels), re-run
  `scripts/perf-canvas.sh --runs 3` on the same machine, and record the new pan number in
  `docs/research/`. If it still misses 1%, reopen this ADR with option (c) as the fallback.

### Follow-up outcome (2026-10-01, slice 6)

Level-of-detail landed in task 6.2 (no text, no port labels, no shadows below 35% zoom; text layers attached
lazily): resident memory for the fixture fell from +64 MB to +12 MB and first paint of 500 nodes from 74–87 ms
to 25–33 ms. The pan re-measure was run four times on the same M2 Pro: the 6.2 agent measured 0.0–0.2% of pan
frames over the 8.33 ms budget; the orchestrator measured 1.6–3.9% in three later sessions (nine runs,
`docs/research/canvas-perf/final-run*.json` are the quiet-machine set at load ≈ 1.5, with `mediaanalysisd`
stopped). The agent's figure could not be reproduced and is not relied on. In every orchestrator run almost all
over-budget frames land at exactly 12.5 ms — one 80 Hz slot on this ProMotion display — and frames over
16.67 ms (a visibly missed frame) are 0–3 per ≈570 (≤ 0.5%). Jorge panned the 500-node fixture by hand
(2026-10-01): "zooming in/out is smooth … dragging around the canvas the FPS appears to drop but honestly it's
acceptable given how much there is."

**Decision (option (a), Jorge 2026-10-01):** PRD §11.11's "120 Hz-smooth" is measured as *visible drops* —
frames over 16.67 ms — at ≤ 1% during pan and zoom of the 500×800 fixture at fit zoom (measured 0.2–0.5%);
frames over the 8.33 ms budget are reported as an informational figure with a 5% ceiling (measured
1.6–3.9%). Option (b), a merged edge layer below the LOD zoom, stays available if dogfooding finds pan
unpleasant on real Flows. Zoom, hit-test (p99 0.05 ms) and first paint (100 nodes 42–94 ms, under 100 ms in
all but one cold run) pass as originally defined.

## Alternatives considered

- **Single custom-drawn layer (Core Graphics), redrawn per frame** — rejected on the zoom measurement above;
  prototype deleted, its findings recorded in the research note.
- **Hybrid: drawn layer translated during pan, redrawn on pan end** — measured by the B implementer, worse than
  per-frame redraw (17.5% dropped at fit) because the overscanned layer is 2.3× the pixels.
- **Metal** — not prototyped: the fixture is far below the point where a compositor-driven layer tree runs out,
  and Metal would forfeit `CATextLayer`, `CAShapeLayer` animation and accessibility for free.
- **SwiftUI views per node** — excluded by PRD §11.11.

## Related

- 0013 (Phase 0 mockups the canvas is ported from), 0016 (FlowUI is the only package that may import UIKit)
- `docs/research/2026-09-30-canvas-rendering-prototype.md`, `docs/research/canvas-perf/*.json`
- DESIGN §3–§5, §12 components 1–3
