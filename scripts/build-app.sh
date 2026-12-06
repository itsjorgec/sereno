#!/usr/bin/env bash
# Build the Sereno Mac Catalyst app.
#
#   scripts/build-app.sh [--no-sign] [--without-homekit] [--configuration Debug|Release] [--debuggable] [--open] [--register]
#
# Regenerates App/Sereno.xcodeproj from App/project.yml when it is missing or
# stale, then runs xcodebuild for the Mac Catalyst destination into
# App/DerivedData and prints the path of the resulting .app.
#
# CI calls exactly `scripts/build-app.sh --no-sign`.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
configuration=""
debuggable=0
sign=1
homekit=1
open_app=0
register=0

spec="$repo_root/App/project.yml"
project="$repo_root/App/Sereno.xcodeproj"
derived_data="$repo_root/App/DerivedData"

usage() {
  cat <<'USAGE'
Usage: scripts/build-app.sh [--no-sign] [--without-homekit] [--configuration Debug|Release] [--debuggable] [--open] [--register]

  --no-sign               Build without code signing. No Apple Developer account
                          and no App/Local.xcconfig needed. The result cannot be
                          launched and has no HomeKit access - it only proves the
                          code compiles and links. This is what CI runs.
  --without-homekit       Sign with an empty entitlements file so a free Personal
                          Team can build and RUN the app. Every HomeKit call then
                          fails with a typed error; use it until you have a paid
                          Apple Developer membership.
  --configuration <name>  Debug or Release. Default: Release when signing, Debug with --no-sign.
  --debuggable            Allow a signed Debug build. Debug carries get-task-allow, so any
                          process of the same user can attach to the HomeKit-granted app;
                          a signed build fails when get-task-allow is present without this flag.
  --open                  Open the built app when the build succeeds.
  --register              Keep the build registered with LaunchServices. By default a build
                          made inside .claude/worktrees/ is unregistered (lsregister -u),
                          because duplicate registrations of the app's bundle id break
                          the notification icon. Use it only on main.
  --help, -h              Show this message.
USAGE
}

die() { printf '\nerror: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --no-sign) sign=0 ;;
    --without-homekit) homekit=0 ;;
    --debuggable) debuggable=1 ;;
    --open) open_app=1 ;;
    --register) register=1 ;;
    --configuration)
      [ $# -ge 2 ] || die "--configuration needs a value (Debug or Release)"
      configuration="$2"
      shift
      ;;
    --configuration=*) configuration="${1#*=}" ;;
    -h | --help)
      usage
      exit 0
      ;;
    *)
      printf 'error: unknown option: %s\n\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

if [ -z "$configuration" ]; then
  if [ "$sign" -eq 1 ] && [ "$debuggable" -eq 0 ]; then configuration="Release"; else configuration="Debug"; fi
fi
case "$configuration" in
  Debug | Release) ;;
  *) die "unknown configuration '${configuration}' (expected Debug or Release)" ;;
esac

# The .xcodeproj is generated and gitignored; App/project.yml is the source of truth.
if [ ! -d "$project" ] || [ "$spec" -nt "$project/project.pbxproj" ]; then
  command -v xcodegen >/dev/null 2>&1 \
    || die "App/Sereno.xcodeproj is missing or stale and 'xcodegen' is not installed.
       Run scripts/bootstrap.sh first, or: brew install xcodegen"
  printf '==> Generating App/Sereno.xcodeproj from App/project.yml\n'
  xcodegen generate --spec "$spec"
fi

args=(
  -project "$project"
  -scheme Sereno
  -destination 'platform=macOS,variant=Mac Catalyst'
  -configuration "$configuration"
  -derivedDataPath "$derived_data"
  -quiet
)

if [ "$sign" -eq 1 ]; then
  # -allowProvisioningUpdates lets Xcode register the App ID and create the
  # development profile that carries the HomeKit entitlement (PRD 3 C2).
  args+=(-allowProvisioningUpdates)
  if [ "$homekit" -eq 0 ]; then
    args+=(CODE_SIGN_ENTITLEMENTS=Sereno/Sereno.NoHomeKit.entitlements)
    printf '==> Building %s (development-signed, WITHOUT the HomeKit entitlement)\n' "$configuration"
  else
    printf '==> Building %s (development-signed)\n' "$configuration"
  fi
else
  args+=(CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM=)
  printf '==> Building %s (unsigned)\n' "$configuration"
fi

xcodebuild "${args[@]}" build

app="$derived_data/Build/Products/${configuration}-maccatalyst/Sereno.app"
[ -d "$app" ] || die "build reported success but ${app} is missing"

# The Docs pages and the skill examples ride along as folder references (ADR 0043 §2). An incremental build can miss
# a new or deleted file, so the copies must match the repository exactly, or the build fails instead of shipping
# stale Docs.
for pair in "docs/guides:guides" ".claude/skills/sereno-flows/references/examples:examples"; do
  source_dir="$repo_root/${pair%%:*}"
  bundled_dir="$app/Contents/Resources/${pair##*:}"
  [ -d "$bundled_dir" ] || die "the built app has no ${pair##*:}/ folder (ADR 0043 §2); run xcodegen and rebuild"
  diff -r "$source_dir" "$bundled_dir" >/dev/null \
    || die "${bundled_dir} differs from ${pair%%:*}; rebuild (stale folder reference, ADR 0043 §2)"
done

# xcodebuild rewrites files inside the bundle but not the folder's own date, and macOS caches an app's icon by path and
# folder date, so a rebuilt app keeps showing the generic icon in the Dock and AltTab; touching the folder busts it.
touch "$app"

printf '\n==> Built %s\n' "$app"
if [ "$sign" -eq 1 ]; then
  # A signature that does not verify (app or the embedded AppKit bundle) fails the build.
  codesign --verify --deep --strict "$app" || die "codesign verification failed for ${app}"
  codesign -dv "$app" 2>&1 | sed -nE 's/^(Identifier|TeamIdentifier|Authority)=/  \1 = /p' | head -3 || true
  # Hardened Runtime must be on for the app and the bridge bundle (ADR 0018).
  for target in "$app" "$app/Contents/PlugIns/macOSBridge.bundle"; do
    flags="$(codesign -dv "$target" 2>&1 | sed -nE 's/^CodeDirectory .*flags=([^ ]*).*/\1/p')"
    case "$flags" in
      *runtime*) printf '  hardened runtime: on  (%s)\n' "$(basename "$target")" ;;
      *) die "hardened runtime is off for ${target} (flags: ${flags:-none})" ;;
    esac
  done
  # Automatic development signing merges get-task-allow into every product from the provisioning
  # profile, Release included (CODE_SIGN_INJECT_BASE_ENTITLEMENTS = NO does not stop it). So a
  # non-debuggable build is re-signed here with the entitlements Xcode produced minus
  # get-task-allow. The bridge bundle keeps its own signature; the app's seal covers it.
  if [ "$debuggable" -eq 0 ]; then
    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    codesign -d --entitlements - --xml "$app" 2>/dev/null >"$work/built.plist" || die "cannot read the entitlements of ${app}"
    python3 -I - "$work/built.plist" "$work/release.plist" <<'PY' || die "cannot derive the Release entitlements"
import plistlib, sys
ents = plistlib.load(open(sys.argv[1], "rb"))
for key in ("get-task-allow", "com.apple.security.get-task-allow"):
    ents.pop(key, None)
plistlib.dump(ents, open(sys.argv[2], "wb"))
PY
    identity="$(codesign -dvv "$app" 2>&1 | sed -nE 's/^Authority=(Apple Development:.*)$/\1/p' | head -1)"
    [ -n "$identity" ] || die "cannot find the signing identity of ${app}"
    codesign --force --options runtime --sign "$identity" --entitlements "$work/release.plist" "$app" \
      || die "re-signing ${app} without get-task-allow failed"
    codesign --verify --deep --strict "$app" || die "codesign verification failed after re-signing ${app}"
  fi
  if codesign -d --entitlements - --xml "$app" 2>/dev/null | grep -q 'get-task-allow'; then
    [ "$debuggable" -eq 1 ] || die "the signed app carries get-task-allow (any same-user process could attach); build Release or pass --debuggable"
  fi
  printf '  entitlements: %s\n' "$(codesign -d --entitlements - --xml "$app" 2>/dev/null \
    | plutil -convert json -o - - 2>/dev/null | tr -d '\n' || true)"
else
  printf '  unsigned - cannot be launched; use scripts/build-app.sh to sign it\n'
fi

# Agent builds in a worktree must never stay registered with LaunchServices: several
# registrations of the same bundle id made notifications lose the app icon.
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
case "$repo_root" in
  */.claude/worktrees/*)
    if [ "$register" -eq 1 ]; then
      printf '==> Worktree build left registered with LaunchServices (--register)\n'
    elif [ -x "$lsregister" ]; then
      "$lsregister" -u "$app" >/dev/null 2>&1 || true
      printf '==> Worktree build unregistered from LaunchServices (pass --register to keep it)\n'
    fi
    ;;
esac

if [ "$open_app" -eq 1 ]; then
  [ "$sign" -eq 1 ] || die "--open needs a signed build; drop --no-sign"
  printf '==> Opening Sereno\n'
  open "$app"
fi
