#!/usr/bin/env bash
# seed-component-issues.sh — create one GitHub issue per component row in
# docs/DESIGN.md §12 (the Phase 1 component table).
#
# Labeling rule (documented here, kept intentionally simple):
#   - every issue gets: component, phase:1
#   - pkg:<Package> defaults to pkg:FlowUI (DESIGN §12: "All live in
#     Packages/FlowUI unless noted"), UNLESS the row's "Depends on" column
#     names FlowEngine, FlowStore, or DeviceKit by name, in which case that
#     package's label is used instead (e.g. row 29 DataTab depends on
#     "FlowStore" -> pkg:FlowStore).
#   - good first issue is added for every ★ row.
#   - canvas is added for rows 1-8 (the CanvasView/NodeLayer/EdgeLayer stack).
#
# Usage: scripts/seed-component-issues.sh [--apply] [--repo <owner/repo>] [--help]
#
# Default is --dry-run: prints every issue's title and labels, plus a count
# summary, and creates nothing. Pass --apply to actually create issues via
# `gh issue create`; issues whose title already exists (checked via
# `gh issue list --search`) are skipped so this script is safe to re-run.

set -euo pipefail

apply=0
repo=""

usage() {
  cat <<'EOF'
Usage: scripts/seed-component-issues.sh [--apply] [--repo <owner/repo>] [--help]

Creates one GitHub issue per component row in docs/DESIGN.md §12.

  --apply              Actually create issues via `gh issue create` (default: dry-run).
  --repo <owner/repo>  Target repo (default: gh's inferred current repo).
  --help               Show this help.

Dry-run (default) prints every issue's title and labels and a summary count;
it does not call gh and creates nothing. --apply skips any title that already
exists in the repo (via `gh issue list --search`), so re-running is safe.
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
design_file="$root/docs/DESIGN.md"

if [[ ! -f "$design_file" ]]; then
  echo "error: $design_file not found" >&2
  exit 1
fi

repo_args=()
if [[ -n "$repo" ]]; then
  repo_args=(--repo "$repo")
fi

records_file="$(mktemp)"
trap 'rm -f "$records_file"' EXIT

# Parse the docs/DESIGN.md §12 component table (a stdlib-only line parser —
# no PyYAML/markdown dependency, the table shape is fixed) and emit one
# record per component, fields separated by \x1f (unit separator) and
# records separated by \x00, so the bash loop below never needs to worry
# about newlines inside a body. Written to a file (not captured via a
# command substitution) because `$(...)` strips embedded NUL bytes.
python3 - "$design_file" > "$records_file" <<'PYEOF'
import re
import sys

US = "\x1f"
NUL = "\x00"

path = sys.argv[1]
with open(path, encoding="utf-8") as handle:
    lines = handle.readlines()

# Isolate the "## 12. Component list for Phase 1" section.
start = None
end = len(lines)
for i, line in enumerate(lines):
    if line.strip() == "## 12. Component list for Phase 1":
        start = i
        continue
    if start is not None and i > start and line.startswith("## "):
        end = i
        break
if start is None:
    sys.stderr.write("error: could not find '## 12. Component list for Phase 1' in DESIGN.md\n")
    sys.exit(1)

section_re = re.compile(r"§(\d+)")
rows = []
for line in lines[start:end]:
    line = line.rstrip("\n")
    if not line.startswith("|"):
        continue
    cells = [c.strip() for c in line.split("|")]
    # A real row is: '', '#', Component, Scope, Depends on, ''  -> 6 parts.
    if len(cells) != 6:
        continue
    number_cell = cells[1]
    if not number_cell.isdigit():
        continue  # header row or separator row
    number = int(number_cell)
    component_raw = cells[2]
    scope = cells[3]
    depends_on = cells[4]
    rows.append((number, component_raw, scope, depends_on))

if not rows:
    sys.stderr.write("error: no component rows parsed from DESIGN.md §12\n")
    sys.exit(1)

BACKTICK = chr(96)  # avoid a lone literal backtick inside this heredoc

for number, component_raw, scope, depends_on in rows:
    name = component_raw.replace(BACKTICK, "").strip()
    is_star = "★" in component_raw  # ★

    labels = ["component", "phase:1"]

    package = "FlowUI"
    for candidate in ("FlowEngine", "FlowFormat", "FlowStore", "DeviceKit"):
        if candidate in depends_on:
            package = candidate
            break
    labels.append(f"pkg:{package}")

    if is_star:
        labels.append("good first issue")
    if 1 <= number <= 8:
        labels.append("canvas")

    sections = sorted({int(m) for m in section_re.findall(scope)})
    spec_lines = ["docs/DESIGN.md §12 (component table)"]
    spec_lines += [f"docs/DESIGN.md §{s}" for s in sections]

    depends_text = depends_on if depends_on and depends_on != "—" else "None"

    body_lines = [
        "## Scope",
        "",
        scope,
        "",
        "## Depends on",
        "",
        depends_text,
        "",
        "## Spec",
        "",
    ]
    body_lines += [f"- {s}" for s in spec_lines]
    body_lines += [
        "",
        "## Definition of done",
        "",
        "- [ ] Implements the scope described above",
        f"- [ ] `swift test` passes for the owning package (`Packages/{package}`)",
        "- [ ] `swiftformat .` and `swiftlint --strict` are clean",
        "- [ ] DESIGN.md rules honored (tokens, spacing, motion, accessibility)",
        "- [ ] Screenshots attached to the PR for any UI-visible change",
    ]
    body = "\n".join(body_lines)

    title = f"Component {number}: {name}"
    label_csv = ",".join(labels)
    sys.stdout.write(title + US + label_csv + US + body + NUL)
PYEOF

if [[ ! -s "$records_file" ]]; then
  echo "error: no component records parsed" >&2
  exit 1
fi

existing=""
if [[ "$apply" -eq 1 ]]; then
  existing="$(gh issue list "${repo_args[@]}" --state all --search "Component" --limit 500 --json title -q '.[].title' 2>/dev/null || true)"
fi

total=0
star=0
created=0
skipped=0

while IFS= read -r -d '' record; do
  title="${record%%$'\x1f'*}"
  rest="${record#*$'\x1f'}"
  label_csv="${rest%%$'\x1f'*}"
  body="${rest#*$'\x1f'}"

  total=$((total + 1))
  case "$label_csv" in
    *"good first issue"*) star=$((star + 1)) ;;
  esac

  if [[ "$apply" -eq 1 ]]; then
    if grep -Fxq "$title" <<<"$existing"; then
      echo "skip (exists): $title"
      skipped=$((skipped + 1))
      continue
    fi
    echo "creating: $title"
    label_args=()
    IFS=',' read -r -a label_list <<<"$label_csv"
    for label in "${label_list[@]}"; do
      label_args+=(--label "$label")
    done
    gh issue create "${repo_args[@]}" --title "$title" --body "$body" "${label_args[@]}"
    created=$((created + 1))
  else
    echo "DRY-RUN  ${title}  [${label_csv}]"
  fi
done < "$records_file"

echo "---"
if [[ "$apply" -eq 1 ]]; then
  echo "seed-component-issues: ${created} created, ${skipped} skipped (already existed), ${total} total (${star} good-first-issue)"
else
  echo "seed-component-issues: dry-run — ${total} issue(s) would be created (${star} good-first-issue) (pass --apply to execute)"
fi
