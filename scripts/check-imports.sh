#!/usr/bin/env bash
# check-imports.sh — enforce the PRD §5.1 / ADR 0016 import-layering rules.
#
# Rules enforced:
#   (i)   `import HomeKit` may appear only under
#         Packages/DeviceKit/Sources/HomeKitAdapter/ (PRD §5.1).
#   (ii)  Packages/FlowEngine/Sources, Packages/FlowFormat/Sources and Packages/DocsKit/Sources are pure Swift:
#         no UIKit / AppKit / SwiftUI / HomeKit / GRDB / Combine imports (PRD §5.1); DocsKit imports
#         Foundation only (ADR 0043 §4).
#   (iii) Only Packages/FlowUI (and App/, which this script does not restrict) may
#         import SwiftUI / UIKit / AppKit — every other package under Packages/*/Sources
#         must not (PRD §5.1).
#   (iv)  `import HomeKitAdapter` may appear only under App/, the composition root
#         (PRD §5.1).
#   (v)   No process creation anywhere under Packages/ or App/ (PRD §5.4, ADR 0016/0018 as
#         amended by ADR 0042 §3): no `Process`, `NSTask`, `posix_spawn`, `fork`/`vfork`, the
#         `exec*` family, `system(`, `popen(`, `NSAppleScript`, `NSUserAppleScriptTask`,
#         `NSUserAutomatorTask`. The single exception: `NSUserUnixTask` (and its superclass
#         `NSUserScriptTask`) may appear only in App/macOSBridge/ScriptsFolder.swift.
#         Comment lines (`//`, `///`) are not checked.
#   (vi)  `import LocalAuthentication` may appear only under App/Sereno/, the host that
#         presents the Touch ID confirmation (ADR 0038 §4).
#   (vii) The user scripts folder (ADR 0042 §3): the `.applicationScriptsDirectory` search-path
#         lookup (and `NSApplicationScriptsDirectory`) appears only in
#         App/macOSBridge/ScriptsFolder.swift, and that file uses no write API: none of `write(`,
#         `createFile`, `createDirectory`, `moveItem`, `copyItem`, `removeItem`, `replaceItem`,
#         `setAttributes`, `FileHandle(forWriting`, `forUpdating`, `O_WRONLY`, `O_RDWR`, `O_CREAT`,
#         `chmod`, `rename(`, `unlink(` (comments included). The bridge member
#         `applicationScriptsDirectory()` is a method name, not the lookup, and is allowed.
#   (viii) No indirect launch (security review 2026-12-06): no `dlsym` of a spawn/exec/fork/system
#         symbol, no `NSClassFromString` of a task class, no `openApplication`, `LSOpen*`,
#         `OSAScript` or `NSAppleEventDescriptor`; `NSWorkspace` open and
#         `activateFileViewerSelecting` only in App/macOSBridge/ScriptsFolder.swift.
#
# Usage: scripts/check-imports.sh [--help]
#
# Exits 0 and prints a summary when the tree is clean. Exits 1 and prints one
# `file:line: message` line per violation (plus the summary) otherwise.

set -euo pipefail

if [[ "${1:-}" == "--help" ]]; then
  cat <<'EOF'
Usage: scripts/check-imports.sh

Enforces the PRD §5.1 / ADR 0016 import-layering rules across Packages/ and App/:
  - only DeviceKit/Sources/HomeKitAdapter may `import HomeKit`
  - FlowEngine and FlowFormat stay pure Swift (no UI/Charts/HomeKit/GRDB/Combine imports);
    DocsKit imports Foundation only (ADR 0043)
  - only FlowUI (of the packages) may `import SwiftUI`/`UIKit`/`AppKit`/`Charts`
  - FlowServices may import Network/UserNotifications/Security but never GRDB (use FlowStore) or HomeKit
  - only App/ may `import HomeKitAdapter`
  - no process creation (Process, NSTask, posix_spawn, fork, exec*, system(, popen(,
    NSAppleScript, NSUserAppleScriptTask, NSUserAutomatorTask) anywhere under Packages/ or App/;
    NSUserUnixTask only in App/macOSBridge/ScriptsFolder.swift (ADR 0042)
  - no indirect launch: dlsym of spawn/exec/fork/system, NSClassFromString of a task class,
    openApplication, LSOpen*, OSAScript, NSAppleEventDescriptor; NSWorkspace open /
    activateFileViewerSelecting only in App/macOSBridge/ScriptsFolder.swift
  - only App/Sereno/ may `import LocalAuthentication` (the Touch ID confirmation, ADR 0038)
  - the scripts-folder lookup only in App/macOSBridge/ScriptsFolder.swift, which uses no
    write API (ADR 0042 §3)

No options. Exits 0 (clean) or 1 (violations), printing `file:line: message` per
violation and a one-line summary.
EOF
  exit 0
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$root"

violations=0

report() {
  echo "$1"
  violations=$((violations + 1))
}

# --- (i) `import HomeKit` outside the HomeKit adapter -----------------------
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  file="${line%%:*}"
  case "$file" in
    Packages/DeviceKit/Sources/HomeKitAdapter/*) continue ;;
  esac
  report "$line: forbidden 'import HomeKit' outside Packages/DeviceKit/Sources/HomeKitAdapter/ (PRD §5.1)"
done < <(grep -rn --include='*.swift' -E '^[[:space:]]*import[[:space:]]+HomeKit\b' Packages App 2>/dev/null || true)

# --- (ii) FlowEngine / FlowFormat purity -------------------------------------
for dir in Packages/FlowEngine/Sources Packages/FlowFormat/Sources Packages/DocsKit/Sources; do
  [[ -d "$dir" ]] || continue
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    report "$line: purity violation — $dir must stay pure Swift (no UIKit/AppKit/SwiftUI/Charts/HomeKit/GRDB/Combine) (PRD §5.1)"
  done < <(grep -rn --include='*.swift' -E '^[[:space:]]*import[[:space:]]+(UIKit|AppKit|SwiftUI|Charts|HomeKit|GRDB|Combine)\b' "$dir" 2>/dev/null || true)
done

# DocsKit (ADR 0043 §4) is stricter still: Foundation and nothing else, not even another Sereno package.
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  report "$line: Packages/DocsKit/Sources may import Foundation only (ADR 0043 §4)"
done < <(grep -rnE --include='*.swift' '^[[:space:]]*(@[A-Za-z_]+[[:space:]]+)*import[[:space:]]+' Packages/DocsKit/Sources 2>/dev/null \
  | grep -vE ':[[:space:]]*import[[:space:]]+Foundation[[:space:]]*$' || true)

# --- (iii) only FlowUI may import SwiftUI/UIKit/AppKit among the packages ---
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  report "$line: FlowServices must not import GRDB directly — go through FlowStore (ADR 0026)"
done < <(grep -rn --include='*.swift' -E '^[[:space:]]*import[[:space:]]+GRDB\b' Packages/FlowServices/Sources 2>/dev/null || true)

while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  file="${line%%:*}"
  case "$file" in
    Packages/FlowUI/Sources/*) continue ;;
  esac
  report "$line: only Packages/FlowUI (and App/) may import SwiftUI/UIKit/AppKit/Charts (PRD §5.1, ADR 0031 §4)"
done < <(grep -rn --include='*.swift' -E '^[[:space:]]*import[[:space:]]+(SwiftUI|UIKit|AppKit|Charts)\b' Packages/*/Sources 2>/dev/null || true)

# --- (iv) `import HomeKitAdapter` only under App/ ----------------------------
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  file="${line%%:*}"
  case "$file" in
    App/*) continue ;;
  esac
  report "$line: 'import HomeKitAdapter' is only allowed under App/, the composition root (PRD §5.1)"
done < <(grep -rn --include='*.swift' -E '^[[:space:]]*import[[:space:]]+HomeKitAdapter\b' Packages App 2>/dev/null || true)

# --- (v) no process creation ---------------------------------------------
# Code lines only: a line whose first non-blank characters are `//` is a comment.
scripts_file="App/macOSBridge/ScriptsFolder.swift"
code_grep() {
  # $1 = extended regex; prints file:line:text for code lines under Packages/ and App/.
  grep -rnE --include='*.swift' --exclude-dir=.build --exclude-dir=DerivedData -e "$1" Packages App 2>/dev/null \
    | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true
}
spawn_pattern='\bProcess([^A-Za-z0-9_]|$)|NSTask|posix_spawn|\bv?fork[[:space:]]*\(|\bf?exec(l|le|lp|v|ve|vp|vpe|vP)[[:space:]]*\(|(^|[^.A-Za-z0-9_])system[[:space:]]*\(|\bpopen[[:space:]]*\(|NSAppleScript|NSUserAppleScriptTask|NSUserAutomatorTask'
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  # `func system()` declares a Swift function of that name; it creates nothing.
  [[ "$line" =~ func[[:space:]]+system[[:space:]]*\( ]] && continue
  report "$line: process creation is forbidden (PRD §5.4, ADR 0042 §3) — no Process/NSTask/posix_spawn/fork/exec*/system(/popen(/AppleScript/Automator tasks"
done < <(code_grep "$spawn_pattern")

while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  file="${line%%:*}"
  [[ "$file" == "$scripts_file" ]] && continue
  report "$line: NSUserUnixTask/NSUserScriptTask may appear only in $scripts_file (ADR 0042 §3)"
done < <(code_grep '\bNSUser(Unix|Script)Task\b')

# --- (vi) `import LocalAuthentication` only under App/Sereno/ ------------------
# Indirect ways to start a process or another app (security review 2026-12-06): a spawn/exec/fork/system symbol
# looked up with dlsym, a task class looked up by name, Launch Services, OSA scripting and raw Apple events.
indirect_pattern='dlsym.*(spawn|exec|fork|system)|NSClassFromString\([[:space:]]*"NS(User)?(Unix|Script|AppleScript|Automator)?Task|NSClassFromString\([[:space:]]*"NSTa|openApplication|\bLSOpen|OSAScript|NSAppleEventDescriptor'
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  report "$line: indirect process or app launch is forbidden (ADR 0042 §3) — no dlsym of spawn/exec/fork/system, task classes by name, openApplication, LSOpen*, OSAScript or NSAppleEventDescriptor"
done < <(code_grep "$indirect_pattern")

# NSWorkspace open / reveal: only the scripts folder's Reveal and Open Folder (ADR 0042 §3).
workspace_allowed=("$scripts_file")
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  file="${line%%:*}"
  allowed=0
  for ok in "${workspace_allowed[@]}"; do
    [[ "$file" == "$ok" ]] && allowed=1
  done
  [[ "$allowed" -eq 1 ]] && continue
  report "$line: NSWorkspace open/activateFileViewerSelecting may appear only in ${workspace_allowed[*]} (ADR 0042 §3)"
done < <(code_grep 'NSWorkspace.*\.(open|activateFileViewerSelecting)\b|\.activateFileViewerSelecting\b')

while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  file="${line%%:*}"
  case "$file" in
    App/Sereno/*) continue ;;
  esac
  report "$line: 'import LocalAuthentication' is only allowed under App/Sereno/, the host (ADR 0038 §4)"
done < <(grep -rn --include='*.swift' -E '^[[:space:]]*import[[:space:]]+LocalAuthentication\b' Packages App 2>/dev/null || true)

# --- (vii) the user scripts folder: one file, read-only ----------------------
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  file="${line%%:*}"
  [[ "$file" == "$scripts_file" ]] && continue
  report "$line: the Application Scripts folder may be looked up only in $scripts_file (ADR 0042 §3)"
done < <(code_grep '(^|[^]A-Za-z0-9_)?!])\.applicationScriptsDirectory\b|SearchPathDirectory\.applicationScriptsDirectory|NSApplicationScriptsDirectory')

if [[ -f "$scripts_file" ]]; then
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    report "$scripts_file:$line: $scripts_file must not use a write API (ADR 0042 §3 rule vii)"
  done < <(grep -nE -e 'write\(|createFile|createDirectory|moveItem|copyItem|removeItem|replaceItem|setAttributes|FileHandle\(forWriting|forUpdating|O_WRONLY|O_RDWR|O_CREAT|chmod|rename\(|unlink\(' "$scripts_file" || true)
fi

echo "---"
if [[ "$violations" -eq 0 ]]; then
  echo "check-imports: clean (0 violations)"
  exit 0
fi
echo "check-imports: ${violations} violation(s)"
exit 1
