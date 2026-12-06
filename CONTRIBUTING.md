# Contributing to Sereno

Sereno is in Phase 1: a native Swift codebase (Catalyst + SwiftUI), built as
six local Swift packages (FlowEngine, FlowFormat, FlowStore, DeviceKit,
FlowServices, FlowUI) plus an Xcode app project. See `docs/PRD.md` §5 and
`docs/PLAN.md` for the architecture and current slice.

## How changes land

1. Fork the repository and branch from `main`: `feat/<slug>`, `fix/<slug>`, `docs/<slug>` (see
   [Branch naming](#branch-naming)).
2. Open a pull request against `main`. Fill in `.github/PULL_REQUEST_TEMPLATE.md`; its checklist is below.
3. CI must pass (packages, app build, lint) and the PR title must be a Conventional Commit, e.g.
   `fix(engine): keep cron day-of-week in local time` (checked by `.github/workflows/pr-title.yml`).
   Workflows on a PR from a fork start once the maintainer approves the run.
4. The maintainer reviews every PR (`.github/CODEOWNERS`); an approval is required, a new push dismisses it, and
   every review conversation must be resolved before merge.
5. The PR is squash-merged, so its title becomes the commit on `main`.

The action vocabulary is fixed (ADR 0005, amended by ADR 0040 and ADR 0042): a PR that adds an action or trigger
type, or a plugin or scripting mechanism, will not be merged without an accepted ADR first. Open an issue to discuss
it, and extend behaviour through config fields and template filters instead where you can. Any other change not
covered by `docs/PRD.md` also needs an ADR first (see [Where decisions go](#where-decisions-go)).

Security problems go through private vulnerability reporting, never a public issue or PR (`SECURITY.md`).

## Prerequisites

- macOS 26 or newer, and Xcode 26 or newer (`scripts/bootstrap.sh` refuses older; the floor is in `docs/PLAN.md`
  "Phase 1 — slice 1"). CI builds and tests with Xcode 27.2 on GitHub's `xcode-27` runner, so that is the version
  a PR is checked against.
- [Homebrew](https://brew.sh).
- For the packages, lint and `scripts/build-app.sh --no-sign` (what CI runs): no Apple account at all.
- To run the app: an Apple ID in Xcode and an "Apple Development" signing identity. A free Personal Team runs it with
  `scripts/build-app.sh --without-homekit`. **HomeKit needs a paid Apple Developer Program membership**: Apple
  grants the HomeKit entitlement to a Mac Catalyst app only on a paid team (see README "Prerequisites").

Run `scripts/bootstrap.sh` once after cloning. It checks your Xcode version,
installs `swiftlint`/`swiftformat`/`xcodegen` via Homebrew if missing (asking
first; `--yes` skips the prompts), and writes `App/Local.xcconfig` (gitignored —
your own Team ID goes there, never committed) from the Team ID of your "Apple
Development" certificate and a bundle identifier prefix it asks for. If you have
no such certificate yet, the Team ID is written empty: fill it in by hand.
`App/Local.xcconfig.example` documents the two keys and where to find the values.

## Building the packages

Each package under `Packages/` builds and tests independently with plain
`swift build` / `swift test` — no Xcode project required:

```sh
(cd Packages/FlowEngine && swift test)
(cd Packages/FlowFormat && swift test)
(cd Packages/FlowStore && swift test)    # needs network on first resolve (GRDB)
(cd Packages/DeviceKit && swift test)
(cd Packages/FlowServices && swift test)
(cd Packages/FlowUI && swift test)
```

`FlowEngine` and `FlowFormat` are pure Swift with no UI and no HomeKit
dependency (PRD §5.1) — if a change to either needs Xcode to build, that's a
bug. CI (`.github/workflows/ci.yml`, job `packages`) runs the same six
`swift build` + `swift test --parallel` commands in a matrix. For FlowStore and FlowUI it also re-runs the
date-sensitive suites under two time zones, e.g.
`TZ=America/Chicago swift test --parallel --filter "UserTablesLocalDayTests|TableFilterMatcherTests"` and the same
with `TZ=Pacific/Auckland` (the full suite list is `DATE_SUITES` in the workflow).

### Coverage

The template parser (`Packages/FlowEngine/Sources/FlowEngine/Template/`), the cron parser
(`Packages/FlowEngine/Sources/FlowEngine/Schedule/CronExpression.swift`, `CronField.swift`, `CronError.swift`)
and Run Command's header and argument code (`Packages/FlowEngine/Sources/FlowEngine/Command/`) are gated at 100%
line coverage per file (ADR 0022 §7, ADR 0024, ADR 0042); CI runs the gate in the `packages (FlowEngine)` job. Run
it locally:

```sh
scripts/coverage-gate.sh --package Packages/FlowEngine --min 100 Sources/FlowEngine/Template \
  Sources/FlowEngine/Schedule/CronExpression.swift Sources/FlowEngine/Schedule/CronField.swift \
  Sources/FlowEngine/Schedule/CronError.swift Sources/FlowEngine/Command
# add --skip-test to reuse the coverage data from a previous run
```

It runs `swift test --enable-code-coverage` and prints one row per Swift file (lines covered / total,
percent); a file below `--min` is marked `FAIL` and the script exits 1. Find the uncovered lines with
`xcrun llvm-cov show -instr-profile=<bin>/codecov/default.profdata <bin>/<Pkg>PackageTests.xctest/Contents/MacOS/<Pkg>PackageTests <file>`
(`<bin>` is `swift build --show-bin-path`), then add a test; don't lower `--min`. A path with no Swift
files is also an error, so a typo can't pass silently.

## Building the app

The Xcode project is generated, not committed:

```sh
xcodegen generate --spec App/project.yml   # produces App/Sereno.xcodeproj (gitignored)
scripts/build-app.sh --no-sign             # unsigned Catalyst build, scheme Sereno
```

Drop `--no-sign` once `App/Local.xcconfig` has your Team ID, to run the app
locally with your own signing identity, or use `--without-homekit` with a free
Personal Team; HomeKit needs a paid team. The build output goes to
`App/DerivedData`, which a build creates.

## Lint

```sh
swiftformat .           # formats in place
swiftformat --lint .    # what CI runs: fails on any file that would change
swiftlint --strict      # must be clean; CI runs the same command
shellcheck scripts/*.sh
python3 scripts/lint-mockups.py
```

Both read the root `.swiftformat` / `.swiftlint.yml`. Don't loosen line
length, force-unwrap, or strictness rules in a PR that isn't specifically
about the lint configuration itself — open an issue first if a rule seems
wrong.

## Import rules (PRD §5.1, ADR 0016)

- Only `Packages/DeviceKit/Sources/HomeKitAdapter/` may `import HomeKit`.
- `Packages/FlowEngine` and `Packages/FlowFormat` are pure Swift: no
  UIKit/AppKit/SwiftUI/HomeKit/GRDB/Combine imports.
- Only `Packages/FlowUI` (and `App/`, the composition root) may import
  SwiftUI/UIKit/AppKit.
- Only `App/` may `import HomeKitAdapter`.
- No shelling out: no `Process(`/`NSTask` under `Packages/` or `App/` (PRD
  §5.4).

`scripts/check-imports.sh` enforces all of this; it runs in CI (job `lint`)
and you can run it locally before opening a PR:

```sh
scripts/check-imports.sh
```

## Branch naming

- Contributors: `feat/<slug>`, `fix/<slug>`, `docs/<slug>` (and `design/<slug>`
  for mockup/DESIGN.md-only changes).
- `p1/<task>` is the maintainer's internal workflow for the Phase 1 build (one
  branch per task in `docs/PLAN.md`); you will see it in the history, but don't
  use it for your own branches.

## Pull requests

Every PR uses `.github/PULL_REQUEST_TEMPLATE.md`, which mirrors this
checklist:

- [ ] `swift test` passes for every package touched
- [ ] `swiftformat .` and `swiftlint --strict` are clean
- [ ] `scripts/check-imports.sh` passes (no import-layering violations)
- [ ] No secrets, API keys, or raw HomeKit device IDs in fixtures, logs, or
      screenshots
- [ ] An ADR was added under `docs/adr/` for any non-trivial architecture
      decision
- [ ] A `docs/DECISIONS.md` row was added for any UI/UX decision that
      deviates from `docs/DESIGN.md`
- [ ] A change to the Flow document, a config field, a capability slug or a
      template filter updates `.claude/skills/sereno-flows/references/`
      (ADR 0036; see "Where decisions go")
- [ ] Commits follow Conventional Commits (below)

## Component issues and `good first issue`

`docs/DESIGN.md` §12 lists every Phase 1 UI component as a table row.
`scripts/seed-component-issues.sh` turns that table into one GitHub issue per
component (`component`, `phase:1`, and a `pkg:*` label per row; `good first
issue` for ★ rows, `canvas` for rows 1–8). If you want a self-contained,
SwiftUI-only task with no canvas or HomeKit dependency, filter issues by
`good first issue`. See `.github/ISSUE_TEMPLATE/component.yml` if you need to
open a follow-up issue for a component that needs re-scoping.

## Where decisions go

- **ADR** (`docs/adr/`) — a non-trivial architecture decision: anything that
  isn't already locked in `docs/PRD.md` §1 and would be expensive to reverse
  (package boundaries, concurrency model, storage engine, protocol shapes).
  Start at `docs/adr/README.md` for the process and index. If a decision
  changes an existing ADR, add a new ADR that supersedes it — don't rewrite
  history.
- **`docs/DECISIONS.md`** — a UI/UX decision that deviates from
  `docs/DESIGN.md` (a dated row, not a full ADR). `docs/DESIGN.md` §13
  summarizes the deviations from the PRD in the same spirit.
- **The Flow and dashboard formats are a public contract** (ADR 0036,
  D-127): the Claude skill in `.claude/skills/sereno-flows/` writes
  `sereno.flow` and `sereno.dashboard` documents from its `references/`. A
  change to the document shape, a config field, a capability slug, a template
  filter, a dashboard field or the panel SQL allowlist updates those
  references (and `docs/guides/templates.md`, which `references/templates.md` copies)
  in the same pull request; `SkillExamplesTests` in FlowFormat keeps the
  examples valid and the two dashboard examples equal to the app's exports.

## Swift 6 strict concurrency

The project targets Swift 6 with strict concurrency (language mode `.v6` in
every package manifest) and Swift Testing (not XCTest) for tests. New code
should not introduce concurrency-checking suppressions without discussion:
`@unchecked Sendable` is not acceptable without a comment citing the ADR that
justifies it, and that ADR must exist first.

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

## Code of Conduct

Participation in this project is governed by `CODE_OF_CONDUCT.md`.
