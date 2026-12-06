# Docs

The written source of truth for what Sereno is, why it is built this way and what is being built next. Code follows
these documents, not the reverse: if code and a document disagree, say so and ask before changing either. Nothing
here is generated, so keep edits small and keep links valid. Repo-wide rules: see the root `CLAUDE.md`.

## Layering

Each question has one owner file; other files link to it instead of restating it.

- `PRD.md` says what and why (product, constraints, architecture §5). Deviating from it needs the owner's approval.
- `adr/` records architecture decisions the PRD does not make. `DECISIONS.md` records product and UI rules.
- `DESIGN.md` is the UI spec; it wins over the Phase 0 mockups in `mockups/`.
- `PLAN.md` says what is built, in which slice, by whom, and what is still open.
- `guides/` are step-by-step how-tos for a person using the app (`google-oauth.md`, `approvals-setup.md`,
  `run-command.md`): what to do, in plain words.
  The why stays in the ADR they cite and the look in `DESIGN.md`. Screenshots live in `guides/images/<guide>/` and
  follow that folder's README.
  ADR 0043 bundles this folder as the app's Docs section: every `.md` here is a page users see. The authoring
  rules (front matter, links, images, examples) are in `Packages/DocsKit/CLAUDE.md`; DocsKit's tests fail on a
  page that breaks them.
- The root `CHANGELOG.md` says what shipped. `README.md` and `CONTRIBUTING.md` serve people, not agents.

## Map

| Path | Answers | Notes |
|---|---|---|
| `PRD.md` | What does Sereno do? Platform limits (§3), architecture (§5), actions (§7), data (§9) | §0 to §19 |
| `DESIGN.md` | Look and behavior: tokens §2, canvas §5, keys §7, inspector §8, components §12 | |
| `DECISIONS.md` | Which UI rule is `D-NN`, and is it accepted? | One row per rule |
| `PLAN.md` | Current slice, working rules, task tables, open items | Start here for status |
| `TEMPLATE.md` | Pointer only: the template reference moved to `guides/templates.md` | Moved |
| `guides/` | How do I set something up end to end (a Google sign-in, approval channels)? | User-facing how-tos, one per topic |
| `adr/` | Why this graph, concurrency, secrets, webhook, runtime, host services? | Index: `adr/README.md` |
| `research/` | What was measured or verified (HomeKit on Catalyst, canvas perf)? | Dated records |
| `brand/` | Logo and icon sources (SVG, HTML renders) | No decisions live here |

## Invariants

- ADR files are `NNNN-kebab-title.md`, numbers never reused, never deleted. A changed decision gets a new ADR and the
  old one becomes `Superseded by NNNN`. Small corrections to an accepted ADR are dated notes in place (see the
  `2026-10-29` note in ADR 0028 §3).
- `DECISIONS.md` rows are never deleted. To change one: edit the DESIGN section, add a row, mark the old row
  `Superseded by D-NN`. Status is `Proposed` until the owner accepts it.
- Research files are dated records of what was true that day; add a new file rather than rewriting an old one.
- Claims about code must name a path or symbol that exists. Check with `grep` before writing one.
- Secrets never appear in any document: no credential values, webhook secrets or Team IDs (SECURITY.md).
- The Flow and dashboard formats are a public contract an assistant writes against (ADR 0036, D-127): a change to
  the document shape, a config field, a capability slug, a template filter, a dashboard field or visualization
  option, or the panel SQL allowlist updates `.claude/skills/sereno-flows/references/` (and `guides/templates.md`, which
  `references/templates.md` copies) in the same change.
- Keep lines at 120 columns, headings in sentence case, no marketing tone in specs.

## How to extend

**How a change flows.** PRD section (or the owner's request) leads to an ADR (architecture) or a `D-NN` row (UI),
then a task row in `PLAN.md`, then code and tests, then an entry in `CHANGELOG.md`. Update DESIGN when a `D-NN` changes
a rule. Record merged work and 'Open items surfaced in slice N' in `PLAN.md`.

**Add an ADR.** Copy `adr/0000-template.md` to the next free number (`adr/NNNN-kebab-title.md`), fill Context,
Decision, Consequences, Alternatives and Related (150 to 400 words, link instead of restating), set Status and Date,
and add a row to the index table in `adr/README.md`. Cite it from code comments and the guide that depends on it.

**Add a decision row.** Append `| D-NN | date | decision | spec | mockup | phase 1 | status |` to the table in
`DECISIONS.md` with the next number (the last is D-178; D-149 to D-156 are reserved by the onboarding plan's
tours; D-171 to D-178 are Docs, ADR 0043).
State the rule in the DESIGN section it names in the same change. Use `Proposed` unless the owner already approved
it.

**Add a PLAN row.** Put a task in the current slice table with its files, owner model and status
(☐ todo, ◐ in progress, ☑ done, ⊘ cut, ⏸ waiting on the owner). Files listed are exclusive to that task.

## Testing / running

Documents have no build. Before committing a docs change:

```sh
awk 'length > 120 {print FILENAME": "FNR}' docs/*.md docs/adr/*.md docs/guides/*.md
```

Check each ADR path you cite exists with `ls docs/adr`. Commits use Conventional Commits: `docs:` for prose,
`design:` for DESIGN and mockup changes (CONTRIBUTING.md).

## Gotchas

- `PLAN.md` is long and dated; read "Working rules", the latest slice table and its "Open items", not the whole file.
- Slice numbers and ADR numbers are unrelated; D-NN rules are separate from both.
- The mockups in `mockups/` are Phase 0 evidence, not a spec. Where they differ from `DESIGN.md`, DESIGN wins.
- ADR 0015 names `docs/research/2026-09-30-canvas-rendering-prototype.md` and `docs/research/canvas-perf/`; the raw
  reports there still include the deleted `drawn` renderer.
- Status words in `DECISIONS.md` (`Proposed`, `Accepted`) mean owner approval, not "implemented"; check PLAN for that.

## Agent guides

Every `CLAUDE.md` in the repo, for lazy loading: read the root map, then only the guide of the directory you work
in. A new guide is added to this list and to its parent's "Sub-maps" in the same change. Directories without one are
covered by their parent's guide (or, for `Fixtures/` and `docs/adr/`, by their README).

| Guide | Covers |
|---|---|
| `CLAUDE.md` (root; `AGENTS.md` is a symlink to it) | Repository map, layering, invariants, build commands |
| `App/CLAUDE.md` | Catalyst host, macOSBridge, signing, launch rules |
| `Packages/FlowEngine/CLAUDE.md` | Model, templates, scheduler, runner, dashboard model |
| `Packages/FlowFormat/CLAUDE.md` | Flow / dashboard / backup documents, validator, `sereno-validate` |
| `Packages/DocsKit/CLAUDE.md` | Docs pages: front matter, block model, links, search; authoring rules for `guides/` |
| `Packages/FlowStore/CLAUDE.md` | SQLite, migrations, user tables, filters and local days |
| `Packages/DeviceKit/CLAUDE.md` | Device model, capabilities, HomeKit mapping, simulator |
| `Packages/FlowServices/CLAUDE.md` | Runtime, HTTP, webhook, notify, secrets, device log |
| `Packages/FlowUI/CLAUDE.md` | Package-wide UI rules; its Sub-maps list the five below and the canvas |
| `Packages/FlowUI/Sources/FlowUI/Canvas/CLAUDE.md` | UIKit canvas |
| `Packages/FlowUI/Sources/FlowUI/Controls/CLAUDE.md` | Shared controls, `SectionGrid`, filters, device fields, date-time picker |
| `Packages/FlowUI/Sources/FlowUI/Dashboards/CLAUDE.md` | Dashboards section |
| `Packages/FlowUI/Sources/FlowUI/Data/CLAUDE.md` | Data section |
| `Packages/FlowUI/Sources/FlowUI/Devices/CLAUDE.md` | Devices section and device page |
| `Packages/FlowUI/Sources/FlowUI/Inspector/CLAUDE.md` | Inspector forms |
| `docs/CLAUDE.md` | This file |
| `scripts/CLAUDE.md` | Repo tooling |

## Read next

`PLAN.md` "Working rules" and the newest slice; `adr/README.md`; `DECISIONS.md` header; `DESIGN.md` §13 (deviations
from the PRD); `CONTRIBUTING.md` (commit types).
