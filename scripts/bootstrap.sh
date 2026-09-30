#!/usr/bin/env bash
# One-time setup for building APP_NAME from source.
#
#   scripts/bootstrap.sh [--yes]
#
# Checks the toolchain, installs the three Homebrew tools the build needs,
# writes your gitignored App/Local.xcconfig (Apple Developer Team ID + bundle
# identifier prefix), and generates App/APP_NAME.xcodeproj from App/project.yml.
#
# Safe to re-run: nothing here overwrites a file you already have.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
assume_yes=0

readonly MIN_MACOS_MAJOR=26
readonly MIN_XCODE_MAJOR=26
readonly REQUIRED_TOOLS=(xcodegen swiftlint swiftformat)

usage() {
  cat <<'USAGE'
Usage: scripts/bootstrap.sh [--yes]

  --yes, -y   Never prompt. Installs missing Homebrew tools and accepts every
              default (bundle id prefix "com.example").
  --help, -h  Show this message.
USAGE
}

info() { printf '  %s\n' "$*"; }
step() { printf '\n==> %s\n' "$*"; }
warn() { printf '  ! %s\n' "$*" >&2; }
die() { printf '\nerror: %s\n' "$*" >&2; exit 1; }

# confirm <question> -> 0 for yes, 1 for no. Always yes under --yes.
confirm() {
  [ "$assume_yes" -eq 1 ] && return 0
  local reply=""
  printf '  %s [Y/n] ' "$1"
  read -r reply || reply=""
  case "$reply" in
    [nN] | [nN][oO]) return 1 ;;
    *) return 0 ;;
  esac
}

while [ $# -gt 0 ]; do
  case "$1" in
    -y | --yes) assume_yes=1 ;;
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

# ---------------------------------------------------------------------------
step "Checking macOS"
# ---------------------------------------------------------------------------
macos_version="$(sw_vers -productVersion)"
macos_major="${macos_version%%.*}"
if [ "$macos_major" -lt "$MIN_MACOS_MAJOR" ]; then
  die "APP_NAME needs macOS ${MIN_MACOS_MAJOR} or newer; this Mac runs ${macos_version}."
fi
info "macOS ${macos_version}"

# ---------------------------------------------------------------------------
step "Checking Xcode"
# ---------------------------------------------------------------------------
developer_dir="$(xcode-select --print-path 2>/dev/null || true)"
case "$developer_dir" in
  *.app/Contents/Developer) ;;
  *)
    die "xcode-select points at '${developer_dir:-nothing}', which is the Command Line Tools, not Xcode.
       Install Xcode ${MIN_XCODE_MAJOR} from the App Store, then run:
           sudo xcode-select --switch /Applications/Xcode.app"
    ;;
esac

xcode_line="$(xcodebuild -version 2>/dev/null | head -1 || true)"
[ -n "$xcode_line" ] || die "'xcodebuild -version' produced nothing. Open Xcode once to finish its first-run setup, then re-run this script."
xcode_version="${xcode_line#Xcode }"
xcode_major="${xcode_version%%.*}"
if [ "$xcode_major" -lt "$MIN_XCODE_MAJOR" ]; then
  die "APP_NAME needs Xcode ${MIN_XCODE_MAJOR} or newer; '${developer_dir}' is ${xcode_version}.
       If you have a newer Xcode installed elsewhere, point at it:
           sudo xcode-select --switch /Applications/Xcode.app"
fi
info "Xcode ${xcode_version} at ${developer_dir}"

# ---------------------------------------------------------------------------
step "Checking build tools"
# ---------------------------------------------------------------------------
missing=()
for tool in "${REQUIRED_TOOLS[@]}"; do
  if command -v "$tool" >/dev/null 2>&1; then
    info "${tool} — found"
  else
    missing+=("$tool")
  fi
done

if [ "${#missing[@]}" -gt 0 ]; then
  command -v brew >/dev/null 2>&1 || die "Missing ${missing[*]}, and Homebrew is not installed.
       Install Homebrew from https://brew.sh, or install ${missing[*]} some other way, then re-run."
  info "missing: ${missing[*]}"
  if confirm "Install with 'brew install ${missing[*]}'?"; then
    brew install "${missing[@]}"
  else
    die "Cannot continue without ${missing[*]}."
  fi
fi

# ---------------------------------------------------------------------------
step "Configuring App/Local.xcconfig"
# ---------------------------------------------------------------------------
local_xcconfig="$repo_root/App/Local.xcconfig"
if [ -f "$local_xcconfig" ]; then
  info "App/Local.xcconfig already exists — leaving it untouched."
else
  # The Team ID is the certificate's OU. The 10-character suffix in the certificate NAME
  # ("Apple Development: you@example.com (ABCDE12345)") is a per-certificate id, NOT the team.
  team_id="$(
    security find-certificate -p -c "Apple Development" 2>/dev/null \
      | openssl x509 -noout -subject 2>/dev/null \
      | sed -nE 's/.*OU ?= ?([A-Z0-9]{10}).*/\1/p' \
      | head -1
  )"
  if [ -n "$team_id" ]; then
    info "Team ID ${team_id} (from your 'Apple Development' codesigning identity)"
  else
    warn "No 'Apple Development' codesigning identity found."
    warn "Sign in at Xcode > Settings... > Accounts and let Xcode create one, then re-run this script."
    warn "Until then you can still build unsigned: scripts/build-app.sh --no-sign"
    team_id=""
  fi

  bundle_prefix="com.example"
  if [ "$assume_yes" -eq 0 ]; then
    reply=""
    printf '  Bundle identifier prefix [%s]: ' "$bundle_prefix"
    read -r reply || reply=""
    [ -n "$reply" ] && bundle_prefix="$reply"
  fi

  cat > "$local_xcconfig" <<LOCAL
// App/Local.xcconfig - written by scripts/bootstrap.sh. Gitignored; never commit it.
// See App/Local.xcconfig.example for what these values mean and where to find them.

DEVELOPMENT_TEAM = ${team_id}
APP_BUNDLE_ID_PREFIX = ${bundle_prefix}
LOCAL
  info "wrote App/Local.xcconfig (prefix ${bundle_prefix}, app id ${bundle_prefix}.appname)"
fi

# ---------------------------------------------------------------------------
step "Generating App/APP_NAME.xcodeproj"
# ---------------------------------------------------------------------------
xcodegen generate --spec "$repo_root/App/project.yml"

# ---------------------------------------------------------------------------
cat <<'NEXT'

Done. Next:

    scripts/build-app.sh --open     build and launch APP_NAME
    scripts/build-app.sh --no-sign  build without signing (what CI does)
    open App/APP_NAME.xcodeproj     work in Xcode

Re-run scripts/bootstrap.sh (or `xcodegen generate --spec App/project.yml`)
whenever App/project.yml changes. The .xcodeproj is generated, not committed.
NEXT
