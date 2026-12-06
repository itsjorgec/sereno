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

- **`databases/pre-homes-v012.sql`** — a whole Sereno database at schema v012, the last one before
  [ADR 0041](../docs/adr/0041-multiple-homes.md)'s `v013_homes`, as `sqlite3 .dump` text (the `sqlite_sequence` lines
  dropped). A runtime with no homes wrote it over this folder's `devices.json` devices: six Flows (a sunset lamp in Home
  A, a Beach House motion Flow that calls `notify_all` through Send to Flow, a Webhook → Approval Flow with its run
  waiting on a Mac question, an `"any"` motion Flow, a disabled draft), their versions, a finished run, a dashboard and
  Settings › General's location. `HomesMigrationTests` checks its schema is exactly v012's; the FlowServices
  `HomesUpgradeTests` open it with the two-home simulator (the PRD §9.2 fixture-database test for v013). Invented data
  only; never regenerate it from a real database.

- **`devices.json`** — the 14-device `DEVICES` array from `mockups/shared/sample-flow.js`,
  reproduced under `{ "devices": [...] }`, plus five invented devices for capability set v2
  (ADR 0034, wave CS.3), 19 in all. This is a *simulator snapshot*, not an export, so it
  intentionally keeps raw `homekit:<accessory-UUID>:<service-UUID>` device IDs (19 occurrences,
  one per device). `Packages/DeviceKit/Tests/DeviceKitTests/Resources/devices.json` is the same
  data in compact formatting; edit both together.

  Homes ([ADR 0041](../docs/adr/0041-multiple-homes.md)): a top-level `homes` list with two invented homes, "Home A"
  (`0A000000-…-00000000000A`, primary) and "Beach House" (`0B000000-…-00000000000B`, `is_administrator: false`, a
  shared home), and a `home` id on every device. The 19 devices above are in Home A; Beach House adds two more, 21 in
  all: a second **Living Room Lamp** (`…-0000000000B1`, `on_off`, `brightness`; the same name as Home A's lamp) and
  **Deck Motion** (`…-0000000000B2`, `motion`). `SimulatedBackend(snapshotData:)` reads both keys, so the FlowServices
  runtime tests and the FlowUI previews see two homes. The DeviceKit test copy has no homes yet (19 devices).

  | Device | Room | Type | Capabilities |
  |---|---|---|---|
  | Bedroom Fan | Bedroom | `fan` | `on_off`, `fan_speed`, `fan_direction` (read-only on this device: `read_only_capabilities`), `oscillate`; `fan_speed` steps 0 / 25 / 50 / 75 / 100 (`capability_ranges`) |
  | Hallway Thermostat | Hallway | `thermostat` | `temperature`, `target_temperature`, `thermostat_mode`, `thermostat_state`, `target_humidity`; `target_temperature` step 0.5 °C |
  | Study Blind | Study | `window_covering` | `position`, `percent_open`, `position_state`, `obstruction_detected`; `position` step 1 |
  | Home Security | Entry | `security_system` | `security_system` |
  | Kitchen CO Sensor | Kitchen | `sensor` | `carbon_monoxide`, `carbon_monoxide_level`, `low_battery` |

  Change to an existing entry: the Nursery Humidifier's 0xCA characteristic was a
  `custom(000000CA-…)` capability with a `capability_names` entry; it is now `humidifier_threshold`
  with the value `45`.

  Custom characteristics for capability aliases ([ADR 0037](../docs/adr/0037-custom-capability-aliases.md)): the TV
  Plug reports two Eve-style vendor characteristics, `custom(E863F10D-079E-48FF-8F27-9C2605A29F52)` (consumption,
  `42.6`, no HomeKit name, so it reads "Characteristic E863F10D" until named) and
  `custom(E863F10C-079E-48FF-8F27-9C2605A29F52)` (total consumption, `12.84`, HomeKit name "Total Consumption" in
  `capability_names`). Aliases are not part of the snapshot: tests install them with `DeviceHub.setCapabilityAliases`.

- **`perf-500x800.flow.json`** — the committed performance fixture required by PRD §11.11 (500
  nodes / 800 edges, measured for 120 Hz-smooth pan/zoom). Generated, not hand-written — see
  Regenerating below.

## samples/

`samples/` holds importable sample Flows (D-69). Each one imports with no device mapping sheet and, like every import,
starts disabled (`FlowImporter` sets `enabled: false`; it is importer behaviour, not a document field).

- **`humidity-history.flow.json`** — "Humidity history": `capture_humidity` (Device Event, `device_id: "any"`,
  `humidity`, changed) → `store_reading` (Store, table `humidity`, one row per event with `device_id`, `device`,
  `room`, `value` rounded to one decimal and `observed_at`). It captures every humidity sensor in the house, including
  ones paired later. The Store config has no column declaration key: `room`, `value` and `observed_at` become indexed
  generated columns of `user_humidity` from the first row (PRD §9.3).

- **`humidity-sampler.flow.json`** — "Humidity sampler" ([ADR 0033 §7](../docs/adr/0033-device-action-modes.md)):
  `every_30_minutes` (Schedule, `interval` `30m`) → `get_humidity` (Device Action, `mode: get`, `humidity`,
  `device_id: "any"`) → `store_readings` (Store, table `humidity`, `each: {{ get_humidity.readings }}`, one row per
  reading with the same five columns as Humidity history, from `item`). It writes a time-regular row per sensor into
  the same `user_humidity` table, so averages weight time rather than changes. A sensor that does not answer stores a
  row whose `value` is NULL, which `avg`, `min` and `max` skip; there is no `stale` column.

- **`eve-energy.capability_aliases.json`** — a `sereno.capability_aliases` document ([ADR 0037 §6](../docs/adr/0037-custom-capability-aliases.md)):
  five invented characteristic UUIDs and names (a number with a unit, a toggle, a list, a number treated as
  Temperature, a hidden text). It is not a Flow and is not imported from the Flows list; it is the byte-for-byte export
  `CapabilityAliasesDocumentTests.fixtureIsTheAppsOwnExport` checks, and it validates clean with `sereno-validate`.

To use either Flow: File › Import… (or drop the file on the window), review, then enable the Flow. Both serve the three
dashboard queries in [ADR 0032 §4](../docs/adr/0032-sensor-history-rollups.md) (whole-home average, average per
room, hourly average per room over `user_humidity`).
`BundledSamplesTests` loads every file here through the importer and validator; `HumiditySamplerTests`
(FlowServices) runs the sampler end to end on `SimulatedBackend`.

## scripts/

`scripts/` holds files shaped like the ones a user places in Sereno's scripts folder for Run Command
([ADR 0042](../docs/adr/0042-run-command.md)); tests read them as bytes and never run them. Map:
[`scripts/README.md`](scripts/README.md).

- **`scripts/ookla_speedtest`** — the ADR 0042 §12 speed-test wrapper (`output = json`, `timeout = 120`, an optional
  `server_id` passed as `--server-id=<n>`), mode 755. The skill example
  `.claude/skills/sereno-flows/references/examples/isp-speed-sample.flow.json` runs it; FlowFormat
  `RunCommandDocumentTests` builds its catalog from it.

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

## Runner fixtures

`Fixtures/runner/` holds small, hand-written Flows (3-4 actions each, symbolic `$device.` refs only) that
the FlowEngine runner tests load. Each one exercises one rule from ADR 0023, and the relevant action's
`notes` field states what the test expects. All pass `scripts/flow-fixtures.py check`.

| File | Rule exercised |
|------|----------------|
| `fan-out.flow.json` | One trigger, three Transforms on the same `default` port: three sibling executions (ADR 0023 §1). |
| `fan-in.flow.json` | Two Transforms into one Notify: the Notify runs twice, once per arriving event (§1). |
| `condition-branches.flow.json` | Condition `{{ trigger.value }} >= 70`: only the `true` or only the `false` successor runs. |
| `error-port.flow.json` | HTTP Request fails with `on_error: stop`: the `error` successor runs, the `default` successor does not (§3). |
| `error-continue.flow.json` | Same shape with `on_error: continue`: both the `error` and `default` successors run (§3). |
| `retry.flow.json` | Device Action with `on_error: retry`, `retry: {count: 2, backoff: fixed}`: up to three attempts, then the successor (§3). |
| `send-to-flow.flow.json` + `send-to-flow-child.flow.json` | Parent `send_to_flow` in `wait` mode; the child marks `summarize` as its `return_action`. Load both. |
| `delay.flow.json` | Delay `duration: "2s"`: the successor waits for the duration. |
| `template-context.flow.json` | Context roots `trigger`, `flow`, `now`, `env`, an upstream slug, and an off-path slug that resolves to `null` (PRD §8). |

```
python3 scripts/flow-fixtures.py check Fixtures/runner/*.flow.json
```

## End-to-end fixtures

- **`e2e/lamp-notify.flow.json`** — the slice-5 acceptance Flow: a Device Event on a mapped lamp
  (`$device.lamp`, `on_off` changed) → Notify. Run it against a real Home with
  `open -n <Sereno.app> --args --runtime-console --run-fixture Fixtures/e2e/lamp-notify.flow.json --map-device lamp=<device id> --enable-fixture`
  (launch through `open`; a shell-exec'd Catalyst app is blocked by TCC, see PLAN "Open items surfaced in slice 4").
  The fixture flags exist in Debug builds only, and the fixture is saved disabled unless `--enable-fixture` is passed.
