#!/usr/bin/env bash
# Run the PRD 11.11 canvas performance harness (ADR 0015) against the canvas renderer(s).
#
#   scripts/perf-canvas.sh [--renderer layers|drawn|both] [--runs N] [--configuration Debug|Release]
#                          [--seconds N] [--out-dir DIR] [--interactive [--renderer id]] [--no-build]
#
# Builds the signed app once, then runs the app binary directly for each renderer x run; each run
# writes <out-dir>/<renderer>-run<N>.json and prints one summary line.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
renderer="layers"
runs=3
configuration="Release"
seconds=5
out_dir="$repo_root/docs/research/canvas-perf"
interactive=0
build=1
fixture="$repo_root/Fixtures/perf-500x800.flow.json"

usage() {
  cat <<'USAGE'
Usage: scripts/perf-canvas.sh [options]

  --renderer <id>         Renderer id from CanvasRenderers (default layers). "both" is kept for
                          re-running an ADR 0015-style comparison when a second renderer exists.
  --runs <N>              Runs per renderer (default 3).
  --configuration <cfg>   Debug or Release (default Release).
  --seconds <N>           Seconds per pan/zoom phase (default 5).
  --out-dir <dir>         Where the JSON reports go (default docs/research/canvas-perf).
  --interactive           Launch the app once with the canvas prototype picker and return.
  --no-build              Reuse the existing build under App/DerivedData.
  --help, -h              Show this message.

The app window must be frontmost and on the built-in 120 Hz display while a run is in progress,
and the Mac should be idle, or the numbers mean nothing.
USAGE
}

die() { printf 'error: %s\n' "$*" >&2; exit 2; }

need_value() { [ "$2" -ge 2 ] || die "$1 needs a value"; }

while [ $# -gt 0 ]; do
  case "$1" in
    --renderer) need_value "$1" $#; renderer="$2"; shift ;;
    --runs) need_value "$1" $#; runs="$2"; shift ;;
    --configuration) need_value "$1" $#; configuration="$2"; shift ;;
    --seconds) need_value "$1" $#; seconds="$2"; shift ;;
    --out-dir) need_value "$1" $#; out_dir="$2"; shift ;;
    --interactive) interactive=1 ;;
    --no-build) build=0 ;;
    -h | --help) usage; exit 0 ;;
    *) printf 'error: unknown option: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

case "$renderer" in layers | drawn | both) ;; *) die "--renderer must be a renderer id (layers) or both" ;; esac
case "$configuration" in Debug | Release) ;; *) die "--configuration must be Debug or Release" ;; esac
case "$runs" in '' | *[!0-9]* | 0) die "--runs must be a positive integer" ;; esac
case "$seconds" in '' | *[!0-9.]*) die "--seconds must be a positive number" ;; esac
[ -f "$fixture" ] || die "fixture missing: $fixture"

app="$repo_root/App/DerivedData/Build/Products/${configuration}-maccatalyst/Sereno.app"
if [ "$build" -eq 1 ]; then
  build_args=(--configuration "$configuration")
  "$repo_root/scripts/build-app.sh" "${build_args[@]}"
fi
binary="$app/Contents/MacOS/Sereno"
[ -x "$binary" ] || die "app binary not found: $binary (build first, or drop --no-build)"

printf '\nReminder: keep the Sereno window frontmost on the built-in display and leave the Mac idle.\n\n'

if [ "$interactive" -eq 1 ]; then
  [ "$renderer" != "both" ] || renderer="layers"
  exec "$binary" --perf-interactive --perf-canvas "$renderer" --perf-fixture "$fixture"
fi

summarize() {
  python3 - "$1" <<'PY'
import json, sys
r = json.load(open(sys.argv[1]))
pan, zoom = r["pan"], r["zoom"]
dropped = pan["framesOverBudget"] / pan["frames"] * 100 if pan["frames"] else 0.0
print("%s: first paint 100=%.1f ms 500=%.1f ms | pan p99=%.2f ms dropped=%.1f%% | zoom p99=%.2f ms | "
      "hit-test p99=%.3f ms | mem +%.1f MB" % (
          r["renderer"], r["firstPaint100"]["milliseconds"], r["firstPaint500"]["milliseconds"],
          pan["p99Ms"], dropped, zoom["p99Ms"], r["hitTest"]["p99Ms"], r["residentMemoryDeltaMB"]))
PY
}

if [ "$renderer" = "both" ]; then ids=(layers drawn); else ids=("$renderer"); fi
mkdir -p "$out_dir"
for id in "${ids[@]}"; do
  for run in $(seq 1 "$runs"); do
    out="$out_dir/${id}-run${run}.json"
    printf '==> %s run %s/%s\n' "$id" "$run" "$runs"
    "$binary" --perf-canvas "$id" --perf-fixture "$fixture" --perf-out "$out" --perf-seconds "$seconds" \
      || die "$id run $run failed (exit $?)"
    summarize "$out"
  done
done
