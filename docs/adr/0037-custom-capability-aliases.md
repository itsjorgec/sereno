# 0037. Custom capability aliases: name a vendor characteristic once, see the name everywhere

- Status: Accepted (Jorge, 2026-12-06; was Proposed while the owner reviewed mockup 08)
- Date: 2026-11-15
- Deciders: Jorge (owner's request, 2026-11-15); orchestrator (Claude Fable 5.1)
- PRD: §12 (`Capability`, `custom("<id>")`), §11.9 (Devices), §9.1 (settings), §10 (documents); DESIGN §10;
  ADR 0034 §7 (legacy aliases), ADR 0029 (backup), ADR 0036 (the skill)

## Context

A HomeKit characteristic outside the 49 standard capabilities surfaces as `custom(<UUID>)`
(`Packages/DeviceKit/Sources/DeviceKit/Capability.swift`, `case custom(String)`, `stringValue` `"custom(\(id))"`,
PRD §12 "so nothing is inaccessible"). The app shows HomeKit's own name for it when the accessory supplies one
(`Device.capabilityNames`, chosen by `HomeKitCharacteristicNaming`, D-71), else "Characteristic" and the first eight
characters of the id (D-89). Its `valueKind` is `.any`, so it has no unit, no range and no words; a Flow can watch it
but never write it (`HomeKitMapping.bindings(for:)` leaves `writeCharacteristics` empty for a custom). Eve plugs,
Aqara sensors and hubs report a dozen such characteristics each, and most have no HomeKit name at all.

The owner asked on 2026-11-15: "for all of the custom capabilities from various devices, should we create a UI/UX
experience to define a capabilities mapper? That way they show up pretty in the rest of the app vs. just showing
customCapabiliteislasdkjfa0912u4p1u34891po8? We can map it to whatever it needs to be mapped to? Maybe even allow
custom mapping?" Mockup `mockups/08-capability-mapper.html` drew the proposal with fifteen numbered open questions;
after a first pass he said "it looks good. prepare to implement while I do a final review on my phone." This ADR
records the design and answers the fifteen pins. Two stay open for him (§12).

ADR 0034 §7 already has one alias mechanism, `Capability.legacyCustom` (`Capability+Legacy.swift`): a frozen table in
code that says which standard capability a once-`custom` characteristic became. This ADR adds the user's table beside
it, not inside it: the legacy table is a fact about the code, the alias table is the owner's labels.

## Decision

Sereno keeps one **alias per characteristic type UUID**, never per device: a name, an optional unit, a kind (Toggle,
Number with range and step, Text, or List with value labels), an optional standard capability to **treat it as**, a
**Writable** switch and a **Hidden** switch. Aliases live in a FlowStore table, are edited in a new Settings pane,
ride in the backup, and move between Macs as a `sereno.capability_aliases` document. **Slugs never change**: a Flow,
a log row or a dashboard query that says `custom(<UUID>)` says that before, during and after an alias; only what
people read changes, plus, for a treated alias, the device also answers to the standard slug.

### 1. The alias (pins 1, 7, 8, 12)

- **Key.** The characteristic type UUID, upper-cased canonical form, the same string that is inside `custom(…)`
  (`Capability+Legacy.swift` keys its table the same way). One vendor characteristic means the same on every accessory
  that has it, so naming Eve's consumption once names it on all three Eve Energy plugs; a per-device override would
  be a second layer and is left out until someone needs it.
- **Name.** User text, trimmed, 1 to 64 characters. Unique among aliases ignoring case, and never equal to a standard
  capability's `displayName` ("Temperature") unless the alias is treated as that capability, the rule
  `CapabilityDisplayTests` already holds for the standard set, so a picker never shows two rows with one word.
- **Unit.** Free text up to 8 characters ("W", "ppm", "kWh"), display only (§1 last point).
- **Kind.** `toggle`, `number` (min, max, step, each optional), `text`, or `list` (an ordered map of raw value →
  label). The default comes from HomeKit's metadata for the characteristic: `HAPMetadata`
  (`HomeKit/HAPSnapshots.swift`) gains the characteristic's `format` beside its `minValue`, `maxValue`, `stepValue`,
  `units` and `validValues`, and the adapter hands the metadata of custom characteristics through a new
  `Device.characteristicMetadata` (slug-keyed,
  not in `Device`'s `Codable`, like `hardware`). A boolean format defaults to Toggle, a numeric format with
  `validValues` to List (one row per valid value, label empty), any other numeric format to Number with the metadata's
  range and step, a string format to Text. Every default can be changed: the owner knows his hub better than its
  metadata, and a wrong Kind reads as an odd value, never as a wrong write (writes are checked in §3). The sheet shows
  the metadata it started from so a change is a choice.
- **Values stay raw.** A List alias's labels are display only: the device log, the Flow event (`value`) and dashboards
  keep the raw value (1), the UI shows the label ("Light"); `value_text` of events and notifications shows the label
  with the unit, as temperatures show °F while °C is stored (ADR 0034 §6). Units are display only too: the log stores
  the number, "W" is drawn beside it.

### 2. Treat as (pins 5, 6, 10, 11)

- An alias may be **treated as** one of the 49 standard capabilities when the kinds agree: a Number alias as a
  standard `number` capability with the same unit (the unit comparison is on the stored unit, "°C" for temperatures),
  a Toggle alias as a standard `boolean` one. Text has no match. A List alias cannot be treated as an enumeration in
  this release: the 49 enumerations carry fixed words produced by codec tables (`HAPValueCodec.labels`), and a user's
  integer list would need a value map on top of the label map; it is listed under §13 for later. The Treat-as popup
  lists only the capabilities that match, grouped "Readings" and "Controls · needs Writable" (the Controls rows are
  disabled until Writable is on).
- A treated alias appears **exactly where the standard capability would**: the device page's Controls or Readings
  section (with the standard control), the Devices table's Controls / Readings cells, the trigger and action pickers'
  standard groups, each with the "Custom" pill so it is never mistaken for HomeKit's own. A plain alias stays in
  "Other" (D-109) and shows "<Name> <value> <unit>" in the Devices table's Readings cell instead of "Custom <uuid>".
- **Energy readings are not a Treat-as target today.** None of the 49 reads watts, volts, amps or kWh (`power_state`
  is on / off), so Eve's consumption stays a plain alias. Adding `power`, `energy`, `voltage` and `current` as standard
  readings is a separate ADR 0034 follow-up (§13), not part of this ADR. Note for that follow-up: HAP has no standard
  characteristic for any of the four, so they would be standard capabilities with no HomeKit binding of their own, and
  an alias with Treat as would be the only way a device gets them.
- **Removing or changing a Treat as that Flows rely on.** A Flow relies on it when a Device Event or Device Action
  names the standard slug on a device (or `device_ids[]` entry) that has that capability only through the alias.
  Removing the alias, changing its Treat as or its Kind warns with the Flow names ("3 Flows use Temperature on Eve
  Weather through this: Night heating, …", the spirit of D-128's "Slug kept") and lets the owner proceed; after that
  those Flows fail with `capability_not_supported` at run time, which the inspector already shows.

### 3. Writable and Hidden (pins 3, 4, 9)

- **Writable** means a Device Action may write the characteristic. The value is validated against the alias's Kind,
  range or list (a new `CapabilityAlias.validate`, the one table for custom writes, as `Capability.validate` and
  `validateWrite(_:on:)` are for the standard set); a treated alias also passes the standard capability's `validate`.
  HomeKit's own read-only flag still wins (D-113): a custom whose characteristic HomeKit marks read-only shows the
  switch disabled with "HomeKit marks it read only", and `Device.canWrite` stays false. Switching Writable on, in the
  sheet, under the warning "Writes reach the real accessory.", is the confirmation; there is no per-write prompt (the
  first write is an explicit user action or a Flow the owner enabled, PRD §5). The pane's table shows Writable
  read-only; a click on the switch opens the sheet at the Writable row.
- Writable is **off** everywhere an alias enters: a new alias, a pasted one, a restored one (§6).
- **Hidden** takes a row out of the device page, the Devices table's cells and every picker; the device log still
  records it, and the pane still lists it (dimmed, with a "Hidden" pill) so it can be shown again. For firmware
  counters nobody can name.

### 4. Slugs never change

A `custom(<UUID>)` slug is the only identity a Flow, a log row, a `device_log.excluded_capabilities` entry or a
dashboard's SQL has for the characteristic. Naming, renaming, treating or removing an alias rewrites nothing stored:
there is no migration pass of the ADR 0034 §7 kind here, and `FlowFormat` exports the slug as before. A treated alias
adds a second way to address the device (§7), it does not replace the first. The Device events table shows the alias
name and, on hover, "custom(<UUID>) · stored as this slug; shown as '<Name>'".

### 5. Storage: a FlowStore table, not the settings blob

Migration `v011_custom_capability_aliases` (the name `v009_capability_aliases` is taken by ADR 0034's data-only step)
creates `capability_aliases`:

| Column | Type | Meaning |
|---|---|---|
| `characteristic` | TEXT PRIMARY KEY | the type UUID, upper-cased |
| `name` | TEXT NOT NULL | the alias |
| `unit` | TEXT | display unit, or NULL |
| `kind` | TEXT NOT NULL | `toggle`, `number`, `text`, `list` |
| `number_min`, `number_max`, `number_step` | REAL | Number only, each nullable |
| `list_values` | TEXT | List only: JSON object raw value → label, in display order |
| `treat_as` | TEXT | a standard slug, or NULL |
| `writable` | INTEGER NOT NULL DEFAULT 0 | §3 |
| `hidden` | INTEGER NOT NULL DEFAULT 0 | §3 |
| `created_at`, `updated_at` | TEXT NOT NULL | `StoreTimestamp` UTC |

`CapabilityAliasRepository` reads and writes it (one transaction per save); `SchemaMigrator.latestVersion` becomes 11
with `schema-v11.sql` and the usual head assertions and upgrade test (`Packages/FlowStore/CLAUDE.md` "Add a
migration"). A table rather than a JSON setting because rows are edited one at a time from a grid, counted and
filtered, and because the Data query guard must be able to refuse it by name like every engine table. Aliases for
characteristics no device currently reports are kept: devices come and go.

### 6. Documents (pins 14, 15)

- **Standalone.** `sereno.capability_aliases`, `format_version` 1, a FlowFormat type `CapabilityAliasesDocument` with
  `format`, `format_version` and `aliases: [ { characteristic, name, unit?, kind: { number: {min?, max?, step?} } |
  { toggle: {} } | { text: {} } | { list: { "<raw>": "<label>", … } }, treat_as: <slug> | null, writable: false,
  hidden: false } ]`, strict keys like every document, a `CapabilityAliasesValidator` (UUID shape, name rules of §1,
  Kind and Treat-as agreement of §2, `treat_as` one of the 49 slugs), deterministic encoding, and `sereno-validate`
  picking it by `format`. The exporter always writes `"writable": false`; the reader ignores the value and turns it
  off (pin 15: a shared file can never make a write possible on its own). `SecretRedactor` runs over the document
  like every export; it has nothing to find, and it runs anyway.
- **Backup.** `BackupDocument` goes to `format_version` 3 with `capability_aliases: [CapabilityAliasesDocument.Alias]`,
  optional on read so versions 1 and 2 still decode; restore turns Writable off (§3).
- **Paste.** ⌘V on the pane with a whole `sereno.capability_aliases` document on the clipboard, under D-122's
  conditions, opens a one-line sheet: "3 new, 1 already named here", with per-row Replace / Keep mine as the import
  sheet's slug conflict (D-122, D-127). ⌘C copies every alias as that document, or the selected row alone.

### 7. Layering and resolution (ADR 0016)

- **DeviceKit** gets the value type `CapabilityAlias` and `CapabilityAliasTable` (UUID-keyed, `Sendable`), and the
  resolution. `DeviceHub.setCapabilityAliases(_:)` installs the table; the hub applies it to every `Device` it hands
  out (`devices()`, `device(_:)`): a new `Device.capabilityAliases` (slug-keyed, not in `Codable`, so it never reaches
  `devices_cache`, exports, backups or diagnostics; `capabilityNames` stays HomeKit's own, D-71), the treated standard
  capability added to `capabilities` with `Device.aliasedCapabilities` (standard → custom) recording why, and
  `canWrite(_:)` reading the alias's Writable for a custom slug under HomeKit's flag. `Device.displayName(of:)`, the
  one read path for names, prefers the alias. `DeviceHub.read` and `write` translate a treated standard slug to the
  custom slug before the backend sees it, so no backend changes. Events keep the slug the backend emitted
  (`custom(…)`, §4); a Device Event registration on a treated slug also watches the custom slug, the mechanism
  `DeviceTriggerRegistration.legacyAlias` already has for ADR 0034 §7. `DeviceActionExecutor.check` resolves the legacy
  table first, then the alias table, then runs its existing checks with `CapabilityAlias.validate` in place of
  `Capability.validate` for a custom slug. `SimulatedBackend` needs nothing new.
- **FlowStore** persists (§5).
- **FlowServices** loads the table in `AppRuntime.start()` and pushes it into the hub; `AppRuntime+CapabilityAliases`
  exposes list, save, remove, import and export to the UI the way `AppRuntime+Dashboards` does, pushes every change
  into the hub at once, and posts a runtime event so open views reload. The device log keeps writing slugs and raw
  values (`DeviceLogMapping` unchanged).
- **FlowUI** edits through `AppRuntime`, never GRDB or HomeKit. Not through `HostServices`: that seam is the AppKit
  host (login item, status item, cursors; ADR 0028), and aliases are data, like dashboards. The pane, the sheet and
  the display sites are D-130 to D-132.

### 8. The pane and where the name shows (pin 2)

Settings › Custom capabilities (D-130): a `SectionGrid` in the D-102 look with D-106 header menus and the D-103
Filter, one row per characteristic UUID seen on any device or stored as an alias, unnamed rows first; the
Characteristic cell copies the UUID on a click with the D-129 confirmation; search matches names, HomeKit's names, ids
and device names. The row editor (D-131) is a 440 pt sheet with `.presentationSizing(.fitted)`. Where the name appears
(D-132): the device page's Other section with the "Custom" pill and a "Name this…" link on unnamed rows, the Devices
table's Readings cell, the capability pickers, the canvas node subtitle, the Device events table with the slug in a
tooltip. ⌘C / ⌘V on the pane as on the Dashboards list (`Shell/ShellKeyCommands.swift`).

### 9. The skill (pin 13)

`.claude/skills/sereno-flows` learns one paragraph (ADR 0036 contract, same change as the code): a custom
capability's slug form `custom(<UUID>)`; that aliases change no slug, so a Flow addresses a plain alias by that slug
and a treated alias by either slug; and that a `sereno.capability_aliases` document can be pasted on the Settings
pane. Whether the skill should also *write* alias documents is open for the owner (§12).

### 10. Security

- Alias names, units and labels are the owner's text. They are rendered only as text (`Text(name)`), never through the
  template engine, never into SQL (a bound parameter if ever compared), never into a log line.
- The alias document carries characteristic type UUIDs and the owner's labels, nothing else: no device ids, no device
  names, no values. The pane's menu says so ("Names, units, kinds and labels are copied. Device names never are.").
- Writes are off by default everywhere an alias enters (new, pasted, restored); only the sheet's switch turns them on,
  and HomeKit's read-only flag wins over it.
- `SecretRedactor` runs over the document and the backup section like every export (ADR 0029 §3).

### 11. Test plan

Alias resolution in DeviceKit (names, treated capability present, `read` / `write` translation, `canWrite` under
Writable and HomeKit's flag, a trigger on a treated slug firing from the custom event, `CapabilityAlias.validate`
refusing a value outside the range or list, a write refused when Writable is off); the v011 migration (upgrade from
v10 with rows, `schema-v11.sql`, head assertions); the document round trip byte-equal with the app's export (as
`SkillExamplesTests` does for dashboards) and version 1 / 2 / 3 backups decoding; the validator's rules (§6); the
Treat-as popup offering only matching capabilities and the standard groups listing a treated alias; hosted
`SectionGrid` counts for the pane as for the other section tables.

## Consequences

### Positive

- Names everywhere: the device page, the table, the pickers, the canvas and the log read "Consumption 42.6 W" instead
  of "Characteristic E9A1C40D 42.6", once, for every accessory with that characteristic.
- A treated alias gives a vendor sensor the standard control and lets an assistant-written Flow (ADR 0036) use the
  standard slug it already knows.
- A mapping made for one household's plugs is a small JSON file anyone with the same plugs can paste.
- Nothing stored moves: no migration pass over Flows or the log, no new slugs, no change to the Flow document.

### Negative / risks

- A new table, a new document kind, a new Settings pane and changes in six packages: about two Opus days across
  DeviceKit, FlowStore, FlowFormat, FlowServices, FlowUI and the skill (PLAN "Custom capability aliases").
- Dashboard SQL and saved Data queries filter on the stored slug, so a panel over a treated alias must say
  `custom(…)`, not `temperature`; the tooltip of §4 is there to make that discoverable.
- A Flow written against a treated slug depends on the alias existing on that Mac; the §2 warning names the Flows,
  but a Flow document shared with someone without the alias fails there with `capability_not_supported`.
- An overridden Kind can make a reading look odd (Toggle over a float reads as "On"); the sheet shows the metadata
  default so the choice is visible, and writes are still checked.
- The alias is per characteristic UUID: two vendors reusing one vendor UUID for different meanings would share a
  name. No such case is known; a per-device override is the fix if one appears.
- ADR 0034 follow-up owed: `power`, `energy`, `voltage`, `current` as standard readings (owner's decision, §12).

## Alternatives considered

- **Per-device aliases.** More rows to fill for the same vendor, and a Flow on "Any device" would see different names
  for one characteristic. Rejected; an override layer can be added later without changing this table.
- **Aliases inside `devices_cache.capability_names`.** Would overwrite HomeKit's names, land the owner's labels in
  the cache and in diagnostics, and vanish with a removed device. Rejected.
- **Aliases in the settings blob** (`device_log.excluded_capabilities` style). One JSON value edited from a grid
  with filters and counts, and no place for the query guard to refuse it by name. Rejected for a table.
- **Rewriting stored slugs to the alias name** or giving aliases their own slug. Breaks the one promise this ADR
  makes (§4) and every saved dashboard query. Rejected.
- **Letting Treat as cover enumerations now.** Needs a raw-value → standard-word map per alias; deferred (§13).
- **Making the skill write alias documents.** Would need a mockup of what the assistant asks the user; open (§12).

## 12. Open for the owner

1. Energy readings: keep `power`, `energy`, `voltage`, `current` custom (named by aliases, no Treat as), or add the
   four as standard readings in an ADR 0034 follow-up so an alias can be treated as `power` and a Flow can say so?
2. The skill: should the sereno-flows skill write `sereno.capability_aliases` documents itself (the user describes
   his plug, the assistant produces the aliases to paste), or only learn to read the ones the user pastes into the
   conversation?

## 13. Deferred, with reasons

| Item | Why not now |
|---|---|
| Treat as for List aliases (enumerations) | needs a raw-value → standard-word map beside the labels |
| Per-device alias override | no vendor known to reuse a UUID with two meanings |
| `power`, `energy`, `voltage`, `current` as standard readings | owner's decision; ADR 0034 follow-up |
| Rewriting dashboard SQL for a treated alias | SQL is text the user wrote; the §4 tooltip shows the slug instead |
| An inspector "Set to" control for a writable custom (Toggle, Number, List) | not drawn; v1 validates the typed value |
| Dashboard panel options naming aliases | panels read SQL; the alias is display only |

## Related

ADR 0005 (fixed actions; aliases are config and display, not a node type), 0016 (layering), 0019 (secrets; nothing
secret here, the redactor runs anyway), 0025 §1 (mapping), 0028 (host seam, not used here), 0029 (backup, redaction),
0034 §7 and §9 (legacy aliases, deferred capabilities), 0036 (the skill contract). D-71, D-89, D-102, D-103, D-106,
D-109, D-113, D-122, D-127, D-128, D-129; D-130 to D-132 (this ADR's UI). Mockup `mockups/08-capability-mapper.html`.

## Notes (2026-11-16, as built)

Status stayed Proposed at the time (accepted 2026-12-06, see the status line); CA.1 to CA.5 were built and awaited the owner's hands-on. What the code does that this text did not
say, or said differently:

- (a) **Writes need backend support after all.** "No backend changes" (§7) was wrong for writes. HomeKit custom
  bindings write when HomeKit marks the characteristic writable, the simulator stores custom writes, and the hub is
  the single gate: Writable on the alias, HomeKit's own write flag, and the value check (`CapabilityAlias.validate`).
- (b) **List display order is `orderedList`.** A JSON object loses order, so a List alias shows its raw values
  numerically when every raw value parses as a number, else as text.
- (c) **Read-only customs are reported.** Customs HomeKit marks read-only appear in `read_only_capabilities`.
- (d) **"Treat as a control while Writable is off" is valid.** The device shows the control; it just cannot write it.
- (e) **A treated number alias's unit must equal the standard capability's unit** (the validator and the sheet both
  check it).
- (f) **`devices_cache` keeps raw capabilities.** The diagnostics device summaries and the `SymbolicFlowExport`
  device refs still list a treated standard slug on an aliased device. Left as is, noted for the owner.
- (g) **CA.1 to CA.3 were built in parallel.** The validator's standard-capability table (`StandardCapabilityTable`)
  is a copy of DeviceKit's, kept in step by `CapabilityTableAgreementTests` in FlowServices.
- (h) **"Edit custom capability…" and "Name this…" open the plain Settings pane**, not the row: the deep link
  carries only a pane name. A `custom-capabilities/<UUID>` form is a follow-up (PLAN row CA.7).
- (i) **Unnamed customs left the Devices table's Readings cell**, including ones HomeKit names, and the "+N other"
  count went with them. This is a literal reading of D-132 and replaces D-83's table clause. **Owner to confirm.**
- (j) **Pane behaviour as built (CA.5a).** ⌘C with an unnamed row selected copies nothing (a toast says so); a paste
  defaults to Keep mine per row; "Treat as a control" needs Writable on first; the Treat-as help shows one line, not
  both.

### Note (2026-11-18): the exclusion picker

- Settings › Advanced › Device event log › Excluded capabilities (and its chips) now follow §7: an Other characteristic reads the owner's alias, else HomeKit's name, else the short type (D-140). Hidden is deliberately not applied there: the device log still writes a hidden capability (§3), and this picker is the only way to stop that, so a Hidden alias stays listed, marked "Hidden".
