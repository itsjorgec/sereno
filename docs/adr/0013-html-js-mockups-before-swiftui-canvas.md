# 0013. Phase 0 HTML/JS mockups before any SwiftUI canvas code

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D13, §4

## Context

§4 specifies Phase 0 in full: four interactive HTML/CSS/vanilla-JS mockups (canvas editor, inspector with `{{` autocomplete, run/events drawer, Flows list/devices/settings), no build step, plus a `DESIGN.md` spec that becomes the source of truth for the SwiftUI build. Exit criteria require building a 10-step sample Flow without touching the mouse for configuration or the keyboard for layout, and every interaction in §11 demonstrated or explicitly cut. The TL;DR states the build order directly: "Phase 0 UI/UX deep-dive with HTML/JS mockups → Phase 1 MVP in Swift."

## Decision

Finalize the canvas UI/UX with cheap, throwaway, interactive HTML/JS mockups (§4) before writing any SwiftUI canvas implementation. The resulting `DESIGN.md` becomes the source of truth for the SwiftUI port.

## Consequences

### Positive
- "Nail the design cheaply first": HTML/CSS/JS iteration is far faster than iterating directly on a SwiftUI canvas that also has to meet the 500-node performance targets (§11.11).
- The exit criteria force every §11 interaction to be concretely demonstrated or consciously cut before expensive Swift work starts, reducing the risk of the SwiftUI build turning into a design exercise.
- `DESIGN.md` gives Phase 1 a single source of truth for tokens, node anatomy, interaction rules, and the keyboard map.

### Negative / risks
- The mockups are explicitly throwaway, so UI work is effectively done twice: once in HTML/JS, once ported to SwiftUI/UIKit per the CALayer-per-node approach in §11.11.
- Adds a full phase to the schedule before any product code ships.

## Alternatives considered

- **Prototype directly in SwiftUI/Xcode** — rejected; more expensive to iterate on, and risks conflating design exploration with the performance-sensitive canvas implementation (§11.11).
- **Static (non-interactive) mockups or wireframes only** — rejected; the exit criteria require demonstrating real interactions (mouse-free config, keyboard-free layout), which static mockups can't validate.

## Related

- §4 (source section)
- 0001 (the SwiftUI/Catalyst target these mockups are ultimately ported into)
