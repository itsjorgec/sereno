# DeviceKit

The device abstraction layer, in three targets: `DeviceKit` (pure protocols, models, the `DeviceHub` actor, the
HomeKit mapping logic, the Device Action executor and the Device Event trigger source), `HomeKitAdapter` (the thin
wrapper over Apple's HomeKit) and `SimulatedBackend` (fixture-driven backend for contributors and CI). Only
`HomeKitAdapter` may `import HomeKit`, and only the app target may link it. Nothing here may import a UI framework or
GRDB, and no write to a real device may happen outside an explicit user action. Repo-wide rules are in the root
`CLAUDE.md`.

## Layering

- All three targets depend on FlowEngine (for `JSONValue`, `ActionExecutor`, `DeviceActionConfig`). `HomeKitAdapter`
  and `SimulatedBackend` also depend on `DeviceKit`. Tests depend on `DeviceKit`, `SimulatedBackend`, FlowEngine.
- Imported by: FlowServices and FlowUI (`DeviceKit`, `SimulatedBackend`); `HomeKitAdapter` only by `App/`.
- `scripts/check-imports.sh` enforces: `import HomeKit` only under `Sources/HomeKitAdapter/`, and
  `import HomeKitAdapter` only under `App/`. Every adapter file is wrapped in `#if canImport(HomeKit)`, so
  `swift build` on macOS compiles it to an empty module.
- Why: [ADR 0016](../../docs/adr/0016-package-layering-homekit-import-rule.md),
  [ADR 0007](../../docs/adr/0007-homekit-only-device-backend-with-dal.md),
  [ADR 0025](../../docs/adr/0025-homekit-adapter-design.md).

## Map

| Path (`Sources/`) | Responsibility | Key types |
|---|---|---|
| `DeviceKit/` models | Normalized device model, events | `Device`, `DeviceID`, `Capability`, `DeviceEvent` |
| `DeviceKit/Home.swift` | Homes as values (ADR 0041 §1) | `HomeRef`, `HomeInfo`, `HomeChange` |
| `DeviceKit/CapabilityAlias.swift` | The owner's names for vendor characteristics (ADR 0037) | `CapabilityAlias`, `CapabilityAliasTable` |
| `DeviceBackend.swift`, `DeviceHub.swift` | Backend protocol; registry and fan-out | `DeviceBackend`, `DeviceHub` |
| `DeviceKit/HomeKit/` | Pure HomeKit logic over snapshots | `HomeKitMapping`, `HomeKitSession`, `HomeKitStateTracker` |
| `DeviceKit/HAPTypes.swift` | HAP UUIDs, service to `DeviceType` | `HAPService`, `HAPCharacteristic` |
| `DeviceKit/Executors/` | Device Action (set: write, verify, emit; get, ADR 0033: live reads, `DeviceActionExecutor+Get.swift`) | `DeviceActionExecutor` |
| `DeviceKit/Triggers/` | Device Event trigger matching, debounce, `held_for` holds (ADR 0025 §3 notes 2026-11-16) | `DeviceEventSource` |
| `HomeKitAdapter/` | `HMHomeManager` owner, value coding, probe | `HomeKitAdapter`, `HomeKitBridge`, `HomeKitProbe` |
| `SimulatedBackend/` | In-memory backend driven by `Fixtures/devices.json`; two invented homes (`+Homes.swift`) | `SimulatedBackend` |

## Invariants

- Swift 6 mode, `ExistentialAny`. `DeviceHub`, `DeviceEventSource`, `SimulatedBackend` and `HomeKitAdapter` are
  actors; values are `Sendable`. `HomeKitBridge` is the one main-actor object touching HomeKit and hands the actor
  value-typed events. No `@unchecked Sendable`: `SimulatedBackend`'s `Subscribers` uses `OSAllocatedUnfairLock`.
- `DeviceBackend.events` returns a fresh stream per call that receives events from that call onward, never a replay.
  Implementations must keep this contract (the hub depends on it).
- Device ids are stable: `<backend>:<accessory-UUID>:<service-UUID>` (`DeviceID`), unique across homes.
- Homes (ADR 0041 §1): a home's key is `HomeID` (FlowEngine; HomeKit's `HMHome.uniqueIdentifier`), its name is
  display only (names repeat and change). `HAPAccessorySnapshot.homeID` / `homeName` are stamped by
  `HomeKitBridge.snapshot()` per home; `Device.home: HomeRef?` (`nil` for a backend without homes) is NOT in
  `Codable`, like `hardware` (ids and names are user data, never exported, logged only `.private`). A home rename
  re-announces its devices (`deviceAdded` from `HomeKitSession.diff`). `DeviceBackend.homes()` / `homeUpdates` have
  defaults (no homes, a stream that ends), so test fakes need nothing. `DeviceHub.homes` merges the backends' lists
  in display order (`HomeInfo.sorted`: name, then id) with `deviceCount` counted from the cache at read time;
  `primaryHome` is the flagged home (`HMHome.isPrimary`), else the first by name (`HomeInfo.primary(of:)`);
  `devices(in:)` filters (`nil` = all); `homeChanges()` is a fresh stream of `HomeChange { homes, added, removed }`,
  emitted on add / remove / rename / flag change, not on device-count changes. A `removed` home is the signal of
  ADR 0041 open question 5; DeviceKit disables nothing. Home updates travel on their own stream, so a change can
  reach a subscriber before or after the matching `deviceAdded` / `deviceRemoved` events.
- `"any"` is per home (ADR 0041 §4): `DeviceEventSource.register(…, homeID:)` scopes an `"any"` trigger to that
  home's devices (`DeviceTriggerRegistration.reaches(deviceIn:)`, homes learned from hub snapshots and `deviceAdded`, and from the hub on the first change of a device not learned yet);
  a named device is watched whatever its home; `homeID: nil` keeps the old meaning, every device. The Device Action
  `get` list form reads `"any"` in the home in the template context's `flow.home_id` (`DeviceActionExecutor.home(of:)`),
  every device without it. `DeviceJSON.summary` (public) carries `"home"` (the name, `null` without one).
- `HomeKitHealth.homes: [HomeRef]` feeds Settings › HomeKit; `homeName` stays (the names joined with ", ", or an
  explicit name passed to the initializer) for older callers.
- `Capability` is closed except `custom("<UUID>")`, so unmapped HomeKit characteristics stay reachable. There are 49
  standard cases, 20 of them writable (`Capability.isWritable`; ADR 0034, D-109 supersedes D-31), in the order of
  ADR 0034 §3: `Capability.standard` sets the Controls / Readings order and the sort rank, and
  `CapabilityTests.standardOrderIsADR0034Verbatim` holds the slug list verbatim, so a reorder fails it. Values are
  checked by `Capability.validate` before any write.
- A writable capability can still have a smaller settable subset on a device type: `Capability.writableValues(on:)`
  (`lock` → secured / unsecured; `security_system` → home / away / night / off; `thermostat_mode` on a heater-cooler
  → heat / cool / auto), `reportOnlyValues(on:)` and `validateWrite(_:on:)` are the one table (ADR 0034 §5); FlowUI
  reads it, it keeps no copy.
- Per device, HomeKit's own write flag wins: `Device.readOnlyCapabilities` (filled from
  `HomeKitMappedDevice.readOnlyCapabilities`; in `Device`'s `Codable` as `read_only_capabilities`, omitted when
  empty) holds writable capabilities whose characteristics are all read-only there, plus every `custom(…)` whose
  characteristic HomeKit marks read-only, and `Device.canWrite(_:)` is `isWritable && supported && !readOnly`
  (D-113); for a custom, `isWritable` is the alias's Writable (below).
- Custom capability aliases (ADR 0037): `CapabilityAlias` (key = characteristic type UUID upper-cased; name, unit,
  kind `toggle` / `number(min,max,step)` / `text` / `list([raw → label])`, `treatAs`, `writable`, `hidden`) and
  `CapabilityAliasTable`. Slugs never change: `state`, events and the log keep `custom(<UUID>)`. The hub holds one
  table (`DeviceHub.setCapabilityAliases(_:)`) and applies it to every device it hands out (`devices()`,
  `device(_:)`, `deviceAdded`) through `CapabilityAliasTable.apply(to:)`, which fills `Device.capabilityAliases`
  (custom → alias) and, for a treated alias whose kind and unit agree (`CapabilityAlias.treatAsOptions`), adds the
  standard capability to `capabilities` with `Device.aliasedCapabilities` (standard → custom); a capability the
  device reports itself wins. None of the three alias fields, nor `Device.characteristicMetadata` (HomeKit's
  metadata of customs, `HAPMetadata.format` included), is in `Codable`. `displayName(of:)` prefers the alias,
  `value(of:)` and `range(of:)` resolve a treated slug through its custom, `isHidden(_:)` is display only.
  `DeviceHub.read` / `write` / `lastKnownValue` translate a treated slug to its custom; `DeviceHub.write` refuses a
  custom unless `canWrite` (Writable alias, HomeKit not read-only) and `CapabilityAlias.validate` accept it, so no
  caller can open a vendor characteristic on its own. `HomeKitMapping` gives a custom binding its characteristic as
  write target only when HomeKit marks it writable and writes the raw value. `SimulatedBackend` writes a custom's
  raw value (stored and announced like any write) unless the fixture lists it in `read_only_capabilities`; its own
  devices carry no alias, so it trusts the hub's gate.
- Alias names, units and labels are the owner's text: never logged, never rendered through templates, never in
  an error message (`CapabilityAlias.Problem.message` names fields only).
- Moved characteristics: `Capability+Legacy.swift` holds `Capability.legacyCustom` (characteristic UUID →
  `LegacyCustomAlias`: the capability it became, and the device types it applies to, `nil` = all), plus
  `Capability.resolvingLegacy(_:on:)` and `Device.resolvedCapability(_:)`. A `custom(<UUID>)` the device no longer
  reports resolves through it (ADR 0034 §7). The table is frozen: only characteristics that were `custom` before
  ADR 0034 belong in it, and `CapabilityLegacyTests` checks it against `HomeKitMapping`. FlowStore keeps its own copy
  of the table as plain strings (v009); `LegacyAliasParityTests` in FlowServices checks the two agree.
- `Device.capabilityNames` maps a `custom(…)` slug to HomeKit's own name for it (`localizedDescription`, else the
  metadata's manufacturer description, chosen by `HomeKitCharacteristicNaming`, D-71); read it through
  `Capability.displayName(in:)` / `Device.displayName(of:)`. FlowStore keeps it in `devices_cache.capability_names`.
- `Device.hardware` (`Device.Hardware`: manufacturer, model, firmware; never the serial number) comes from
  `HMAccessory`'s cached properties through `HAPAccessorySnapshot.hardware`. It is for the device page only: it is not
  in `Device`'s `Codable` (so not in the cache, exports, backups or diagnostics) nor in the Flow event's `device`
  shape. A change of it (`accessory(_:didUpdateFirmwareVersion:)` re-enumerates) is a `deviceAdded` upsert from
  `HomeKitSession.diff`, never a `stateChanged`.
- A Device Event trigger on an event-like capability (`button`, `valueKind == .event`) fires on every press: its
  previous value is ignored, so `changed` holds and `only_if_changed` never drops a repeat press. Reconcile (after a wake, a
  reload or a restart of the trigger) only records an event-like value, it never fires a missed press (ADR 0025 §3;
  `DeviceTriggerRegistration.fires`, `DeviceEventSource`). `HomeKitValues.pressLabels` (single, double, long) is
  internal; FlowUI keeps its own copy.
- Device Action checks, in this order (`DeviceActionExecutor.check`): device found; resolve a legacy `custom`
  (`resolvedCapability`), then the alias table (`Device.alias(for:)`); `isWritable` (for a custom: the alias's
  Writable); `validate` (for a custom: `CapabilityAlias.validate`; a treated slug passes both);
  `validateWrite(_:on: device.type)` (standard only; report-only word or a
  heater-cooler's `off` is `invalid_value`, message names the capability, never the value); device supports it;
  `canWrite` (`capability_not_writable`, "read only on this device"); reachable. A write to a `passthrough` number
  snaps to `metadata.stepValue` (counted from the minimum) and then clamps (`HomeKitValues.snap`, ADR 0034 §6).
- Device Action: unreachable device is an error (`device_unreachable`); a value that does not match after the
  verify window is NOT an error, it emits `verified: false` so a Flow can branch (ADR 0025 §4).
- Device Action in `get` mode (ADR 0033): a failed read is `device_unreachable`, `backend_unavailable`,
  `backend_not_found`, `no_value` or `timeout`; one device fails the step, a list gives that reading `value: null`
  with an `error`; `previous_value` falls back to the cached state; `observed_at` is when that read finished.
- Flow-write guard (ADR 0040 §7): `DeviceHub.write(…, origin:)` takes a `WriteOrigin` (`.user` by default;
  `DeviceActionExecutor` passes `.flow`). A `.flow` write leaves a `RecentWrite` (as-written value, clock time) per
  device and capability; the first `stateChanged` there with a `LooseValue.equal` value within `flowWriteWindow` (5 s,
  on the hub's injected clock, `DeviceHub(clock:)`) consumes it and is `attributedToFlow`. A change the backend
  announces before its `write` returns is held for that write to match, and `attributedToFlow` waits for it, at most
  `flowWriteWindow` on the clock (a write that never returns lets the trigger fire).
  `DeviceEventSource` asks only when a watching trigger has `ignore_flow_writes`, and suppresses only the fire (a
  held trigger cannot start a hold from it); last-seen and stamps update as usual. Known miss: a person setting the
  same value inside the window is swallowed (`FlowWriteGuardTests`).
- Flow-write guard limits (by design, ADR 0040 §7 attributes by device and capability): a brightness write that
  also turns a light on is attributed only on `brightness`, so a guarded `on_off` trigger still fires on it;
  `reconcile()` bypasses the guard, so a Flow's write found by a reconnect state diff fires; a debounce window skips
  suppressed changes entirely, so it can fire a value collected before a Flow's write.
- A Device Event trigger on a legacy `custom(<UUID>)` also watches the capability it became
  (`DeviceTriggerRegistration.legacyAlias`; `DeviceEventSource` seeds and reconciles both slugs).
- A Device Event trigger on a treated standard slug also fires from its custom's changes: `DeviceEventSource`
  looks the alias up when a custom's change arrives (`Device.treatedCapability(for:)`,
  `DeviceTriggerRegistration.watches(_:_:treatedAs:)`), so an alias change needs no re-registration, and seeds and
  reconciles the pair under the custom's key. The fired event keeps the custom slug; for a custom with an alias,
  `capability_name` is the alias name and `value_text` / `previous_value_text` are `CapabilityAlias.text` (label,
  unit); `value` stays raw.
- Temperatures are stored and compared in °C and displayed in the Mac's unit: `CapabilityValueFormatter.
  displayTemperatureUnit` is a global set once at launch (`setDisplayTemperatureUnit`, `App/Sereno/SerenoApp.swift`).
  It is Celsius until set, so tests never depend on the machine's locale: a test that needs Fahrenheit passes
  `temperatureUnit:` to `text(_:for:temperatureUnit:)`; do not set the global in a test, parallel suites share it.
- A trigger's `value` is rendered once at registration with an empty context (`DeviceTriggerRegistration.parse`), so
  a template that refers to anything renders to null; validation warns with `trigger_value_reference`.
- Errors: `DeviceError` (hub and backends), `DeviceTriggerError`, `HomeKitMappingError`, and the codes in
  `DeviceActionExecutor.Code`.
- Privacy: adapter logs go through `os.Logger` (subsystem `sereno.devicekit`, category `homekit`) with accessory
  names and values marked `.private`. Keep it that way; do not log values publicly.
- HomeKit can deliver a quick on-then-off as only the on, so each notification of a state characteristic
  (never `button`) schedules one settle read of it 1.5 s later, debounced per characteristic
  (`HomeKitAdapter.scheduleSettle`), and the result is reconciled into an ordinary `stateChanged`. A read that started
  before the latest notification is never recorded (`HomeKitStateTracker.recordRead`, `notificationCount`), nor is a
  hub read that a newer `stateChanged` overtook (`DeviceHub.read`); ADR 0025's 2026-11-16 note.
- Reconnect backoff is 1, 2, 4 ... capped at `HomeKitSession.maxRetryDelay` (60 s), per accessory, reset on success.
- Time-dependent logic (debounce, verify timeout) uses the injected `SchedulerClock` from FlowEngine.

## How to extend

**Map a new HAP characteristic to an existing capability** (pure, testable on macOS):
1. Add the UUID to `HAPCharacteristic` in `DeviceKit/HAPTypes.swift`.
2. Add it to `HomeKitMapping.capabilities` in `HomeKit/HomeKitMapping.swift`; if it must only apply inside certain
   services, add it to `scopes`. Add value translation in `HomeKit/HomeKitValues.swift` (`HAPValueCodec`).
3. Test in `Tests/DeviceKitTests/HomeKit/` (`HomeKitServiceTableTests`, `HomeKitValueTests`).

**Support a new HAP service**: add its UUID and a descriptor (device type, label) in `HAPTypes.swift`
(`HAPService.deviceType(forService:)` reads it), then a row in `HomeKitServiceTableTests`.

**Add a new capability** (rare; the set changes only by an ADR, PRD §12, ADR 0034): add a case to `Capability` with
its string value, `valueKind`, `isWritable` and display formatting (`CapabilityValueFormatter.swift`), then mapping as
above. Update `Capability.standard` (and the ADR §3 order test), the Device Event/Action config validation in
FlowEngine, a glyph in FlowUI's `DeviceLabels`, a fixture row and the UI pickers. If the characteristic used to be
`custom`, add a `legacyCustom` row and a FlowStore rewrite entry in a new migration (never edit v009).

**Add a backend** (Home Assistant, Matter): create a new target conforming to `DeviceBackend`, depending only on
`DeviceKit` and FlowEngine. Put pure translation logic in `DeviceKit`-style value code and keep platform imports in
the new target. Register it on `DeviceHub` from `App/`. Add its import to `scripts/check-imports.sh` if it has a
restricted framework. Test it with a fake before touching real hardware.

New action types are out of scope: ADR 0005 fixes the 11 (see `ActionType` in FlowEngine).

## Testing

```bash
cd Packages/DeviceKit && swift test --parallel
```

- `SimulatedBackend` stands in for HomeKit. Build it from `devices.json` (`init(id:snapshotData:)`), drive state with
  `simulate(_:)` and `setReachable(_:_:)`, and register it on a `DeviceHub`. For homes use
  `SimulatedBackend.twoHomes()` ("Home A", primary, and "Beach House", shared; a "Living Room Lamp" in each) or
  `init(id:devices:homes:)`; a fixture may carry top-level `"homes"` and a `"home"` id per device. `setHomes(_:)`
  renames or adds homes, `removeHome(_:)` drops a home and its devices. The test copy is
  `Tests/DeviceKitTests/Resources/devices.json`; the repo sample is `Fixtures/devices.json`.
- HomeKit logic is tested through snapshots (`HAPAccessorySnapshot`), never through HomeKit types.
- `HomeKitAdapter` has no tests: it compiles to an empty module under `swift test` on macOS. It is exercised only by
  the Catalyst app, with `scripts/homekit-probe.sh` (read-only by default; needs a signed build and a real Home).
- No coverage gate applies.
- Trigger tests use `TriggerHarness` (`Tests/DeviceKitTests/Triggers/TriggerTestSupport.swift`): `ManualClock`, a
  sentinel trigger that proves earlier events are processed (`settle()`), and `waitUntil("what") { fires in … }` on its
  recorder, which is bounded (5 s) and records an issue naming the fires it had instead of hanging.

## Gotchas

- Adding a file to `HomeKitAdapter` without the `#if canImport(HomeKit)` wrapper breaks `swift build` on macOS.
- `DeviceBackend.write` returns the value as written (`-> JSONValue`, `@discardableResult`; `DeviceHub.write` passes
  it on). `HomeKitAdapter` builds it with `HomeKitMapping.writtenValue(_:for:in:)`: the number snapped to the
  step and clamped, lock words, and `color_hsb` laid over the service's current components. `SimulatedBackend`
  snaps a number to the fixture's `capability_ranges` (`CapabilityRange.snapped`) and returns what it stored, else
  its input. `DeviceActionExecutor` compares the confirmation and the early read-back with the written
  value, so a snapped write is `verified: true`; `requested_value` stays the request. Test backends
  (`ExecutorTestSupport`) have a `.snapping(step:notify:)` mode. PRD §12 still shows `write` returning nothing
  (owner's edit pending); the code is the newer.
- Coverings are no longer `custom`: `position` writes 0x7C and `percent_open` reads 0x6D (split like the garage
  door's `target_position` / `current_position`, which stay the garage enums only). A motor takes longer than the
  5 s verify window, so a merged pair would report `verified: false` on every write (ADR 0034 §5).
- `security_system` merges read (0x66) and write (0x67) like `lock`; an arming exit delay longer than the verify
  window gives `verified: false`, which a Flow can branch on.
- `Device.capabilityRanges` (`CapabilityRange`: min, max, step in the stored unit; ADR 0034 §6 note 2026-11-07)
  is filled by `HomeKitMapping.ranges` from `HAPMetadata` for numeric `passthrough` capabilities (colour
  temperature: kelvin bounds, no step). It is in `Device`'s `Codable` as `capability_ranges` (slug-keyed object,
  omitted when empty) but not in `devices_cache`: it returns with each enumeration, like `read_only_capabilities`.
  `CapabilityRange.snapped` is `HomeKitMapping.snap`'s rule (a parity test pins them). Flow validation still uses the
  static bounds (`target_temperature` 10 to 38 °C), so a device whose metadata is wider cannot be driven past them.
- A Battery service is folded into the other devices of its accessory, not listed as its own device.
- `transition_ms` on Device Action is accepted and ignored on HomeKit (no transition characteristic).
- Connection state and per-device reachability are independent signals (D-31, D-36).
- Pairing is not available in the app; accessories are added in Apple Home (ADR 0007). `HomeKitSetupSpike` only
  probes whether `HMAccessorySetupManager` works on Catalyst.
- `DeviceEventSource.register` accepts a device the hub does not know yet and skips the capability check for it.
- HomeKit on Mac Catalyst (SDK headers, 2026-11-30): `HMHomeManager.primaryHome` is deprecated "No longer
  supported" since iOS 16.1, so the adapter reads `HMHome.isPrimary`; `HMHome.homeAccessControl(for: currentUser)
  .isAdministrator` is available (Catalyst 14); HomeKit has no home location API (solar schedules keep Settings'
  location, ADR 0041 open question 1).

## Read next

- [ADR 0007](../../docs/adr/0007-homekit-only-device-backend-with-dal.md),
  [0016](../../docs/adr/0016-package-layering-homekit-import-rule.md),
  [0025](../../docs/adr/0025-homekit-adapter-design.md)
- `docs/PRD.md` §12 (DAL), §7.1 T1 and §7.2 A2 (Device Event, Device Action), `docs/DESIGN.md` §10 (health pill),
  `Fixtures/README.md`.
