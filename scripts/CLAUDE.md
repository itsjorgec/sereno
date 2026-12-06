# Scripts

Repo tooling: setup, build, layering and coverage gates, perf and HomeKit harnesses, fixture generation, mockup
review, and GitHub label and issue seeding. Scripts orchestrate existing tools; they hold no product logic and
must never print or store secrets (a Team ID goes only into the gitignored `App/Local.xcconfig`). Everything is run
from the repo root. Commands here are plain; do not wrap them in `rtk` when documenting them. Repo rules: see the
root `CLAUDE.md`.

## Layering

- Scripts may call `swift`, `xcodebuild`, `xcodegen`, `gh`, `python3` and each other. They are not imported by code.
- `check-imports.sh` is the layering enforcer for Swift (ADR 0016, PRD §5.1); `coverage-gate.sh` enforces ADR 0022 §7.
  Both run in CI (`.github/workflows/ci.yml`), together with `bash -n` and `shellcheck` on `scripts/*.sh`.
- The Swift import rules themselves live inside `check-imports.sh`; change them there and in ADR 0016 together.

## Map

| Script | Purpose | Notes |
|---|---|---|
| `bootstrap.sh [--yes]` | Toolchain, Homebrew tools, `App/Local.xcconfig`, project | Idempotent |
| `build-app.sh` | `xcodegen` if stale, `xcodebuild` for Catalyst into `App/DerivedData` | CI: `--no-sign`; a signed build is Release unless `--debuggable` (Debug carries `get-task-allow`; the script fails on it otherwise); fails if the bundled `guides/` or `examples/` differ from the repository (ADR 0043 §2) |
| `check-imports.sh` | Five import and shell-out rules over `Packages/` and `App/` | Exit 1 lists `file:line` |

| `build-app.sh` | `xcodegen` if stale, `xcodebuild` for Catalyst into `App/DerivedData` | CI: `--no-sign` |
| `check-imports.sh` | Six import and shell-out rules over `Packages/` and `App/` (vi: `LocalAuthentication` only under `App/Sereno/`, ADR 0038) | Exit 1 lists `file:line` |
| `coverage-gate.sh` | Per-file line-coverage floor for a package | FlowEngine template and cron at 100% |
| `perf-canvas.sh` | PRD §11.11 canvas harness, JSON reports | See `Canvas/CLAUDE.md` |
| `homekit-probe.sh` | Signed build, launch read-only HomeKit console, tail log | Touches real HomeKit |
| `flow-fixtures.py` | `gen` perf fixtures, `check` `.flow.json` files | stdlib only |
| `lint-mockups.py` | Phase 0 mockup rules (`mockups/shared/BRIEF.md`) | Needs `node` |
| `screenshot-mockup.sh` | Headless PNG of a mockup | Chrome, Edge or Playwright |
| `seed-component-issues.sh` | One GitHub issue per DESIGN §12 row | Dry run unless `--apply` |
| `sync-labels.sh` | Sync `.github/labels.yml` to GitHub | Dry run unless `--apply` |

## Invariants

- `build-app.sh` unregisters its product from LaunchServices (`lsregister -u`) when the repo root is under
  `/.claude/worktrees/`, because duplicate registrations of the bundle id break the notification icon;
  `--register` skips this (use it only on main).
- `#!/usr/bin/env bash`, `set -euo pipefail`, executable bit set. Keep to what the macOS default bash runs.
- A header comment states purpose and usage; `--help`/`-h` prints usage. Unknown flags exit 2 with usage on
  stderr; failures print `error: ...` and exit non-zero.
- Scripts that talk to GitHub default to a dry run and need `--apply` to write; they are safe to re-run.
- Launching the app from a script must go through `open -n` (TCC; see `App/CLAUDE.md`), never exec the binary.
  `perf-canvas.sh` execs the binary directly; its `--perf-canvas` mode keeps the runtime off, so no HomeKit
  permission is involved.

## How to extend

**Add a script.** Create `scripts/<name>.sh` with the shebang, header comment (purpose, `Usage:` line, flags),
`set -euo pipefail`, a `usage()` and `die()`, and `chmod +x`. Resolve the repo root with
`repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"` as the others do. Then run
`bash -n scripts/<name>.sh && shellcheck scripts/<name>.sh`. If CI or a doc should call it, add the step to
`.github/workflows/ci.yml` and the row above. Python tools stay stdlib-only.

**Add an import rule.** Add a block to `check-imports.sh` that calls `report` per match, update its `--help` text,
ADR 0016 and the FlowServices/FlowUI guides, and test it by adding a violating import locally and expecting exit 1.

## Testing / running

```sh
scripts/check-imports.sh
shellcheck scripts/*.sh
for f in scripts/*.sh; do bash -n "$f"; done
python3 scripts/lint-mockups.py
scripts/coverage-gate.sh --package Packages/FlowEngine --min 100 Sources/FlowEngine/Template
python3 scripts/flow-fixtures.py check Fixtures/sample-flow.flow.json
scripts/sync-labels.sh            # dry run
```

Formatting and lint for Swift are not scripts: `swiftformat . --config .swiftformat` and `swiftlint --strict`.

## Gotchas

- `build-app.sh` regenerates the project only when `App/project.yml` is newer than the project; after adding a file
  under `App/`, run `xcodegen generate --spec App/project.yml` yourself.
- `perf-canvas.sh` accepts `--renderer drawn|both` but only the `layers` renderer exists (ADR 0015 deleted `drawn`).
- Perf numbers are valid only on an idle Mac with the window frontmost on the built-in 120 Hz display.
- `homekit-probe.sh` writes `/tmp/sereno-homekit-probe.log`; `--allow-write` can write to a real accessory.
- `coverage-gate.sh` fails on a path with no Swift files, so a typo cannot pass silently.
- `screenshot-mockup.sh` has a `shellcheck disable=SC2012`; keep such disables narrow and commented.
- `flow-fixtures.py` is not executable; call it with `python3`.

## Read next

ADR 0016, 0021 (toolchain), 0022 §7 (coverage), 0015 (perf); `Fixtures/README.md`; `CONTRIBUTING.md`;
`.github/workflows/ci.yml`; PLAN slice 1 (CI rows).
