# 0004. First-class step-reference autocomplete from real run data

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D4, §11.6, §11.7

## Context

The node-graph automation "reference previous steps" UX is called out as a must-have. §11.7 specifies that typing `{{` in any template field opens a fuzzy-searchable popover of upstream slugs and fields, populated from the most recent real event data (falling back to the declared output shape when no run exists). §11.6 complements this with a "Sample event" panel in the inspector whose paths can be copied directly into a field.

## Decision

Reference autocomplete is a first-class UI feature, not an afterthought: it is populated from real data captured on the last test run (not only from static per-action schemas), with arrow-key navigation, `.` to drill in, and Enter to insert `{{ slug.path }}`. Invalid/unknown references render amber; references to non-executed branches render grey with a tooltip.

## Consequences

### Positive
- Ports the node-graph automation UX explicitly identified as a must-have.
- Grounding suggestions in real sample values (not just types) lets users build correct templates without trial-and-error runs, directly addressing the "no debugging" gap in Shortcuts/Home (§2.1).
- Inline pill rendering with resolved sample values on hover (§11.6) gives immediate feedback while editing.

### Negative / risks
- Requires FlowEngine to persist and expose "last known event shape" per action even before a Flow has fully run, and keep it current as the Flow is edited — a coupling between the run/test-run subsystem and the inspector UI.
- Correctness of suggestions is only as good as the last test run; a stale run can suggest fields that no longer exist.

## Alternatives considered

- **Schema-only autocomplete** (declared output shape, no real values) — used only as the documented fallback when no run exists yet, not the primary design.
- **No autocomplete** — rejected outright; it would reproduce the exact deficiency in Shortcuts/Home (no fluid, provable data referencing) that APP_NAME exists to fix (§2.1).

## Related

- 0003 (template syntax this feature completes)
- 0005 (per-action declared output shapes used as the fallback source)
