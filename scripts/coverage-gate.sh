#!/usr/bin/env bash
# coverage-gate.sh — fail when any Swift file under the given paths is below a line-coverage floor.
#
# Enforces the ADR 0022 §7 rule (every file under Sources/FlowEngine/Template/ at 100% lines).
#
# Usage:
#   scripts/coverage-gate.sh --package Packages/FlowEngine --min 100 [--skip-test] <path-under-package>...
#
# Exits 0 when every Swift file is at or above --min, 1 otherwise (including when a path
# contains no Swift files, or the test binary / profdata cannot be found).

set -euo pipefail

usage() {
  cat <<'USAGE'
Usage: scripts/coverage-gate.sh --package <dir> --min <percent> [--skip-test] <path>...

  --package <dir>  SwiftPM package directory (e.g. Packages/FlowEngine)
  --min <percent>  minimum line coverage per file; integer or decimal (100 = every line)
  --skip-test      do not run `swift test --enable-code-coverage` (reuse an earlier run)
  <path>...        files or directories, relative to the package dir; every Swift file
                   under them is checked. A path with no Swift files is an error.

Prints a table of file, lines covered / total, percent. Exits 1 if any file is below --min.
USAGE
}

package=""
min=""
skip_test=0
paths=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help | -h) usage; exit 0 ;;
    --package) package="${2:?--package needs a value}"; shift 2 ;;
    --min) min="${2:?--min needs a value}"; shift 2 ;;
    --skip-test) skip_test=1; shift ;;
    -*) echo "error: unknown option: $1" >&2; usage >&2; exit 2 ;;
    *) paths+=("$1"); shift ;;
  esac
done

if [[ -z "$package" || -z "$min" || ${#paths[@]} -eq 0 ]]; then
  echo "error: --package, --min and at least one path are required" >&2
  usage >&2
  exit 2
fi
if [[ ! "$min" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
  echo "error: --min must be a non-negative number, got '$min'" >&2
  exit 2
fi
if [[ ! -d "$package" ]]; then
  echo "error: package directory not found: $package" >&2
  exit 2
fi

cd "$package"
package_dir="$(pwd -P)"

if [[ $skip_test -eq 0 ]]; then
  # --no-parallel: LLVM profile counters are not atomic, and Swift Testing runs suites concurrently; a hot
  # loop racing another test skews the derived branch counters and lines flicker between covered and
  # missed. Serial runs give exact counts (observed 2026-09-30 on the template lexer).
  swift test --enable-code-coverage --no-parallel
fi

bin_dir="$(swift build --show-bin-path)"
profdata="$bin_dir/codecov/default.profdata"
if [[ ! -f "$profdata" ]]; then
  echo "error: profdata not found at $profdata (did 'swift test --enable-code-coverage' run?)" >&2
  exit 1
fi

bundles=()
while IFS= read -r b; do bundles+=("$b"); done < <(find "$bin_dir" -maxdepth 1 -name '*.xctest' | sort)
if [[ ${#bundles[@]} -ne 1 ]]; then
  echo "error: expected exactly one *.xctest under $bin_dir, found ${#bundles[@]}" >&2
  exit 1
fi
bundle="${bundles[0]}"
binary="$bundle/Contents/MacOS/$(basename "$bundle" .xctest)"
if [[ ! -f "$binary" ]]; then
  echo "error: test binary not found at $binary" >&2
  exit 1
fi

report="$(mktemp)"
trap 'rm -f "$report"' EXIT
xcrun llvm-cov export -summary-only -instr-profile="$profdata" "$binary" > "$report"

python3 - "$report" "$package_dir" "$min" "${paths[@]}" <<'PY'
import json
import os
import sys

report_path, package_dir, min_s, *paths = sys.argv[1:]
floor = float(min_s)

with open(report_path) as fh:
    data = json.load(fh)

cov = {}
for entry in data["data"][0]["files"]:
    cov[os.path.realpath(entry["filename"])] = entry["summary"]["lines"]

failed = False
rows = []
for p in paths:
    full = os.path.realpath(os.path.join(package_dir, p))
    if os.path.isdir(full):
        files = sorted(
            os.path.join(root, f)
            for root, _, names in os.walk(full)
            for f in names
            if f.endswith(".swift")
        )
    elif os.path.isfile(full) and full.endswith(".swift"):
        files = [full]
    else:
        files = []
    if not files:
        print(f"error: no Swift files found under '{p}' (relative to {package_dir})", file=sys.stderr)
        failed = True
        continue
    for f in files:
        rel = os.path.relpath(f, package_dir)
        lines = cov.get(os.path.realpath(f))
        if lines is None:
            # llvm-cov omits files with no executable lines (type-only declarations).
            rows.append((rel, 0, 0, None, "ok"))
            continue
        ok = lines["percent"] >= floor
        failed |= not ok
        rows.append((rel, lines["covered"], lines["count"], lines["percent"], "ok" if ok else "FAIL"))

if rows:
    width = max(len(r[0]) for r in rows)
    print(f"{'file'.ljust(width)}  {'lines':>11}  {'percent':>8}")
    for rel, covered, total, pct, status in rows:
        if pct is None:
            print(f"{rel.ljust(width)}  {'0/0':>11}  {'n/a':>8}  {status} (no executable lines)")
        else:
            frac = f"{covered}/{total}"
            print(f"{rel.ljust(width)}  {frac:>11}  {pct:>7.2f}%  {status}")

bad = sum(1 for r in rows if r[4] != "ok")
if failed:
    print(f"coverage gate FAILED (min {min_s}%): {bad} of {len(rows)} file(s) below the floor")
    sys.exit(1)
print(f"coverage gate passed (min {min_s}%): {len(rows)} file(s)")
PY
