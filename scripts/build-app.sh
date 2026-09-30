#!/usr/bin/env bash
# Build the APP_NAME Mac Catalyst app.
#
#   scripts/build-app.sh [--no-sign] [--without-homekit] [--configuration Debug|Release] [--open]
#
# Regenerates App/APP_NAME.xcodeproj from App/project.yml when it is missing or
# stale, then runs xcodebuild for the Mac Catalyst destination into
# App/DerivedData and prints the path of the resulting .app.
#
# CI calls exactly `scripts/build-app.sh --no-sign`.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
configuration="Debug"
sign=1
homekit=1
open_app=0

spec="$repo_root/App/project.yml"
project="$repo_root/App/APP_NAME.xcodeproj"
derived_data="$repo_root/App/DerivedData"

usage() {
  cat <<'USAGE'
Usage: scripts/build-app.sh [--no-sign] [--configuration Debug|Release] [--open]

  --no-sign               Build without code signing. No Apple Developer account
                          and no App/Local.xcconfig needed. The result cannot be
                          launched and has no HomeKit access - it only proves the
                          code compiles and links. This is what CI runs.
  --without-homekit       Sign with an empty entitlements file so a free Personal
                          Team can build and RUN the app. Every HomeKit call then
                          fails with a typed error; use it until you have a paid
                          Apple Developer membership.
  --configuration <name>  Debug (default) or Release.
  --open                  Open the built app when the build succeeds.
  --help, -h              Show this message.
USAGE
}

die() { printf '\nerror: %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --no-sign) sign=0 ;;
    --without-homekit) homekit=0 ;;
    --open) open_app=1 ;;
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

case "$configuration" in
  Debug | Release) ;;
  *) die "unknown configuration '${configuration}' (expected Debug or Release)" ;;
esac

# The .xcodeproj is generated and gitignored; App/project.yml is the source of truth.
if [ ! -d "$project" ] || [ "$spec" -nt "$project/project.pbxproj" ]; then
  command -v xcodegen >/dev/null 2>&1 \
    || die "App/APP_NAME.xcodeproj is missing or stale and 'xcodegen' is not installed.
       Run scripts/bootstrap.sh first, or: brew install xcodegen"
  printf '==> Generating App/APP_NAME.xcodeproj from App/project.yml\n'
  xcodegen generate --spec "$spec"
fi

args=(
  -project "$project"
  -scheme APP_NAME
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
    args+=(CODE_SIGN_ENTITLEMENTS=APP_NAME/APP_NAME.NoHomeKit.entitlements)
    printf '==> Building %s (development-signed, WITHOUT the HomeKit entitlement)\n' "$configuration"
  else
    printf '==> Building %s (development-signed)\n' "$configuration"
  fi
else
  args+=(CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY= DEVELOPMENT_TEAM=)
  printf '==> Building %s (unsigned)\n' "$configuration"
fi

xcodebuild "${args[@]}" build

app="$derived_data/Build/Products/${configuration}-maccatalyst/APP_NAME.app"
[ -d "$app" ] || die "build reported success but ${app} is missing"

printf '\n==> Built %s\n' "$app"
if [ "$sign" -eq 1 ]; then
  codesign -dv "$app" 2>&1 | sed -nE 's/^(Identifier|TeamIdentifier|Authority)=/  \1 = /p' | head -3 || true
else
  printf '  unsigned - cannot be launched; use scripts/build-app.sh to sign it\n'
fi

if [ "$open_app" -eq 1 ]; then
  [ "$sign" -eq 1 ] || die "--open needs a signed build; drop --no-sign"
  printf '==> Opening APP_NAME\n'
  open "$app"
fi
