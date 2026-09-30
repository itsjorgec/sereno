#!/usr/bin/env bash
# Build the signed app and launch the HomeKit probe console (PRD 3 C5; ADR 0025 5).
#
#   scripts/homekit-probe.sh [--allow-write] [--no-build] [--configuration Debug|Release]
#
# Read-only by default. --allow-write adds --homekit-probe-allow-write, which shows the "Write test..." button
# (checkpoint (d): the first write to a real accessory, confirmed by typing the device name in the UI).
#
# TCC rule: the app MUST be launched through LaunchServices (`open`), never by exec'ing
# Sereno.app/Contents/MacOS/Sereno. A directly exec'd binary runs as a child of this terminal, so macOS attributes
# the HomeKit (TCC) request to the terminal, which has no HomeKit entitlement; the prompt never appears and
# authorization stays "not determined". `open -n` makes the app its own responsible process. Because the app is
# not our child, stderr/stdout are redirected by `open --stderr/--stdout` into files, and we tail the stderr file.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
configuration="Debug"
allow_write=0
build=1
log="/tmp/sereno-homekit-probe.log"
out="/tmp/sereno-homekit-probe.out"

usage() {
  cat <<'USAGE'
Usage: scripts/homekit-probe.sh [options]

  --allow-write           Enable the confirmed "Write test..." button (checkpoint (d)). Default: read-only.
  --no-build              Reuse the existing signed build under App/DerivedData.
  --configuration <cfg>   Debug (default) or Release.
  --help, -h              Show this message.

Launches the app through `open -n` (required for the HomeKit permission) and tails its stderr log until Ctrl-C.
USAGE
}

die() { printf 'error: %s\n' "$*" >&2; exit 2; }

while [ $# -gt 0 ]; do
  case "$1" in
    --allow-write) allow_write=1 ;;
    --no-build) build=0 ;;
    --configuration)
      [ $# -ge 2 ] || die "--configuration needs a value"
      configuration="$2"
      shift
      ;;
    -h | --help) usage; exit 0 ;;
    *) printf 'error: unknown option: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

case "$configuration" in Debug | Release) ;; *) die "--configuration must be Debug or Release" ;; esac

if [ "$build" -eq 1 ]; then
  "$repo_root/scripts/build-app.sh" --configuration "$configuration"
fi

app="$repo_root/App/DerivedData/Build/Products/${configuration}-maccatalyst/Sereno.app"
[ -d "$app" ] || die "app not found: $app (build first, or drop --no-build)"

probe_args=(--homekit-probe)
if [ "$allow_write" -eq 1 ]; then
  probe_args+=(--homekit-probe-allow-write)
  printf 'WRITE ENABLED: the console will offer "Write test..." (checkpoint (d)).\n'
else
  printf 'Read-only: the Write test button stays hidden.\n'
fi

: >"$log"
: >"$out"
open -n "$app" --stderr "$log" --stdout "$out" --args "${probe_args[@]}"

printf 'Launched Sereno. stderr log: %s (stdout: %s)\n' "$log" "$out"
printf 'Tailing the log; Ctrl-C stops the tail (the app keeps running; quit it from its window or pkill -x Sereno).\n\n'
exec tail -f "$log"
