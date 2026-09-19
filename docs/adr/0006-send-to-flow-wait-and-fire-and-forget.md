# 0006. Send to Flow: wait and fire-and-forget, with a call-depth limit

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D6, §7.2 A8

## Context

§7.2 A8 (Send to Flow) specifies two modes: `wait` (blocks for the target Flow's designated Return value — the action marked as the Flow's return, defaulting to the last completed action) and `fire_and_forget` (emits `{ "run_id" }` immediately). Loop safety is enforced with a max call depth of 8, a Flow cannot `wait`-call itself, and cycles are detected as a warning at save time and a hard stop at run time.

## Decision

Ship both `wait` and `fire_and_forget` modes for Send to Flow, bounded by a hard maximum call depth of 8, with self-wait forbidden and cycle detection at both save time (warning) and run time (hard stop).

Rationale not recorded in the scoping conversation.

Inferred: subflow composition (comparable to a Flow calling another Flow) is useful both synchronously — build a value and continue — and asynchronously — fan out or kick off background work — so both modes earn their place. The depth limit and self-wait prohibition exist specifically to bound recursive Flow calls at run time.

## Consequences

### Positive
- Enables Flow composition/reuse — a Flow can call another as a subroutine — without inventing a separate "subflow" concept.
- `fire_and_forget` supports fan-out patterns cleanly.
- The depth limit and cycle checks bound worst-case resource use and prevent runaway recursive runs.

### Negative / risks
- A fixed depth of 8 is an arbitrary ceiling that could surprise users composing deeply nested Flows.
- Save-time cycle detection is only a warning; an authored cycle only hard-stops at run time, a less friendly failure mode than blocking the save outright.

## Alternatives considered

- **Fire-and-forget only** — simpler, but loses the ability to build a value from a subflow and continue synchronously.
- **Unlimited call depth** — implicitly rejected by the stated depth limit, since it would remove the loop-safety guarantee that is the explicit point of this decision.

## Related

- 0005 (Send to Flow is one of the 11 fixed actions)
- 0003 (event/return-value addressing model it relies on)
