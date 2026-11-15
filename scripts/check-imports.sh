#!/usr/bin/env bash
# check-imports.sh — enforce the PRD §5.1 / ADR 0016 import-layering rules.
#
# Rules enforced:
#   (i)   `import HomeKit` may appear only under
#         Packages/DeviceKit/Sources/HomeKitAdapter/ (PRD §5.1).
#   (ii)  Packages/FlowEngine/Sources and Packages/FlowFormat/Sources are pure Swift:
#         no UIKit / AppKit / SwiftUI / HomeKit / GRDB / Combine imports (PRD §5.1).
#   (iii) Only Packages/FlowUI (and App/, which this script does not restrict) may
#         import SwiftUI / UIKit / AppKit — every other package under Packages/*/Sources
#         must not (PRD §5.1).
#   (iv)  `import HomeKitAdapter` may appear only under App/, the composition root
#         (PRD §5.1).
#   (v)   No shelling out: `Process(` / `NSTask` may not appear in any Swift file under
#         Packages/ or App/ (PRD §5.4).
#   (vi)  `import LocalAuthentication` may appear only under App/Sereno/, the host that
#         presents the Touch ID confirmation (ADR 0038 §4).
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
  - FlowEngine and FlowFormat stay pure Swift (no UI/Charts/HomeKit/GRDB/Combine imports)
  - only FlowUI (of the packages) may `import SwiftUI`/`UIKit`/`AppKit`/`Charts`
  - FlowServices may import Network/UserNotifications/Security but never GRDB (use FlowStore) or HomeKit
  - only App/ may `import HomeKitAdapter`
  - no `Process(`/`NSTask` (no shelling out) anywhere under Packages/ or App/
  - only App/Sereno/ may `import LocalAuthentication` (the Touch ID confirmation, ADR 0038)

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
for dir in Packages/FlowEngine/Sources Packages/FlowFormat/Sources; do
  [[ -d "$dir" ]] || continue
  while IFS= read -r line; do
    [[ -z "$line" ]] && continue
    report "$line: purity violation — $dir must stay pure Swift (no UIKit/AppKit/SwiftUI/Charts/HomeKit/GRDB/Combine) (PRD §5.1)"
  done < <(grep -rn --include='*.swift' -E '^[[:space:]]*import[[:space:]]+(UIKit|AppKit|SwiftUI|Charts|HomeKit|GRDB|Combine)\b' "$dir" 2>/dev/null || true)
done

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

# --- (v) no shelling out -----------------------------------------------------
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  report "$line: shelling out is forbidden (PRD §5.4) — no 'Process(' or 'NSTask'"
done < <(grep -rn --include='*.swift' -e 'Process(' -e 'NSTask' Packages App 2>/dev/null || true)

# --- (vi) `import LocalAuthentication` only under App/Sereno/ ------------------
while IFS= read -r line; do
  [[ -z "$line" ]] && continue
  file="${line%%:*}"
  case "$file" in
    App/Sereno/*) continue ;;
  esac
  report "$line: 'import LocalAuthentication' is only allowed under App/Sereno/, the host (ADR 0038 §4)"
done < <(grep -rn --include='*.swift' -E '^[[:space:]]*import[[:space:]]+LocalAuthentication\b' Packages App 2>/dev/null || true)

echo "---"
if [[ "$violations" -eq 0 ]]; then
  echo "check-imports: clean (0 violations)"
  exit 0
fi
echo "check-imports: ${violations} violation(s)"
exit 1
