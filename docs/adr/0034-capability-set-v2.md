# 0034. Capability set v2: 29 standard capabilities for fans, climate, coverings, security, water and air

- Status: Accepted
- Date: 2026-11-06
- Deciders: Jorge (owner's decisions, 2026-11-06); orchestrator (Claude Fable 5.1)
- PRD: §12 (edited 2026-11-06, see "PRD edit"), §7.1 T1, §7.2 A2, §11.9; DESIGN §10; ADR 0025 §1, ADR 0030,
  ADR 0033

## Context

PRD §12 makes `Capability` a closed enum, and ADR 0025 §1 fixed the HomeKit mapping at 23 characteristics
behind 20 capabilities, six of them writable (D-31). Everything else surfaces as `custom("<UUID>")`, read-only
(`HomeKitMapping.bindings(for:)`; `HAPBinding.writeCharacteristics` is empty for a custom). An audit of Apple's
HomeKit headers against the code (2026-11-06; 47 service types, 139 characteristic types) found three things
that make the set too small for the Flows the product is meant to run:

1. **A fan's speed cannot be set.** Rotation Speed (0x29) is `custom`, so a Flow can watch it but never write it;
   the same holds for every thermostat set-point and mode, every blind, and a security system's arming state.
   `docs/PLAN.md` "Open items surfaced in slice 4" has carried "fan speed … surface as `custom`" since 2026-09-30.
2. **A carbon monoxide alarm is invisible as such.** The CO sensor service has a type (`HAPService.carbonMonoxide`),
   but CO Detected (0x69) and CO Level (0x90) are unmapped, so the alarm is an "Other characteristic" with no
   boolean, no words and no glyph.
3. **ADR 0025 §1 and the code disagree on covering positions.** The ADR lists "TargetPosition/CurrentPosition" as
   mapped; the code keeps them `custom` and says so (`HomeKitMapping.swift` rule 5, `Packages/DeviceKit/CLAUDE.md`
   "Gotchas"). `target_position` / `current_position` are the garage door's enums, and no percentage position
   exists. By the repo rule the ADR wins, so the ADR is corrected here rather than the code quietly kept.

Every proposed capability fits an existing `Capability.ValueKind` (boolean, number with unit, enumeration), and
every codec exists (`HAPValueCodec.labels`, `.boolean(writesAsNumber:)`, `.passthrough`). What changes is the
closed list, which PRD §12 said could not change; the owner approved the PRD edit below on 2026-11-06.

## Decision

Grow `Capability` from 20 to 49 standard capabilities in one release: the 29 "now" rows of the audit, 14 of them
writable, so writable capabilities go from 6 to 20 (supersedes D-31; D-109). Keep every existing slug, value and
meaning unchanged. Rewrite stored references to the characteristics that move from `custom(<UUID>)` to a standard
slug once, in a FlowStore migration, with a run-time fallback for what the migration cannot see.

### 1. Names follow Apple Home (D-110)

Display names and enumeration words use the words the Apple Home app shows wherever Home has a word; the slug is
the snake_case of the display name, with the device noun kept where a bare word would be ambiguous across the
picker ("Fan speed", not "Speed": Home shows "Speed" inside a fan's card, Sereno lists capabilities of every
device type side by side, and `CapabilityDisplayTests` requires unique names). Where I could not confirm Home's
word, the table says so and takes the closest: Home's status words for a fan's direction, the humidifier
thresholds, the position state of a blind and the VOC reading were not checked against a running Home.

### 2. The 29 new capabilities

Kinds: `boolean`, `number(unit, min, max)`, `enumeration([...])`. W = writable. Codec names are
`HAPValueCodec` cases (`HomeKitValues.swift`); `labels [a, b, …]` lists the HAP integer values 0, 1, … in order.
Scope "any" means the characteristic maps wherever it appears (no `HomeKitMapping.scopes` entry).

| Slug | Display name | Kind | W | HAP characteristic(s) and codec | Service scope |
|---|---|---|---|---|---|
| `fan_speed` | Fan speed | number %, 0–100 | W | 0x29 Rotation Speed, `passthrough`, snapped to `metadata.stepValue` on write (§6) | any (Fan, Fan v2, Air Purifier, Heater-Cooler, Humidifier) |
| `fan_direction` | Fan direction | enum `clockwise`, `counter_clockwise` | W | 0x28 Rotation Direction, `labels [clockwise, counter_clockwise]` (HomeKit's own value names; Home's wording unverified) | any |
| `oscillate` | Oscillate | boolean ("On" / "Off") | W | 0xB6 Swing Mode, `boolean(writesAsNumber: true)` | any |
| `fan_mode` | Fan mode | enum `manual`, `auto` | W | 0xBF Target Fan State, `labels [manual, auto]`; also 0xA8 Target Air Purifier State, `labels [manual, auto]` (same values, same meaning) | any |
| `target_temperature` | Target temperature | number °C, 10–38 | W | 0x35 Target Temperature, `passthrough`, clamped to metadata | any (Thermostat) |
| `thermostat_mode` | Thermostat mode | enum `off`, `heat`, `cool`, `auto` | W | 0x33 Target Heating Cooling State, `labels [off, heat, cool, auto]`; also 0xB2 Target Heater-Cooler State, `labels [auto, heat, cool]` (§5: `off` is not writable there) | any (Thermostat, Heater-Cooler) |
| `thermostat_state` | Thermostat state | enum `off`, `idle`, `heating`, `cooling` | — | 0x0F Current Heating Cooling State, `labels [off, heating, cooling]`; 0xB1 Current Heater-Cooler State, `labels [off, idle, heating, cooling]` | any |
| `heating_threshold` | Heating threshold | number °C, 0–25 | W | 0x12 Heating Threshold Temperature, `passthrough`, clamped | any (Thermostat, Heater-Cooler) |
| `cooling_threshold` | Cooling threshold | number °C, 10–35 | W | 0x0D Cooling Threshold Temperature, `passthrough`, clamped | any |
| `target_humidity` | Target humidity | number %, 0–100 | W | 0x34 Target Relative Humidity, `passthrough` | any (Thermostat) |
| `humidifier_threshold` | Humidifier threshold | number %, 0–100 | W | 0xCA Relative Humidity Humidifier Threshold, `passthrough` (Home's label unverified) | any (Humidifier-Dehumidifier) |
| `dehumidifier_threshold` | Dehumidifier threshold | number %, 0–100 | W | 0xC9 Relative Humidity Dehumidifier Threshold, `passthrough` (Home's label unverified) | any |
| `humidifier_mode` | Humidifier mode | enum `auto`, `humidify`, `dehumidify` | W | 0xB4 Target Humidifier-Dehumidifier State, `labels [auto, humidify, dehumidify]` | any |
| `humidifier_state` | Humidifier state | enum `off`, `idle`, `humidifying`, `dehumidifying` | — | 0xB3 Current Humidifier-Dehumidifier State, `labels [off, idle, humidifying, dehumidifying]` | any |
| `position` | Position | number %, 0–100 | W | 0x7C Target Position, `passthrough`, read and written (§5) | Window Covering, Door, Window |
| `percent_open` | Percent open | number %, 0–100 | — | 0x6D Current Position, `passthrough` (Home reads "N% Open") | Window Covering, Door, Window |
| `position_state` | Position state | enum `closing`, `opening`, `stopped` | — | 0x72 Position State, `labels [closing, opening, stopped]` (Home's words unverified) | Window Covering, Door, Window |
| `obstruction_detected` | Obstruction detected | boolean ("Obstructed" / "Clear") | — | 0x24 Obstruction Detected, `boolean(writesAsNumber: false)` | any (Garage Door, Window Covering, Door, Window) |
| `security_system` | Security system | enum `home`, `away`, `night`, `off`, `triggered` | W | reads 0x66 Current Security System State, `labels [home, away, night, off, triggered]`; writes 0x67 Target Security System State, `labels [home, away, night, off]`; `triggered` is report-only (§5) | Security System |
| `carbon_monoxide` | Carbon monoxide | boolean ("CO detected" / "Clear") | — | 0x69 Carbon Monoxide Detected, `boolean(writesAsNumber: true)` | any (CO sensor) |
| `carbon_monoxide_level` | Carbon monoxide level | number ppm | — | 0x90 Carbon Monoxide Level, `passthrough` | any |
| `co2_detected` | CO₂ detected | boolean ("CO₂ detected" / "Clear") | — | 0x92 Carbon Dioxide Detected, `boolean(writesAsNumber: true)` | any (CO₂ sensor) |
| `tampered` | Tampered | boolean ("Tampered" / "OK") | — | 0x7A Status Tampered, `boolean(writesAsNumber: true)` | any |
| `fault` | Fault | boolean ("Fault" / "OK") | — | 0x77 Status Fault, `boolean(writesAsNumber: true)` | any |
| `low_battery` | Low battery | boolean ("Low" / "OK") | — | 0x79 Status Low Battery, `boolean(writesAsNumber: true)` | any (Battery, and sensors that carry it alone) |
| `in_use` | In use | boolean ("In use" / "Not in use") | — | 0xD2 In Use, `boolean(writesAsNumber: true)` | any (Valve, Irrigation System) |
| `pm2_5` | PM2.5 | number µg/m³ | — | 0xC6 PM2.5 Density, `passthrough` | any (Air Quality) |
| `pm10` | PM10 | number µg/m³ | — | 0xC7 PM10 Density, `passthrough` | any |
| `voc` | VOC | number µg/m³ | — | 0xC8 VOC Density, `passthrough` (Home says "Volatile Organic Compounds"; shortened for the table cell) | any |

Naming notes. `carbon_monoxide` / `carbon_monoxide_level` spell the gas out as Home does; the existing `co2`
(the level) and the new `co2_detected` keep the short form the code already uses, so the two gases are not
spelled alike; accepted rather than renaming `co2`. `thermostat_mode` carries the Heater-Cooler's mode too: Home
shows the same "Mode" control (Heat / Cool / Auto) on both, and a Flow that says "Mode → Cool" should not care
which service is behind it. `percent_open` is the name chosen for the current position (the owner left it open);
`position` is what a Flow sets, `percent_open` what the blind reports.

### 3. Order inside `Capability.standard` (sets the Controls / Readings order and the sort rank)

Today's twenty stay in place, then the new ones in groups. This is the slug list verbatim:

```
on_off, brightness, color_temperature, color_hsb, temperature, humidity, motion, contact, occupancy, lock,
target_position, current_position, battery, power_state, air_quality, co2, light_level, leak, smoke, button,
fan_speed, fan_direction, oscillate, fan_mode,
target_temperature, thermostat_mode, thermostat_state, heating_threshold, cooling_threshold, target_humidity,
humidifier_threshold, dehumidifier_threshold, humidifier_mode, humidifier_state,
position, percent_open, position_state, obstruction_detected,
security_system, carbon_monoxide, carbon_monoxide_level, co2_detected, tampered, fault, low_battery,
in_use,
pm2_5, pm10, voc
```

`DeviceReadings` keeps `battery` last among readings; `low_battery` sorts beside it (after `battery`), which is
the one exception to the order above. Writable capabilities go to Controls, the rest to Readings, as today
(`DeviceReadingSort.holds`).

### 4. Device types, services and the Active characteristic

- New `DeviceType`s: `air_purifier` (service 0xBB, label "Air Purifier"), `heater_cooler` (0xBC, "Heater-Cooler"),
  `valve` (0xD0, "Valve"; also 0xCF Irrigation System, label "Irrigation", and 0xD7 Faucet, label "Faucet"), and
  `security_system` (0x7E, "Security System"). Each gets a descriptor in `HAPService` and a glyph in
  `DeviceLabels`. A `valve` type for a faucet or an irrigation controller is a simplification: the owner named
  three new types; a fourth and fifth are a one-line change if the Type column reads wrong.
- Active (0xB0) maps to `on_off` in Heater-Cooler, Air Purifier, Valve, Irrigation System and Faucet as well as
  Fan v2 and Humidifier (`HomeKitMapping.scopes`). A Television's Active stays `custom` until TVs get a type.
- Wi-Fi Router (0x20A) and Wi-Fi Satellite (0x20F) join `HAPService.informational`: they carry no user-facing
  state and otherwise surface as `.unknown` devices.
- `HAPService.capabilitiesByService` / `capabilities(forService:)` and `HAPTypesTests` are deleted: the only
  caller is the test (`grep` 2026-11-06), `HomeKitMapping` superseded it in slice 4.

### 5. Pairing rules

- **Split** (target written, current read, as the garage door; D-112): `position` writes and reads 0x7C,
  `percent_open` reads 0x6D. Motors take longer than the 5 s verify window, so a merged pair would report
  `verified: false` on every write; the garage precedent (`target_position` / `current_position`) is kept.
- **Merged like `lock`**: `security_system` reads 0x66 and writes 0x67 (`HomeKitMapping.binding(_:types:…)` gets
  a case beside `.lock`). `triggered` is report-only. An arming exit delay longer than 5 s yields `verified:
  false`, which a Flow can branch on (ADR 0025 §4); splitting into a target and a state capability was the
  alternative and is not taken, because the four writable words and the five readable ones are the same set plus
  one, exactly the lock's shape.
- **Heater-Cooler's mode inside `thermostat_mode`**: 0xB2 has no `off` (off is Active = 0, which is `on_off` on
  that device). On a Heater-Cooler the writable values of `thermostat_mode` are `heat`, `cool`, `auto`; a Flow
  that sets `off` there gets `invalid_value` with the message naming `on_off`. No concrete reason to split was
  found: a reading of `thermostat_mode` means the same on both services, and `thermostat_state` already carries
  both services' words. The per-device subset is where it belongs (next point).
- **Settable subsets live in DeviceKit**: one table, `Capability.writableValues(on device:)` (or the
  per-binding equivalent), replaces the two hand-written lock rules in FlowUI (`DeviceControls.writableOptions`,
  `CapabilityValueField.writableValues` / `reportOnlyValues`). Rows: `lock` → `secured`, `unsecured`;
  `security_system` → `home`, `away`, `night`, `off`; `thermostat_mode` on `heater_cooler` → `heat`, `cool`,
  `auto`. `Capability.validate` for a `set` checks against this subset, not the whole enumeration.
- **Per-device writability** honours HomeKit's flag: a binding's `writeCharacteristics` is the intersection of
  the capability's write set (`HomeKitMapping.writeCharacteristics`) and the characteristics whose snapshot has
  `isWritable` (`HAPCharacteristicSnapshot.isWritable`, filled by `HomeKitValueCoding`). A read-only
  implementation of a writable capability then shows "Read only" in the Devices view and fails a Device Action
  with `capability_not_writable`, instead of a HomeKit error after the write (D-113).

### 6. Values, units and rounding

- Temperatures (`temperature`, `target_temperature`, `heating_threshold`, `cooling_threshold`) are stored,
  templated, compared and written in °C, because HAP is °C. They are **displayed** in the unit the Mac's locale
  uses (°F in the US) in the Devices view (table and page, including the manual slider, which converts back on
  write) and in the `value_text` of events and notifications, with the unit always printed: "70.3 °F", "21.3 °C"
  (D-111). This changes `CapabilityValueFormatter`, which always writes "°C" today (`Capability.valueKind`
  unit, `unitSuffix`). The inspector's "Set to" field shows °C with the unit, because the number it edits is the
  one the Flow stores and the template beside it renders °C; whether it should also convert is an open question.
- Writes snap to the device's step: `HomeKitMapping.encode` rounds a `passthrough` number to
  `metadata.stepValue` (a 3-speed fan reports a step of 33.3) instead of the Brightness-only `rounded()` it has
  today, then clamps to the metadata range as now.
  A value within half a step of `maxValue` is written as `maxValue`, so a 33.3 step reaches 100: a 3-speed fan
  writes 0 / 33.3 / 66.6 / 100 (note 2026-11-07).
- Static bounds on the new set-points (`target_temperature` 10–38 °C, the thresholds 0–25 and 10–35 °C, the
  percentages 0–100) give the sliders a track; a device whose metadata is narrower still clamps on write, one
  whose metadata is wider cannot be driven past the static bound from a Flow until per-device ranges exist
  (deferred, §9).
- Note 2026-11-07: per-device ranges now exist. `Device.capabilityRanges` (`CapabilityRange`: min, max, step in the
  stored unit; coded `capability_ranges`, only when non-empty) is filled by `HomeKitMapping.ranges` from
  `HAPMetadata` (`minValue`, `maxValue`, `stepValue`, read from `HMCharacteristicMetadata.minimumValue`,
  `maximumValue`, `stepValue`) for every numeric `passthrough` capability; colour temperature gets kelvin bounds
  from the mired bounds and no step. The device page's sliders take the range, never past the static bounds,
  snap to the step with `CapabilityRange.snapped` (the rule of `HomeKitMapping.snap`) and draw a tick per step up
  to 20 (D-115); a temperature rounds to a display step from the device's step, so 20.8 °C reads 69.5 °F. A
  manual write is verified against the value `DeviceHub.write` returns, and a different number read back that is
  not the value before the write is "Rounded … by the device", not an error (D-114). Like
  `read_only_capabilities`, ranges are not stored in `devices_cache`: they come back with each HomeKit
  enumeration. Flow validation still uses the static bounds.
- Note 2026-11-09: the Flow editor's "Set to" slider uses the range too (the owner kept sliders as the control). It
  takes the device page's `SliderScale` for one device's range, or for several devices the range they share (the
  narrowest bounds and the coarsest step); "Any device" and a device that reports no range keep the static bounds
  and whole steps. A temperature's slider and number field read in the Mac's unit with or without a range (D-111
  note 2026-11-09, which answers the open question above): at the display step with a range, in whole display
  units with a one-decimal number without one. The Flow stores, templates and exports °C to one decimal. Flow
  validation still uses the static bounds.

### 7. Migration of stored `custom(<UUID>)` references

Once a characteristic is mapped, the device stops reporting `custom(<UUID>)` for it and every stored reference
to that slug goes stale: Device Event triggers answer "is not a capability of this device"
(`DeviceTriggerRegistration`), a `get` fails with `unsupported_capability`, the device event log's history splits
between two slugs, and a `device_log.excluded_capabilities` entry stops applying. The fix:

- **The table.** `Capability.legacyCustom` in DeviceKit (`Capability+Legacy.swift`): characteristic type UUID →
  the capability it now maps to, with the device types it applies to (`nil` for "any"). It is the mapping table
  of §2 read backwards and is tested to agree with `HomeKitMapping.capability(forCharacteristic:in:)`.
- **The FlowStore migration** (`v009_capability_aliases`), one pass, in one transaction: (a) `actions.config`
  of every `device_event` and `device_action` action, and the same actions inside `flow_versions.snapshot`:
  `capability` values of the form `custom(<UUID>)` are rewritten when the table has an entry for that UUID and
  the referenced device's `devices_cache.type` (for `device_ids[]` every device must agree; for `"any"` only an
  entry with no type restriction applies); (b) `device_state_log.capability`, joined on `devices_cache.type`;
  (c) the `device_log.excluded_capabilities` setting, for entries with no type restriction. What is not
  decidable is left as it is. The migration is a pure function `LegacyCapabilityRewrite.apply(db:)` so the
  recorder can run it again for one device (next point).
- **The gap the migration cannot see.** A Heater-Cooler, Air Purifier, Valve or Security System is cached as
  type `unknown` today, so the migration cannot tell its Active from a Television's. After the first HomeKit
  enumeration on the new build the device arrives with its new type; `DeviceEventRecorder.refreshDevices`
  (the `devices_cache` upsert) notices the type change from `unknown` and runs the same rewrite for that device.
- **The run-time fallback.** `DeviceTriggerRegistration` and `DeviceActionExecutor` resolve a `custom(<UUID>)`
  that the device no longer reports through `legacyCustom` and the device's live type before refusing it. This
  covers imports of older `.flow.json` documents and whatever the migration left.
- **Not rewritten:** SQL in dashboard panels and saved Data queries that filters `capability = 'custom(…)'`
  (ADR 0030's `builtin_device_events`). A release note lists the moved slugs. Downgrade to a build before this
  migration is not supported.

### 8. Compatibility and exports

- Old data on a new build: safe. Every existing slug parses (`Capability(string:)`), FlowFormat validates no
  slug, and the mapping of the twenty existing capabilities is unchanged.
- New data on an old build: an older build parses `fan_speed` as `nil` (the trigger reports "is not a known
  capability", the action `invalid_config`, `Capability`'s `Codable` throws). So `FlowExporter` raises
  `requires.app_min_version` to the version that ships this ADR when a Flow uses one of the 29 new slugs;
  `FlowFormat.exportedAppMinVersion` stays the floor for Flows that do not. `FlowImporter` does not read
  `app_min_version` today (`grep` 2026-11-06); making it refuse a document newer than the app is a follow-up in
  PLAN, not part of this ADR.
- Note 2026-11-07: the importer check shipped with the change (`FlowImporter.checkAppVersion`,
  `FlowFormatError.requiresNewerApp`). `FlowFormat.currentAppVersion` ("0.2.0") is the single source of the app's
  version until the app bundle declares one; `App/project.yml` declares no version today, so the two must move
  together.
- The export schema (`flow.v1.schema.json`, `device_refs.capabilities: [string]`) and the stored Flow shape do not
  change.

### 9. Deferred, with reasons

| Item | Why not now |
|---|---|
| `fan_state` (0xAF), `purifier_state` (0xA9), `water_level` (0xB5), `charging` (0x8F) | readings with no Flow asking for them yet; cheap to add later with the same codecs |
| `child_lock` (0xA7 Lock Physical Controls) | little use in automations |
| `filter_change` / `filter_life` (0xAC / 0xAB) | the Filter Maintenance service must first be folded into its accessory's main device the way Battery is; its reset (0xAD) is write-only |
| `tilt` / current tilt (0x7B / 0x7D / 0x6C / 0x6E, Slats 0xC2 / 0xC1) | one capability per device needs a rule for horizontal versus vertical; no device at hand |
| Hold Position (0x6F), Remote Key (0xE1), Power Mode Selection (0xDF), Filter Reset (0xAD) | write-only commands; Sereno has no command capability (`HomeKitMapping.bindings` drops write-only characteristics) |
| `valve_duration` (0xD3), `remaining_time` (0xD4) | durations in seconds need a duration kind in the UI |
| Television, Speaker, Microphone (`television` type, `volume`, `mute`, `input`) | `input` needs linked services in `HAPServiceSnapshot`; TVs need a type first |
| `lock_last_action` (0x1C), `sensor_active` (0x75), `jammed` (0x78), `alarm_type` (0x8E), CO / CO₂ peak levels (0x91 / 0x94) | low value or redundant with the merged state |
| `ozone`, `no2`, `so2` (0xC3–0xC5) | rare on consumer sensors; same shape as `pm2_5` when wanted |
| ~~Per-device ranges (`Device.capabilityRanges`)~~ | ~~`Device` carries no metadata; static bounds (§6) are enough for the first release~~ Done 2026-11-07 (§6 note, D-115) |
| Per-device HAP `validValues` | not honoured: a heat-only thermostat accepts "cool" until HomeKit refuses the write |
| Display temperature unit changes at run time | read once at launch; a locale change applies at relaunch |
| `devices_cache.capabilities` / `capability_names` old slugs | keep `custom(<UUID>)` until the first enumeration; cosmetic, nothing reads them for validation |
| Naming multi-button remotes from Service Label Index (0xCB) | a `HomeKitMapping.name` change, unrelated to capabilities |
| `temperature_units` (0x36), legacy particulate density (0x64 / 0x65), slat state and type (0xAA / 0xC0), camera and Adaptive Lighting TLVs, `is_configured`, `valve_type`, `program_mode`, media and visibility states | skipped: they set the accessory's own display, are opaque, or only refine a label |

### 10. Checkpoint

Before this feature is called done, with the owner present (ADR 0025 §5's rule for a first write): a read-only
probe of the Home on the new build, then one real write each to a fan's speed and a covering's position, with
the verify outcome and latency recorded in `docs/research/`. The simulator (`SimulatedBackend`, the new fixture
devices) proves everything else.

Note 2026-11-07: the owner wrote Fan speed on a real HomeKit fan from the device page. The fan went to 25 % and
read back 25 %; the "Not verified · read back 25%" the row showed was a UI bug (the page verified against the
slider's number instead of the written value), fixed the same day (D-114,
`docs/research/2026-11-07-capability-set-v2-hardware.md`). The write to a covering's position is still owed.

Note 2026-11-09: the covering half of this checkpoint cannot be verified on the owner's Home, which has no HomeKit
blind, shade, door or garage door. It is closed as not verifiable there. What covers it: the mapping tests and the
simulator's Study Blind fixture. The first user with a HomeKit window covering, door or garage door is asked to
confirm one position write and report it (see "Not verified on hardware" in the research note).

## Consequences

### Positive

Fans, thermostats, heater-coolers, humidifiers, blinds, doors, windows, security systems, valves and the CO,
CO₂, particulate and status flags become first-class: named, typed, with words, glyphs, sliders and segments,
settable where HomeKit allows. The mapping, codecs, value kinds and pairing shapes are the ones that exist; the
subsets and writability rules move out of FlowUI into DeviceKit, where the Device Action executor and the
simulator already check them. Stored Flows keep working without the user touching them.

### Negative / risks

The closed list is now 49 entries wide; each new capability costs a case in six switches, a glyph, words and
fixture rows, and `DeviceLabels`'s one-glyph test will fail until every one has a symbol. The migration rewrites
user data (Flows, versions, history, a setting) in place and cannot be undone on a downgrade. Dashboard SQL that
names a moved slug breaks silently until the user edits it. Locale-dependent temperature display means the same
event reads differently on two Macs (the number in `value` is the same). Several Home words were not verified on
a running Home (§1) and may need a rename before the owner's sign-off, which is cheap before the slugs are in
any export and expensive after.

## Alternatives considered

- **Add only fans, climate, position and CO first** (the audit's smaller option): fewer cases to review, but two
  migrations and two release notes instead of one; the owner chose one go.
- **Rename the garage door's `target_position` / `current_position`** to make room for percentage positions
  under those slugs: breaks every garage Flow, the fixtures, mockup 05 and PRD §12; rejected, new slugs instead.
- **A separate `heater_cooler_mode`**: cleaner value sets, but a Flow would need two capabilities for one idea
  ("Mode → Cool"); rejected unless a concrete problem appears (§5).
- **Split `security_system` into target and state**: avoids `verified: false` during an exit delay, at the cost
  of the lock's familiar shape; rejected, the branchable flag is the documented behaviour.
- **Leave `custom(<UUID>)` references and show a warning**: no data rewrite, but every affected trigger stops
  firing until the user edits it; rejected by the owner, automatic rewrite instead.
- **Keep a dual mapping** (report both the custom slug and the standard one for moved characteristics): no
  migration, but two names for one value in every picker, log and export; rejected.

## PRD edit (approved by the owner, applied 2026-11-06)

§12, the bullet that began "`Capability` is a closed enum of normalized capabilities (`on_off`, …" now reads:
"`Capability` is a closed enum of normalized capabilities, each with a value type and unit; the set changes only
by an ADR (ADR 0034 holds the current list: lights, locks, sensors, fans, climate, coverings, security, water,
air quality). Unmapped characteristics surface as `custom(String)` so nothing is inaccessible."

## Related

ADR 0025 §1 (the mapping this extends; its covering-position clause is superseded by §5 here, dated note in
place), ADR 0030 (the device event log the migration rewrites), ADR 0033 (`get` reads the new readings), ADR 0005
(no new node types: everything here is a capability); PRD §12, §7.1 T1, §7.2 A2; DESIGN §10; D-31 (superseded by
D-109), D-80, D-89, D-91, D-109 to D-113; `docs/PLAN.md` "Capability set v2 (2026-11-06, ADR 0034)".
