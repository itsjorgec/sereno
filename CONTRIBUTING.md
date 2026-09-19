# Contributing to APP_NAME

APP_NAME is in Phase 0: an HTML/JS mockup and design-spec phase, not yet a
Swift codebase. See `docs/PRD.md` §4 and `docs/PLAN.md` for what that means
in practice.

## Phase 0: proposing changes

There is no code to send a pull request against yet for the product itself.
The highest-value contribution right now is feedback on the mockups and the
emerging `docs/DESIGN.md`.

Open a GitHub issue for:
- A usability problem in a mockup (`mockups/01-canvas.html` etc.) — say
  which mockup, which interaction, what you expected vs. what happened, and
  ideally a screenshot or screen recording.
- A gap against the PRD — an interaction in `docs/PRD.md` §11 that isn't
  demonstrated in any mockup, or a mockup that contradicts the PRD.
- A design proposal — reference the relevant PRD section, state the current
  behavior, the proposed behavior, and why it's better. Small, single-topic
  issues review faster than bundled ones.

Once Phase 1 starts, this section will be replaced with normal pull-request
guidance for `Packages/` and `App/`.

## Commit messages

[Conventional Commits](https://www.conventionalcommits.org/). Types used in
this repo:

| Type | For |
|------|-----|
| `feat` | a new capability (mockup interaction, action, Flow feature) |
| `fix` | a bug fix |
| `docs` | documentation-only changes (README, PRD, ADRs, etc.) |
| `design` | mockup and `DESIGN.md` changes that aren't a `feat`/`fix` (visual/interaction refinement) |
| `chore` | repo hygiene, tooling, dependency bumps |
| `ci` | CI configuration |
| `test` | tests only |
| `refactor` | restructuring without behavior change |

## Branch naming

- Phase 0: `p0/<task>` (e.g. `p0/mockup-canvas`, `p0/adr-0003`).
- Phase 1 and later: `feat/<slug>`, `fix/<slug>`, etc.

## Architecture Decision Records

Every non-trivial decision that isn't already locked in `docs/PRD.md` §1
gets an ADR. Start at `docs/adr/README.md` for the process and index. If a
decision changes an existing ADR, add a new ADR that supersedes it — don't
rewrite history.

## Engineering rules (apply from Phase 1 onward)

- `FlowEngine` and `FlowFormat` are pure Swift with no UI and no HomeKit
  dependency, and must build and pass tests with plain `swift test` — no
  Xcode project required (PRD §5.1). If a change to either package needs
  Xcode to build, that's a bug.
- The project targets Swift 6 with strict concurrency. New code should not
  introduce concurrency-checking suppressions without discussion.
- SwiftLint and SwiftFormat configuration ships with Phase 1 (package
  skeleton); until then there is no enforced style beyond `.editorconfig`.

## Code of Conduct

Participation in this project is governed by `CODE_OF_CONDUCT.md`.
