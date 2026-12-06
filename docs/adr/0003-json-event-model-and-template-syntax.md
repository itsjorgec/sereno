# 0003. JSON events between actions, addressed by a small `{{ }}` template language

- Status: Accepted
- Date: 2026-09-19
- Deciders: Jorge (author)
- PRD: §1 D3, §6, §6.1, §8

## Context

§2.1 identifies Apple Home/Shortcuts as shallow in part because they have "no data transforms." §6 defines Flow/Action/Event/Run; §6.1 defines the template context every downstream action receives (every upstream slug's output event, `trigger`, `flow`, `now`, `credentials`, `env`). §8 specifies the template language as deliberately tiny: a hand-written lexer/parser, `{{ }}` delimiters, path expressions, literals, a fixed operator set, and a fixed filter set — explicitly no third-party Liquid engine and no JS.

## Decision

Actions communicate via immutable JSON events. A downstream action addresses any upstream action's output by its (renamable) slug using `{{ step_slug.field.path }}` template syntax. The language ships with a minimal, fixed filter set (defaults, formatting, list ops) and no general-purpose scripting.

## Consequences

### Positive
- Directly reuses the proven mental model of JSON events and template references, closing the exact gap §2.1 identifies.
- Renamable slugs plus the full upstream event chain give power-user flexibility without needing a general-purpose language.
- A small, hand-written parser can reach 100% unit-test coverage (§16 Phase 1.2) and stays easy to read and contribute to (goal 5).

### Negative / risks
- No scripting means some transforms must be expressed through the filter pipeline (`map`, `filter`, `first`, `count`, etc.) rather than arbitrary code — more limited than a full language.
- Unknown slug/path resolves to `null` with only an edit-time warning, which can silently hide authoring mistakes until run time.
- Filter type mismatches surface only as a run-time `template_error`.

## Alternatives considered

- **Embedded scripting language (JS/Lua) for transforms** — explicitly rejected (§7.2 A4, §8) to keep the vocabulary small, auditable, and consistent with the fixed action set (ADR 0005).
- **Third-party template engine (Liquid)** — explicitly rejected in favor of a small hand-written implementation tailored to the event-chain addressing model.

## Related

- 0004 (autocomplete built on this same reference syntax)
- 0005 (the fixed action set that emits/consumes these events)
