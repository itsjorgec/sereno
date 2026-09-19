# 0015. Canvas rendering strategy

- Status: Proposed
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §18 Q2, §11.11

## Context

§11.11 sets hard performance targets: 120 Hz-smooth pan/zoom with 500 nodes and 800 edges on an M-series Mac, hit-testing under 1 ms, and first paint of a 100-node Flow under 100 ms. It states the canvas is a `UIView` embedded via `UIViewRepresentable` (SwiftUI is used for inspector/sidebar/overlays only) and explicitly warns: "Do not render 500 nodes as SwiftUI views." Two rendering approaches are named: `CALayer`-per-node, or a Metal/Core Graphics-drawn layer for edges. §18 Q2 restates this as open, to be prototyped both ways in week 1 of Phase 1 against the perf fixture.

## Decision

Not yet decided. This ADR is a placeholder to be resolved by prototyping both approaches in week 1 of Phase 1 against the perf fixture Flow committed to the repo (§11.11), before the canvas is ported from the Phase 0 mockups (ADR 0013).

**Options under consideration** (from §18 Q2 and §11.11):
- **`CALayer`-per-node** — one Core Animation layer per node; likely simpler hit-testing and per-node animation (status badges, disabled states, live run animation per §11.8).
- **Single custom-drawn layer** (Metal or Core Graphics) — one layer drawing all nodes/edges directly; likely better raw throughput at high node counts but more custom hit-testing and invalidation logic.

**Criteria that will decide it** (measured against §11.11's targets):
- Sustained 120 Hz pan/zoom at 500 nodes / 800 edges.
- Hit-testing latency under 1 ms.
- First paint of a 100-node Flow under 100 ms.
- Cost/complexity of redrawing only dirty nodes and caching edge paths, as §11.11 requires.
- Fit with live run animation (edge flow, node spinners, §11.8) and accessibility requirements (VoiceOver labels on nodes/ports, §11.12).

## Consequences

None yet — the Phase 0 mockups (§4) are HTML/JS and don't constrain this choice; the SwiftUI canvas port (ADR 0013) depends on it.

## Alternatives considered

See Options above; this ADR exists to record the eventual choice, not to make it.

## Related

- 0013 (Phase 0 mockups this canvas is ported from)
- §11.11
