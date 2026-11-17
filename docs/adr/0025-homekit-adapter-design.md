# 0025. HomeKit adapter: mapping, subscriptions, write verification, health, and the testing seam

- Status: Accepted
- Date: 2026-09-30
- Deciders: Jorge (verify semantics, probe permission, 2026-09-30); orchestrator (Claude Fable 5.1)
- PRD: §3 C1–C5, §7.1 T1, §7.2 A2, §12, §11.9; DESIGN §10; ADR 0007, 0016, 0017, 0023

## Context

PRD §12 fixes the `DeviceBackend` protocol, the closed `Capability` set, stable ids
`homekit:<accessory-UUID>:<service-UUID>`, and the reliability bar (re-subscription after `HMHomeManager`
reloads, backoff reconnect, per-device reachability, write verification, a health panel). §3 C1 means the
adapter compiles only inside the Catalyst app and §3 C5 means it can only be exercised against a Home the Mac
is authorised for, so `swift test` cannot reach it. Slice 4 builds it; checkpoint (d) sits before the first
write to a real accessory.

## Decision

### 1. Two layers: a pure core in `DeviceKit`, a thin wrapper in `HomeKitAdapter`

Everything that can be tested without HomeKit lives in `DeviceKit` as pure Swift over plain value types:
- `HomeKitMapping`: HAP service UUID → `DeviceType` + capability list; HAP characteristic UUID ↔ `Capability`
  (On, Brightness, ColorTemperature, Hue+Saturation, CurrentTemperature, CurrentRelativeHumidity,
  MotionDetected, ContactSensorState, OccupancyDetected, LockCurrentState/LockTargetState,
  TargetDoorState/CurrentDoorState and TargetPosition/CurrentPosition, BatteryLevel, OutletInUse,
  AirQuality, CarbonDioxideLevel, CurrentAmbientLightLevel, LeakDetected, SmokeDetected,
  ProgrammableSwitchEvent); every unmapped characteristic surfaces as `custom("<UUID>")` so nothing is
  inaccessible (PRD §12). Value normalisation both ways: mireds ↔ kelvin, HAP enums ↔ our enum strings,
  hue/saturation/brightness ↔ `color_hsb` objects, 0/1 ↔ booleans.

  *Note 2026-11-06:* the "TargetPosition/CurrentPosition" clause above never matched the code: `HomeKitMapping`
  kept the Window Covering, Door and Window positions `custom`, and `target_position` / `current_position` are
  the garage door's `TargetDoorState` / `CurrentDoorState` enums only. ADR 0034 §5 supersedes the clause: the
  percentage positions are the new `position` (0x7C, writable) and `percent_open` (0x6D), and ADR 0034 §2 holds
  the full mapping list this ADR's list grew into.
- `HomeKitSession`: the state machine the wrapper drives — authorization (`notDetermined`, `authorized`,
  `restricted`/denied → `BackendState.disconnected` with `DeviceError.notAuthorized`), home reload
  (re-enumerate, diff devices, re-subscribe every mapped characteristic), read/subscribe failure backoff
  (1, 2, 4 … 60 s per accessory, reset on success), subscription counts, last event time.
- `HomeKitHealth`: the snapshot DESIGN §10's health pill and Settings › HomeKit show (state, home name,
  last event time, subscription count, reachable/unreachable counts, last error).
- `DeviceEventSource` and `DeviceActionExecutor` (§3, §4 below) — backend-agnostic, tested on
  `SimulatedBackend`.

`HomeKitAdapter` (the only module importing HomeKit, ADR 0016) owns `HMHomeManager`, enumerates
homes → accessories → services into `Device`s through `HomeKitMapping`, enables notifications on every
mapped characteristic, turns `HMAccessoryDelegate` callbacks into `DeviceEvent`s, tracks reachability from
`accessoryDidUpdateReachability`, and performs raw reads and writes. It logs through `os.Logger`
(subsystem `sereno.devicekit`, category `homekit`) with accessory names and values marked `.private`.

### 2. Subscriptions and reconnect

On `connect()` the adapter waits for the first `homeManagerDidUpdateHomes` (or the authorization update that
denies it), enumerates every home the manager exposes (all homes, not only the primary), and subscribes.
`homeManagerDidUpdateHomes` at any later time re-runs enumeration, emits `deviceAdded`/`deviceRemoved` for the
diff, and re-subscribes; missed transitions are reconciled by comparing each characteristic's current value
with the hub's last-known value and emitting `stateChanged` for differences (PRD §7.1 T1). A Mac wake is
handled the same way (the app forwards `NSWorkspace.didWakeNotification` to `resubscribeAll()`).

*Note 2026-11-16 (fast on/off):* a light switched on and off within a second produced only the on: HomeKit never
delivered a callback that read `false`, and nothing re-read the light, so Sereno kept it "on" until the next wake or
reload. Two rules now hold. **Settle read:** every notification for a characteristic that backs a state capability
(never an event-like one such as `button`) of a reachable, readable accessory schedules one read of that
characteristic `HomeKitAdapter.settleDelay` (1.5 s) after it; a later notification for the same characteristic
reschedules it, so a burst costs one read per characteristic. The result goes through
`HomeKitStateTracker.recordRead` and `reconcile`, so a missed change is an ordinary `stateChanged` (log row,
trigger, last-known value). **Stale-read guard:** a read result is recorded only if no notification for its
characteristic arrived while it was out (`HomeKitStateTracker.notificationCount`, `recordRead`), and
`DeviceHub.read` updates `lastKnownValue` only if no `stateChanged` for that device and capability was handled
meanwhile; the caller still receives what it read.

### 3. Device Event trigger (`DeviceEventSource`, PRD §7.1 T1)

One source per `DeviceHub`, consuming its event stream; per registered trigger (`DeviceEventConfig`): match
`device_id` + `capability`; apply `condition` against `(previous, value)` — `changed`, `equals`,
`greater_than`, `less_than`, `between` (inclusive), `crosses_above`/`crosses_below` (previous on one side,
value on the other; unknown previous never crosses); `only_if_changed` (default true) drops events whose
value equals the previous; `debounce_ms` coalesces to the last event in the window through the injected
`SchedulerClock`. Emits `{ device: { id, name, room, type }, capability, value, previous_value, changed_at }`
to `RunCoordinator.start`.

*Note 2026-11-05:* an event-like capability (`button`, `Capability.ValueKind.event`) has no state, so every press
counts: `only_if_changed` never drops it and `changed` holds even when it equals the last press. `previous_value`
still carries the last press, and a debounce window still closes on its last press with at most one fire.
Reconcile never fires a press: a cached press that differs from the last one seen is only recorded, since it was
missed, not made now.

*Notes (2026-11-16): held_for.* At the owner's request ("toilet light off for 10 minutes → read fan → fan on? →
fan off": one run per real ten-minute-off, not one per light-off plus a Delay), the trigger gains an optional config
field, not a new action type (ADR 0005 stands):

- `held_for`: a duration in Delay's spelling (`"30s"`, `"5m"`, `"1h30m"`, or a number of seconds), parsed by
  `DurationLiteral`, at least 1 s; no template. Omitted or `null` keeps the behaviour above.
- It needs a condition that describes a state: `equals`, `greater_than`, `less_than` or `between`. With `changed`,
  `crosses_above` or `crosses_below` it is a `ConfigIssue` ("held_for needs a condition that describes a state:
  equals, greater_than, less_than or between."), and so is `held_for` with `debounce_ms` > 0 ("held_for and
  debounce_ms cannot be combined."). A button (event-like capability) has no state to hold; registration refuses
  `held_for` on it.
- Per trigger and device (an `any` trigger holds per device): a change that makes the condition true while it was
  not already true starts a hold; a change that makes it false cancels it; a change that keeps it true (26 → 27 for
  `greater_than 25`) neither restarts nor cancels it. When the hold reaches `held_for` on the injected clock, the
  trigger fires once; nothing fires again until the condition has been false and true again. `only_if_changed` has
  no effect on a held trigger (a repeated value keeps the condition as it is). Unregistering the trigger cancels its
  holds; stopping the source cancels pending holds (a hold that already fired stays fired, so a wake does not
  fire it twice), and `start()` re-arms a hold for every value that still satisfies the condition.
- Registration (app start, Flow enabled, `start()` after a stop, and a device the hub adds later): when the value
  already known satisfies the condition, a hold starts at once. Its start is the time this source last saw that
  value change, when it saw it (a Flow enabled while the light has been off for an hour fires at once); otherwise
  the registration time. The hub keeps no per-capability change time, so at app start it is the registration time.
- The fired event is the usual payload with `value` the current value, `previous_value` the value before the hold
  started (`null` when unknown), `changed_at` when the hold started, plus `held_since` (ISO-8601, the same instant as
  `changed_at`) and `held_for_seconds` (the configured duration in seconds, a number).

### 4. Device Action (`DeviceActionExecutor`, PRD §7.2 A2)

Decodes `DeviceActionConfig`; for each target device: the capability must be in `Capability.isWritable`
(`capability_not_writable`), the rendered value must pass `Capability.validate` (`invalid_value`), the device
must be reachable per the hub (`device_unreachable`); write through the hub; when `verify` (default true)
wait up to 5 s for a `stateChanged` on that device/capability or fall back to a read; emit
`{ device, capability, requested_value, confirmed_value, verified, latency_ms }`. **A mismatch after 5 s is
not an error**: `verified: false` lets a Flow branch on it (Jorge, 2026-09-30); only unreachability and
backend failures are errors. `device_ids[]` writes sequentially and emits an array of results.
`transition_ms` is accepted and ignored on HomeKit (no transition characteristic), documented.

### 5. Probe, spike, and checkpoint (d)

`--homekit-probe` launches the app into a read-only console (authorization, homes, accessories, services,
characteristic values, live events through the real adapter and `DeviceHub`) so the wrapper is verified on
Jorge's Home before any Flow touches it; Jorge granted the permission prompt on 2026-09-30. The §3 C3 spike is
a button in the probe that calls `HMAccessorySetupManager` and a research note recording the result; §2.4
"no device pairing" changes only if it works. Checkpoint (d): the first `write` to a real accessory happens
from the probe, on a lamp or plug Jorge names, with him present.

## Consequences

### Positive
- Every mapping, condition, verify and reconnect rule is unit-tested on plain values; the HomeKit wrapper is
  small enough to review by reading.
- Unmapped characteristics are usable from day one.

### Negative / risks
- The wrapper is verified only by the probe on one Home; other accessory types need contributors' Homes.
- HomeKit delivers no transition control; `transition_ms` is a no-op until another backend supports it.

## Alternatives considered

- **Testing the wrapper with HomeKit's simulator** — no HomeKit Accessory Simulator on Catalyst; rejected.
- **Only the primary home** — rejected: users with several homes would lose accessories silently.
- **Failing the action on an unverified write** — rejected by Jorge; a branchable `verified` flag is more
  useful for automation.

## Related

- 0007 (HomeKit-only backend), 0016 (import rule), 0017 (actors), 0023 (runner the trigger feeds),
  `docs/research/2026-09-19-homekit-catalyst-verification.md`
