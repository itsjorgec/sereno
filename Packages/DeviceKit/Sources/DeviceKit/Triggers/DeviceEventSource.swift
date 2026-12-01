// DeviceEventSource — the trigger source that fires Device Event triggers (PRD §7.1 T1; ADR 0023 §5,
// ADR 0025 §2–§3).
//
// One source per `DeviceHub`. A loop task consumes `hub.events()` in order; each `stateChanged` updates the
// source's own last-seen map and is checked against every registered trigger on that device and capability.
// A `device_id: "any"` trigger is one registration matched by capability alone, so it sees every device that
// reports it, including devices paired later (ADR 0032 §2), only in the Flow's home when it has one (ADR 0041 §4).
// Debounced triggers collect changes in a window that
// closes on the injected clock; an `any` trigger keeps one window per device, so two sensors never share one. The
// source never talks to
// the runner: its handler is what the app wires to `RunCoordinator.start`.

import FlowEngine
import Foundation

/// Fires Device Event triggers through a handler closure (PRD §7.1 T1, ADR 0025 §3).
///
/// **Previous value**: the source's own last-seen value for the device and capability, falling back to the
/// event's `previous`; it is seeded from the hub's cached state when a trigger registers and when the source
/// starts. **Debounce** (`debounce_ms` > 0): the first matching change opens a window of that length on the
/// clock; later changes in the window replace its value; when it closes, the condition is checked once from
/// the value before the window to the last value in it, and at most one fire is emitted.
/// **Held for** (`held_for`, ADR 0025 §3 notes 2026-11-16): a change that makes a state condition true starts a hold
/// per trigger and device; a change that keeps it true leaves the hold alone, one that makes it false cancels it;
/// when the hold reaches `held_for` on the clock the trigger fires once, with `held_since` and `held_for_seconds`,
/// and not again until the condition has been false. A value that already satisfies the condition when a trigger
/// registers (or the source starts, or a device is added) starts a hold from when the source saw it change, else now.
/// **Reconcile** (ADR 0025 §2): after a reconnect or wake the app calls ``reconcile()``, which compares the
/// hub's current state with the last-seen map and processes a synthetic change for every difference. An event-like
/// capability (`button`) is only recorded, never fired: a press missed while stopped is not a press now.
public actor DeviceEventSource {
    private struct Key: Hashable {
        let device: DeviceID
        let capability: Capability
    }

    /// One observed change of a capability value.
    private struct Change {
        let key: Key
        let value: JSONValue
        let at: Date
    }

    /// A debounce window belongs to one trigger and one device (an `any` trigger can have several open).
    private struct WindowKey: Hashable {
        let action: ActionID
        let device: DeviceID
    }

    private struct Window {
        let token: UUID
        let previous: JSONValue?
        var latest: Change
        let task: Task<Void, Never>
    }

    /// When the source saw a value become what it is now, and the value before it (`held_for`'s start).
    private struct Stamp {
        let at: Date
        let previous: JSONValue?
    }

    /// One `held_for` hold of one trigger on one device (keyed like a debounce window): pending until it fires,
    /// then kept, fired, until the condition stops holding.
    private struct Hold {
        let token: UUID
        /// The key the device's value arrives under (a treated alias's custom, ADR 0037 §7).
        let valueKey: Key
        let since: Date
        let previous: JSONValue?
        var task: Task<Void, Never>?
        var fired: Bool
    }

    private let hub: DeviceHub
    private let clock: any SchedulerClock
    private let handler: @Sendable (DeviceTriggerFire) async -> Void

    private var registrations: [ActionID: DeviceTriggerRegistration] = [:]
    private var lastSeen: [Key: JSONValue] = [:]
    /// Each known device's home (`.some(nil)`: known, in no home), from the hub's snapshots and `deviceAdded`
    /// events, for `"any"` triggers scoped to a home (ADR 0041 §4). A device missing here is looked up in the hub
    /// when its first change arrives (``home(of:)``): a backend's devices reach the hub's cache at connect without
    /// a `deviceAdded`, so a change can precede the next snapshot.
    private var deviceHomes: [DeviceID: HomeID?] = [:]
    /// Keys whose `lastSeen` came from a hub snapshot (`register`, `start`, `reconcile`) and no event has been
    /// handled since. The hub updates its cache before the source's loop handles the event, so a snapshot can be
    /// ahead of the stream: when the first event on such a key carries the seeded value, the snapshot already held
    /// it, and the event's own `previous` is the value before the change (without this, a trigger registered before
    /// the hub knew the device misses the change that arrives as the backend connects).
    private var seededFromSnapshot: Set<Key> = []
    private var windows: [WindowKey: Window] = [:]
    /// When each watched value last changed, as this source saw it, or when a hold first assumed it.
    private var stamps: [Key: Stamp] = [:]
    private var holds: [WindowKey: Hold] = [:]
    /// The start of the stretch each trigger and device last fired for: a hold re-armed for the same stretch (after
    /// a stop, or when the Flow is saved again) is already fired, so one stretch never fires twice.
    private var firedStretches: [WindowKey: Date] = [:]
    private var loopTask: Task<Void, Never>?
    private var starting = false

    public init(
        hub: DeviceHub,
        clock: any SchedulerClock,
        handler: @escaping @Sendable (DeviceTriggerFire) async -> Void
    ) {
        self.hub = hub
        self.clock = clock
        self.handler = handler
    }

    // MARK: - Registration

    /// Validates and registers (or replaces) the Device Event trigger `actionID` (PRD §7.1 T1). Throws a
    /// ``DeviceTriggerError`` for a config `DeviceEventConfig` rejects, a device id that is not a `DeviceID`,
    /// an unknown capability, or a capability the device lacks. A device the hub does not know yet (its
    /// backend still connecting) is accepted; its capability is not checked. `device_id: "any"` registers once
    /// and watches the capability on every device (ADR 0032 §2) of the Flow's home `homeID` (ADR 0041 §4; `nil`, a
    /// Flow without a home: every device). `homeID` does not restrict a named device.
    public func register(
        flowID: FlowID,
        actionID: ActionID,
        slug: Slug,
        config: [String: JSONValue],
        homeID: HomeID? = nil
    ) async throws(DeviceTriggerError) {
        let devices = await hub.devices()
        let byID = learnHomes(devices)
        let registration = try DeviceTriggerRegistration.parse(
            flowID: flowID, slug: slug, config: config, homeID: homeID
        ) { byID[$0] }
        closeWindow(actionID)
        cancelHolds(actionID)
        registrations[actionID] = registration
        seed(registration, from: byID, snapshot: true)
        await armHolds(actionID, registration, from: byID)
    }

    /// Removes the trigger `actionID` and drops any open debounce window and `held_for` hold; nothing further fires
    /// for it.
    public func unregister(actionID: ActionID) {
        closeWindow(actionID)
        cancelHolds(actionID)
        registrations[actionID] = nil
    }

    /// The registered trigger ids, for the app and tests.
    public var registeredActionIDs: Set<ActionID> {
        Set(registrations.keys)
    }

    // MARK: - Lifecycle

    /// Subscribes to `hub.events()` and starts consuming it; seeds unknown last-seen values from the hub.
    /// The subscription is live when this returns.
    public func start() async {
        guard loopTask == nil, !starting else { return }
        starting = true
        let stream = await hub.events()
        let devices = await hub.devices()
        let byID = learnHomes(devices)
        for registration in registrations.values {
            seed(registration, from: byID, snapshot: true)
        }
        for (id, registration) in registrations.sorted(by: { $0.key.uuid.uuidString < $1.key.uuid.uuidString }) {
            await armHolds(id, registration, from: byID)
        }
        starting = false
        loopTask = Task { [weak self] in
            for await event in stream {
                guard !Task.isCancelled else { return }
                await self?.handle(event)
            }
        }
    }

    /// Cancels the event loop, every open debounce window and every `held_for` hold; registrations and the last-seen
    /// map are kept for a later `start()` (which re-arms the holds whose value still satisfies the condition) and
    /// ``reconcile()``.
    public func stop() {
        loopTask?.cancel()
        loopTask = nil
        for key in Array(windows.keys) {
            windows.removeValue(forKey: key)?.task.cancel()
        }
        for key in Array(holds.keys) {
            holds.removeValue(forKey: key)?.task?.cancel()
        }
    }

    /// Compares, for every registered device and capability, the hub's current value with the last-seen one
    /// and processes a change for each difference, stamped with the clock's time (ADR 0025 §2, PRD §7.1 T1
    /// "missed transitions during reconnect are reconciled by state diff"). A value never seen before, and any
    /// value of an event-like capability (`button`), is recorded without firing.
    public func reconcile() async {
        let now = await clock.now
        let devices = await hub.devices()
        let byID = learnHomes(devices)
        let watched = Set(registrations.values.flatMap { keys(for: $0, in: byID) })
        let ordered = watched.sorted {
            ($0.device.rawValue, $0.capability.stringValue) < ($1.device.rawValue, $1.capability.stringValue)
        }
        for key in ordered {
            guard let current = byID[key.device]?.value(of: key.capability) else { continue }
            // A press (event-like capability) has no state to reconcile: a cached press that differs from the
            // last one seen was missed, not happening now, so it is recorded as last seen and never fired.
            guard let last = lastSeen[key], key.capability.valueKind != .event else {
                if lastSeen[key] == nil {
                    seededFromSnapshot.insert(key)
                }
                lastSeen[key] = current
                continue
            }
            if !LooseValue.equal(last, current) {
                let treated = byID[key.device]?.treatedCapability(for: key.capability)
                await process(Change(key: key, value: current, at: now), eventPrevious: nil, treated: treated)
            }
        }
    }

    // MARK: - Events

    private func handle(_ event: DeviceEvent) async {
        switch event {
        case let .stateChanged(device, capability, value, previous, at):
            let change = Change(key: Key(device: device, capability: capability), value: value, at: at)
            // A custom's change also reaches triggers on the standard capability its treated alias gives this
            // device (ADR 0037 §7); events keep the custom slug.
            let treated = capability.isVendor ? await hub.device(device)?.treatedCapability(for: capability) : nil
            let home = await home(of: device)
            // The hub is asked only when a trigger on this change ignores Flow writes (ADR 0040 §7).
            let guarded = registrations.values.contains {
                $0.ignoreFlowWrites && $0.watches(device, in: home, capability, treatedAs: treated)
            }
            let byFlow = guarded ? await hub.attributedToFlow(event) : false
            await process(change, eventPrevious: previous, treated: treated, byFlow: byFlow)
        case let .deviceAdded(device):
            let byID = learnHomes([device])
            for registration in registrations.values {
                seed(registration, from: byID, snapshot: false)
            }
            for (id, registration) in registrations.sorted(by: { $0.key.uuid.uuidString < $1.key.uuid.uuidString }) {
                await armHolds(id, registration, from: byID)
            }
        case let .deviceRemoved(device):
            deviceHomes.removeValue(forKey: device)
        case .reachabilityChanged, .backendStateChanged:
            break
        }
    }

    /// Records `change` as last seen and offers it to every trigger on its device and capability, and on `treated`,
    /// the standard capability a treated alias gives that custom on the device. `byFlow` (the hub attributed the
    /// change to a Flow's write, ADR 0040 §7) suppresses only the fire of triggers with `ignore_flow_writes`: the
    /// last-seen value and stamps are updated as for any change, so the next fire's `previous_value` is this value.
    private func process(
        _ change: Change, eventPrevious: JSONValue?, treated: Capability? = nil, byFlow: Bool = false
    ) async {
        // A snapshot seed that already holds this event's value was taken after the change: the event's own
        // `previous` is the value before it. Otherwise the last-seen value wins over the event's.
        let seed = seededFromSnapshot.remove(change.key) != nil ? lastSeen[change.key] : nil
        let aheadOfStream = seed.map { LooseValue.equal($0, change.value) } ?? false
        let previous = (aheadOfStream ? eventPrevious : nil) ?? lastSeen[change.key] ?? eventPrevious
        lastSeen[change.key] = change.value
        if previous.map({ !LooseValue.equal($0, change.value) }) ?? true {
            stamps[change.key] = Stamp(at: change.at, previous: previous)
        }
        let home = deviceHomes[change.key.device].flatMap(\.self)
        let matching = registrations
            .filter { $0.value.watches(change.key.device, in: home, change.key.capability, treatedAs: treated) }
            .sorted { $0.key.uuid.uuidString < $1.key.uuid.uuidString }
        for (id, registration) in matching {
            let suppressed = byFlow && registration.ignoreFlowWrites
            if registration.heldForSeconds != nil {
                await hold(change, previous: previous, id: id, registration, mayStart: !suppressed)
            } else if suppressed {
                continue
            } else if registration.debounceMs > 0 {
                await collect(change, previous: previous, into: id, debounceMs: registration.debounceMs)
            } else if registration.fires(previous: previous, value: change.value) {
                await fire(id, registration, previous: previous, change: change)
            }
        }
    }

    // MARK: - Debounce

    /// Adds `change` to the open window of `id` on the change's device, or opens one that closes `debounceMs`
    /// later on the clock.
    private func collect(_ change: Change, previous: JSONValue?, into id: ActionID, debounceMs: Int) async {
        let key = WindowKey(action: id, device: change.key.device)
        if windows[key] != nil {
            windows[key]?.latest = change
            return
        }
        let deadline = await clock.now.addingTimeInterval(Double(debounceMs) / 1000)
        if windows[key] != nil {
            windows[key]?.latest = change
            return
        }
        let token = UUID()
        let clock = clock
        let task = Task { [weak self] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            await self?.windowElapsed(key, token: token)
        }
        windows[key] = Window(token: token, previous: previous, latest: change, task: task)
    }

    private func windowElapsed(_ key: WindowKey, token: UUID) async {
        guard let window = windows[key], window.token == token else { return }
        windows[key] = nil
        let id = key.action
        guard let registration = registrations[id],
              registration.fires(previous: window.previous, value: window.latest.value)
        else { return }
        await fire(id, registration, previous: window.previous, change: window.latest)
    }

    /// Closes every open window of `id` (one per device for an `any` trigger).
    private func closeWindow(_ id: ActionID) {
        for key in windows.keys where key.action == id {
            windows.removeValue(forKey: key)?.task.cancel()
        }
    }

    // MARK: - Held for (ADR 0025 §3, notes 2026-11-16)

    /// A change offered to a held trigger: one that makes the condition true starts a hold when none is open for
    /// the device; one that keeps it true changes nothing; one that makes it false cancels the hold (fired or not).
    /// `mayStart` is false for a change a Flow wrote on a trigger that ignores those: it can cancel a hold, not start
    /// one.
    private func hold(
        _ change: Change, previous: JSONValue?, id: ActionID, _ registration: DeviceTriggerRegistration,
        mayStart: Bool = true
    ) async {
        let key = WindowKey(action: id, device: change.key.device)
        guard registration.holds(change.value) else {
            holds.removeValue(forKey: key)?.task?.cancel()
            firedStretches[key] = nil
            return
        }
        guard holds[key] == nil, mayStart else { return }
        startHold(key, valueKey: change.key, since: change.at, previous: previous, registration)
    }

    /// Starts a hold for every device `registration` watches among `devices` whose value already satisfies the
    /// condition (registration, `start()`, a device added). The hold runs from when this source saw that value
    /// arrive, else from now (the stamp is then assumed, so a later re-arm finds the same stretch). A value the
    /// source has not caught up with yet (the hub's differs from the last seen) is left to its pending change.
    private func armHolds(
        _ id: ActionID, _ registration: DeviceTriggerRegistration, from devices: [DeviceID: Device]
    ) async {
        guard registration.heldForSeconds != nil else { return }
        let now = await clock.now
        guard registrations[id] != nil else { return }
        for valueKey in keys(for: registration, in: devices) {
            let key = WindowKey(action: id, device: valueKey.device)
            guard holds[key] == nil, let value = lastSeen[valueKey],
                  let current = devices[valueKey.device]?.value(of: valueKey.capability),
                  LooseValue.equal(value, current), registration.holds(value)
            else { continue }
            let stamp = stamps[valueKey] ?? Stamp(at: now, previous: nil)
            stamps[valueKey] = stamp
            startHold(key, valueKey: valueKey, since: stamp.at, previous: stamp.previous, registration)
        }
    }

    /// Opens the hold `key`, closing `held_for` after `since` on the clock; a stretch that already fired stays
    /// fired.
    private func startHold(
        _ key: WindowKey, valueKey: Key, since: Date, previous: JSONValue?, _ registration: DeviceTriggerRegistration
    ) {
        guard let seconds = registration.heldForSeconds else { return }
        let token = UUID()
        if firedStretches[key] == since {
            holds[key] = Hold(token: token, valueKey: valueKey, since: since, previous: previous, fired: true)
            return
        }
        firedStretches[key] = nil
        let deadline = since.addingTimeInterval(seconds)
        let clock = clock
        let task = Task { [weak self] in
            do {
                try await clock.sleep(until: deadline)
            } catch {
                return
            }
            await self?.holdElapsed(key, token: token)
        }
        holds[key] = Hold(token: token, valueKey: valueKey, since: since, previous: previous, task: task, fired: false)
    }

    private func holdElapsed(_ key: WindowKey, token: UUID) async {
        guard var held = holds[key], held.token == token, !held.fired,
              let registration = registrations[key.action], let seconds = registration.heldForSeconds,
              let value = lastSeen[held.valueKey], registration.holds(value)
        else { return }
        held.fired = true
        held.task = nil
        holds[key] = held
        firedStretches[key] = held.since
        await fire(
            key.action, registration, previous: held.previous,
            change: Change(key: held.valueKey, value: value, at: held.since),
            extra: [
                "held_since": .string(DeviceJSON.iso(held.since)),
                "held_for_seconds": .number(seconds),
            ]
        )
    }

    /// Cancels every hold of `id` (one per device for an `any` trigger); the fired stretches are kept.
    private func cancelHolds(_ id: ActionID) {
        for key in holds.keys where key.action == id {
            holds.removeValue(forKey: key)?.task?.cancel()
        }
    }

    // MARK: - Firing

    private func fire(
        _ id: ActionID,
        _ registration: DeviceTriggerRegistration,
        previous: JSONValue?,
        change: Change,
        extra: [String: JSONValue] = [:]
    ) async {
        let device = await hub.device(change.key.device)
        let capability = change.key.capability
        let previous = previous ?? .null
        // A custom with an alias reads with the owner's name and as the alias formats it (label, unit; ADR 0037 §1);
        // `value` stays raw.
        let alias = capability.isVendor ? device?.alias(for: capability) : nil
        let text = { (value: JSONValue) in
            alias?.text(value) ?? CapabilityValueFormatter.text(value, for: capability)
        }
        var event: [String: JSONValue] = [
            "device": DeviceJSON.summary(change.key.device, device),
            "capability": .string(capability.stringValue),
            "capability_name": .string(alias?.name ?? capability.displayName),
            "value": change.value,
            "value_text": .string(text(change.value)),
            "previous_value": previous,
            "previous_value_text": .string(text(previous)),
            "changed_at": .string(DeviceJSON.iso(change.at)),
        ]
        event.merge(extra) { _, new in new }
        await handler(DeviceTriggerFire(
            flowID: registration.flowID,
            actionID: id,
            slug: registration.slug,
            event: .object(event)
        ))
    }

    /// The device and capability pairs `registration` watches among `devices`: its device, or for `any` every
    /// device that reports the capability. A named device's trigger on a type-restricted legacy `custom(<UUID>)`
    /// also watches the capability it became (`legacyAlias`, ADR 0034 §7), so that pair is seeded and reconciled too.
    /// A treated standard capability is keyed by its custom (ADR 0037 §7), the slug its changes arrive under.
    private func keys(for registration: DeviceTriggerRegistration, in devices: [DeviceID: Device]) -> [Key] {
        let backend = { (device: DeviceID, capability: Capability) in
            Key(device: device, capability: devices[device]?.backendCapability(for: capability) ?? capability)
        }
        if let device = registration.deviceID {
            return [registration.capability, registration.legacyAlias].compactMap(\.self)
                .map { backend(device, $0) }
        }
        return devices.values
            .filter { $0.capabilities.contains(registration.capability) && registration.reaches(deviceIn: $0.home?.id) }
            .map { backend($0.id, registration.capability) }
    }

    /// Records each device's home and returns the devices by id.
    private func learnHomes(_ devices: [Device]) -> [DeviceID: Device] {
        for device in devices {
            deviceHomes.updateValue(device.home?.id, forKey: device.id)
        }
        return Dictionary(devices.map { ($0.id, $0) }) { first, _ in first }
    }

    /// The home of `device` as last learned; a device not learned yet is looked up in the hub once, and only while an
    /// `"any"` trigger scoped to a home needs the answer (ADR 0041 §4). `nil`: no home, or unknown to the hub.
    private func home(of device: DeviceID) async -> HomeID? {
        if let known = deviceHomes[device] {
            return known
        }
        guard registrations.values.contains(where: { $0.deviceID == nil && $0.homeID != nil }) else { return nil }
        guard let cached = await hub.device(device) else { return nil }
        return learnHomes([cached])[device]?.home?.id
    }

    /// Seeds unseen keys; `snapshot` when `devices` came from `hub.devices()` rather than from an event in order.
    private func seed(_ registration: DeviceTriggerRegistration, from devices: [DeviceID: Device], snapshot: Bool) {
        for key in keys(for: registration, in: devices) {
            guard lastSeen[key] == nil, let value = devices[key.device]?.value(of: key.capability) else { continue }
            lastSeen[key] = value
            if snapshot {
                seededFromSnapshot.insert(key)
            }
        }
    }
}
