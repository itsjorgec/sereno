#!/usr/bin/env bash
# sync-labels.sh — sync GitHub labels from .github/labels.yml via the `gh` CLI.
#
# .github/labels.yml is the single source of truth for labels (also consumed by
# .github/workflows/labels.yml via crazy-max/ghaction-github-labeler@v5 on push
# to main). This script is the local equivalent, for use before a remote exists
# or to sync outside CI.
#
# Usage: scripts/sync-labels.sh [--apply] [--repo <owner/repo>] [--help]
#
# Default is --dry-run: prints every label's name/color/description and does
# not touch GitHub. Pass --apply to actually create/update labels via
# `gh label create` / `gh label edit`. This script never deletes labels.

set -euo pipefail

apply=0
repo=""

usage() {
  cat <<'EOF'
Usage: scripts/sync-labels.sh [--apply] [--repo <owner/repo>] [--help]

Syncs GitHub labels from .github/labels.yml using the gh CLI.

  --apply              Actually create/update labels (default: dry-run, prints only).
  --repo <owner/repo>  Target repo (default: gh's inferred current repo).
  --help               Show this help.

This script only creates missing labels and updates the color/description of
existing ones. It never deletes a label.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --apply)
      apply=1
      shift
      ;;
    --repo)
      repo="${2:?--repo requires <owner/repo>}"
      shift 2
      ;;
    --help)
      usage
      exit 0
      ;;
    *)
      echo "unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
labels_file="$root/.github/labels.yml"

if [[ ! -f "$labels_file" ]]; then
  echo "error: $labels_file not found" >&2
  exit 1
fi

repo_args=()
if [[ -n "$repo" ]]; then
  repo_args=(--repo "$repo")
fi

# Parse the simple `- name / color / description` list in labels.yml with a
# small stdlib-only line parser (no PyYAML dependency — the file's shape is
# fixed and simple) and emit tab-separated rows: name, color, description.
parsed="$(python3 - "$labels_file" <<'PYEOF'
import sys


def unquote(value):
    value = value.strip()
    if len(value) >= 2 and value[0] == value[-1] and value[0] in ("'", '"'):
        return value[1:-1]
    return value


path = sys.argv[1]
records = []
current = None
with open(path, encoding="utf-8") as handle:
    for raw_line in handle:
        line = raw_line.rstrip("\n")
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if line.startswith("- name:"):
            if current is not None:
                records.append(current)
            current = {"name": unquote(line.split(":", 1)[1]), "color": "", "description": ""}
        elif stripped.startswith("color:") and current is not None:
            current["color"] = unquote(stripped.split(":", 1)[1])
        elif stripped.startswith("description:") and current is not None:
            current["description"] = unquote(stripped.split(":", 1)[1])
if current is not None:
    records.append(current)

for record in records:
    if not record["name"] or not record["color"]:
        sys.stderr.write(f"warning: skipping malformed record: {record!r}\n")
        continue
    sys.stdout.write(f"{record['name']}\t{record['color']}\t{record['description']}\n")
PYEOF
)"

if [[ -z "$parsed" ]]; then
  echo "error: no labels parsed from $labels_file" >&2
  exit 1
fi

existing=""
if [[ "$apply" -eq 1 ]]; then
  existing="$(gh label list "${repo_args[@]}" --limit 200 --json name -q '.[].name' 2>/dev/null || true)"
fi

count=0
while IFS=$'\t' read -r name color description; do
  [[ -z "$name" ]] && continue
  count=$((count + 1))
  if [[ "$apply" -eq 1 ]]; then
    if grep -Fxq "$name" <<<"$existing"; then
      echo "editing:  $name"
      gh label edit "$name" "${repo_args[@]}" --color "$color" --description "$description"
    else
      echo "creating: $name"
      gh label create "$name" "${repo_args[@]}" --color "$color" --description "$description"
    fi
  else
    printf 'DRY-RUN  name=%-20s color=%-7s description=%s\n' "$name" "$color" "$description"
  fi
done <<<"$parsed"

echo "---"
if [[ "$apply" -eq 1 ]]; then
  echo "sync-labels: applied ${count} label(s)"
else
  echo "sync-labels: dry-run — ${count} label(s) would be synced (pass --apply to execute)"
fi
