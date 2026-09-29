# Fixtures

Fixtures for the `.flow.json` export format (PRD §10, ADR 0009). The JSON Schema they validate
against lives at `Packages/FlowFormat/Sources/FlowFormat/Schema/flow.v1.schema.json`.

## Files

- **`sample-flow.flow.json`** — the 10-step "Evening motion lights" Flow from
  `mockups/shared/sample-flow.js` (the PRD §4.2 exit-criterion Flow), converted by hand into the
  `.flow.json` export shape: hyphenated mockup slugs rewritten to the shared `[a-z][a-z0-9_]*`
  grammar, `device_id` values replaced with symbolic `$device.<ref>` references resolved through
  `device_refs`, and the `openweather_key` credential resolved through `credential_refs`. Raw
  `homekit:` device IDs never appear in it (0 occurrences — see Verification below).

- **`devices.json`** — the 14-device `DEVICES` array from `mockups/shared/sample-flow.js`,
  reproduced as-is under `{ "devices": [...] }`. This is a *simulator snapshot*, not an export, so
  it intentionally keeps raw `homekit:<accessory-UUID>:<service-UUID>` device IDs (14 occurrences,
  one per device).

- **`perf-500x800.flow.json`** — the committed performance fixture required by PRD §11.11 (500
  nodes / 800 edges, measured for 120 Hz-smooth pan/zoom). Generated, not hand-written — see
  Regenerating below.

## Regenerating the perf fixture

```
python3 scripts/flow-fixtures.py gen --nodes 500 --edges 800 --seed 1 --out Fixtures/perf-500x800.flow.json
```

Deterministic for a given `--seed`: re-running with the same arguments reproduces the file
byte-for-byte. Nodes are laid out in layers (layer 0 = triggers; later layers ~12 nodes each,
positioned on the DESIGN.md §5 auto-layout grid: 340 pt column pitch, 140 pt row pitch) and wired
into a DAG (every non-trigger node gets one mandatory incoming edge from an earlier layer, then
random forward edges are added, including a few using the `error` port, until the edge count
matches `--edges`). The generator fails loudly if the requested `--edges` count is structurally
impossible for the requested `--nodes`.

## Checking a fixture

```
python3 scripts/flow-fixtures.py check Fixtures/sample-flow.flow.json
python3 scripts/flow-fixtures.py check Fixtures/perf-500x800.flow.json
```

`check` is a structural validator independent of the JSON Schema: slug grammar, unique action
slugs, edge references and port validity (triggers: `default` only; `condition`: `true`/`false`/
`error`; other actions: `default`/`error`), no edges into triggers, no self-edges, no duplicate
edges, `return_action` (when present) names an existing action, no `homekit:` substring anywhere
in the document, and a DAG check (cycles are reported as errors, not silently accepted). It prints
action counts by type, edge counts by port, and the number of topological layers. If the
`jsonschema` package happens to be installed, `check` additionally validates against
`flow.v1.schema.json` and says so; if it isn't installed, `check` prints one line saying schema
validation was skipped and continues (it never installs anything).

Both fixtures above pass `check` clean.
