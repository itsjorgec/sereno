import FlowEngine
import Foundation

/// Central registry, connection manager, and multi-subscriber event fan-out for every registered
/// `DeviceBackend` (PRD §12; ADR 0007's additive-adapter design; PRD §5.3 "`DeviceHub` actor in
/// DeviceKit").
///
/// `DeviceHub` is the single point `FlowEngine` and `FlowUI` depend on: it owns backend lifecycle
/// (`connectAll`), a device cache kept current from backend events, a last-known-value cache per
/// capability, and a fan-out `events()` stream so multiple independent subscribers (the trigger
/// runner, the Devices view, …) each see every event.
public actor DeviceHub {
    private var backends: [String: any DeviceBackend] = [:]
    /// Backend ids in registration order, so pumps start and connects begin in a stable order.
    private var backendOrder: [String] = []
    private var backendStates: [String: BackendState] = [:]
    private var backendErrors: [String: DeviceError] = [:]
    private var deviceCache: [DeviceID: Device] = [:]
    private var lastKnownValues: [DeviceID: [Capability: JSONValue]] = [:]
    /// `stateChanged` events handled per device and capability, so `read` never overwrites a newer one.
    private var changeCounts: [DeviceID: [Capability: Int]] = [:]
    private var subscribers: [UUID: AsyncStream<DeviceEvent>.Continuation] = [:]
    private var pumps: [String: Task<Void, Never>] = [:]
    private var aliases = CapabilityAliasTable.empty
    /// Each backend's last reported homes (ADR 0041 §1), by backend id.
    private var backendHomes: [String: [HomeInfo]] = [:]
    private var homePumps: [String: Task<Void, Never>] = [:]
    private var homeSubscribers: [UUID: AsyncStream<HomeChange>.Continuation] = [:]

    /// Flow-write guard (ADR 0040 §7).
    private let clock: any SchedulerClock
    /// How long after a `.flow` write a change of the same value counts as that write's effect.
    public nonisolated let flowWriteWindow: TimeInterval
    private var recentWrites: [WriteKey: RecentWrite] = [:]
    /// `.flow` writes awaiting their backend, per key.
    private var flowWritesInFlight: [WriteKey: Int] = [:]
    /// Changes handled on a key while a `.flow` write to it was in flight (a backend may announce a write before it
    /// returns); the write matches its value against them when it returns.
    private var changesDuringFlowWrite: [WriteKey: [DeviceEvent]] = [:]
    /// `attributedToFlow` callers waiting for a key's in-flight `.flow` writes to return, by waiter id; resumed
    /// `true` when the writes return, `false` when ``flowWriteWindow`` passes first.
    private var attributionWaiters: [Int: (key: WriteKey, continuation: CheckedContinuation<Bool, Never>)] = [:]
    private var nextAttributionWaiter = 0
    /// The latest changes attributed to a `.flow` write, oldest first, capped at ``attributedLimit``.
    private var attributed: [DeviceEvent] = []
    private static let attributedLimit = 256

    /// `clock` times the flow-write window (`flowWriteWindow`, ADR 0040 §7: the Device Action's verify window).
    public init(clock: any SchedulerClock = SystemClock(), flowWriteWindow: TimeInterval = 5) {
        self.clock = clock
        self.flowWriteWindow = flowWriteWindow
    }

    /// Registers a backend (or replaces the one previously registered under the same `id`). Does
    /// not connect it; call `connectAll()` afterward.
    public func register(_ backend: any DeviceBackend) {
        if backends[backend.id] == nil {
            backendOrder.append(backend.id)
        }
        backends[backend.id] = backend
        if backendStates[backend.id] == nil {
            backendStates[backend.id] = .disconnected
        }
    }

    /// Connects every registered backend at once and refreshes the device cache from each as it connects. A
    /// backend that fails to connect does not throw out of this method: its state is recorded as `.disconnected`
    /// (`.notAuthorized` when access was refused, see `state(afterFailedConnect:reported:)`), its error
    /// is stored (`backendError(_:)`), and a `.backendStateChanged` event is emitted — one bad or slow backend
    /// never blocks the others (PRD §12 reliability requirements): each connects in its own child task, so a
    /// backend registered after HomeKit's ~8 s first connect is connected, listed and pumping events meanwhile.
    /// Returns once every backend has finished connecting.
    public func connectAll() async {
        let ordered = backendOrder.compactMap { backends[$0] }
        // Subscribe before connecting so a `.connected` event the backend emits synchronously
        // from within `connect()` is never missed (DeviceBackend.events fan-out contract).
        for backend in ordered {
            startPump(for: backend)
        }
        await withTaskGroup(of: Void.self) { group in
            for backend in ordered {
                group.addTask { await self.connect(backend) }
            }
        }
    }

    /// Connects one backend and caches its devices; runs concurrently with the others (the actor is free while
    /// `connect()` and `devices()` are suspended).
    private func connect(_ backend: any DeviceBackend) async {
        let backendID = backend.id
        do {
            try await backend.connect()
            let fetched = try await backend.devices()
            for device in fetched {
                deviceCache[device.id] = device
            }
            await updateHomes(backend.homes(), from: backendID)
            backendStates[backendID] = .connected
            backendErrors[backendID] = nil
        } catch {
            let deviceError = (error as? DeviceError) ?? .backendUnavailable(
                backend: backendID,
                reason: String(describing: error)
            )
            let state = Self.state(afterFailedConnect: deviceError, reported: backendStates[backendID])
            backendStates[backendID] = state
            backendErrors[backendID] = deviceError
            emit(.backendStateChanged(backend: backendID, state: state))
        }
    }

    /// The state a failed `connect()` leaves: `notAuthorized` when access was refused, whether the backend said so
    /// on its events first (HomeKitAdapter does, then throws) or only through the error; `disconnected` otherwise.
    /// A refused Home must keep reading as refused, or the permission sheet and the "Not authorized" pill never show.
    static func state(afterFailedConnect error: DeviceError, reported: BackendState?) -> BackendState {
        reported == .notAuthorized || error.isNotAuthorized ? .notAuthorized : .disconnected
    }

    /// The last-observed connection state for a registered backend; `nil` if no such backend is
    /// registered.
    public func backendState(_ id: String) -> BackendState? {
        backendStates[id]
    }

    /// The error recorded from the most recent failed `connect()` for `id`, if any.
    public func backendError(_ id: String) -> DeviceError? {
        backendErrors[id]
    }

    /// Installs the owner's capability aliases (ADR 0037 §7). From now on every device the hub hands out
    /// (`devices()`, `device(_:)`, a `deviceAdded` event) has the table laid over it, and `read` / `write` translate a
    /// treated standard slug to its custom. Nothing stored changes; the backends never see an alias.
    public func setCapabilityAliases(_ table: CapabilityAliasTable) {
        aliases = table
    }

    /// The table `setCapabilityAliases(_:)` installed last; empty until then.
    public var capabilityAliases: CapabilityAliasTable {
        aliases
    }

    /// The cached device list: populated by `connectAll()` and kept current by consuming every
    /// registered backend's `events` in a child `Task` this hub owns (cancelled in `shutdown()`).
    /// Each device has the alias table applied (`CapabilityAliasTable.apply(to:)`).
    public func devices() async -> [Device] {
        deviceCache.values.map(aliases.apply)
    }

    /// A single cached device by id, with the alias table applied.
    public func device(_ id: DeviceID) -> Device? {
        deviceCache[id].map(aliases.apply)
    }

    /// The cached devices of one home, with the alias table applied; `nil` is every device (a Flow without a home,
    /// ADR 0041 §4).
    public func devices(in home: HomeID?) -> [Device] {
        guard let home else { return deviceCache.values.map(aliases.apply) }
        return deviceCache.values.filter { $0.home?.id == home }.map(aliases.apply)
    }

    // MARK: - Homes (ADR 0041 §1)

    /// Every backend's homes in display order (`HomeInfo.sorted`), each `deviceCount` counted from the device
    /// cache now. Empty until a backend with homes connects, and for backends without homes.
    public var homes: [HomeInfo] {
        var counts: [HomeID: Int] = [:]
        for device in deviceCache.values {
            if let id = device.home?.id {
                counts[id, default: 0] += 1
            }
        }
        let merged = backendOrder.flatMap { backendHomes[$0] ?? [] }
        let unique = Dictionary(merged.map { ($0.id, $0) }) { first, _ in first }.values
        return HomeInfo.sorted(unique.map { home in
            var home = home
            home.deviceCount = counts[home.id] ?? 0
            return home
        })
    }

    /// The primary home (ADR 0041 §1): the one HomeKit flags, else the first by name; `nil` with no homes.
    public var primaryHome: HomeInfo? {
        HomeInfo.primary(of: homes)
    }

    /// A fresh stream of home-list changes from now on (never a replay; read ``homes`` for the current list). Each
    /// change carries the full list and the homes that appeared or vanished: a vanished home is the "home removed"
    /// signal of ADR 0041 open question 5 (the runtime marks `homes.removed_at`; nothing is disabled here). A change
    /// is emitted when a home is added, removed, renamed or changes its primary / administrator flag, not when only
    /// its device count changes.
    public func homeChanges() -> AsyncStream<HomeChange> {
        let subscriberID = UUID()
        return AsyncStream { continuation in
            homeSubscribers[subscriberID] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeHomeSubscriber(subscriberID) }
            }
        }
    }

    private func removeHomeSubscriber(_ id: UUID) {
        homeSubscribers.removeValue(forKey: id)
    }

    /// Records `reported` as `backendID`'s homes and announces the difference, if any.
    private func updateHomes(_ reported: [HomeInfo], from backendID: String) {
        let before = homes
        backendHomes[backendID] = reported
        let after = homes
        let shape = { (homes: [HomeInfo]) in
            homes
                .map { HomeInfo(id: $0.id, name: $0.name, isPrimary: $0.isPrimary, isAdministrator: $0.isAdministrator)
                }
        }
        guard shape(before) != shape(after) else { return }
        let beforeIDs = Set(before.map(\.id))
        let afterIDs = Set(after.map(\.id))
        let change = HomeChange(
            homes: after,
            added: after.filter { !beforeIDs.contains($0.id) }.map(\.ref),
            removed: before.filter { !afterIDs.contains($0.id) }.map(\.ref)
        )
        for continuation in homeSubscribers.values {
            continuation.yield(change)
        }
    }

    /// Reads a capability from `device`'s backend, routed by `DeviceID.backend`. Throws
    /// `DeviceError.backendNotFound` when no such backend is registered. A treated standard capability is read as
    /// its custom (ADR 0037 §7).
    public func read(_ device: DeviceID, _ capability: Capability) async throws -> JSONValue {
        guard let backend = backends[device.backend] else {
            throw DeviceError.backendNotFound(device.backend)
        }
        let target = backendCapability(for: capability, on: device)
        let started = changeCounts[device]?[target] ?? 0
        let value = try await backend.read(device, target)
        // A `stateChanged` handled while the read was out is newer than it: keep that value (ADR 0025, 2026-11-16).
        if (changeCounts[device]?[target] ?? 0) == started {
            setLastKnownValue(value, for: device, capability: target)
        }
        return value
    }

    /// Writes a capability through `device`'s backend, routed by `DeviceID.backend`. Throws
    /// `DeviceError.backendNotFound` when no such backend is registered. Returns the backend's value as written
    /// (after its snapping and clamping, `DeviceBackend.write`). A treated standard capability is written as its
    /// custom; a `custom(…)` write reaches the backend only when the device can write it (a Writable alias, and
    /// HomeKit does not mark it read-only: `notWritable` otherwise) and the alias accepts the value (`invalidValue`
    /// otherwise), so no caller can write a vendor characteristic the owner did not open (ADR 0037 §3).
    /// Writes `value` and returns the backend's as-written value. A `.flow` write (ADR 0040 §7) is remembered per
    /// device and capability for ``flowWriteWindow`` so the change it produces is ``attributedToFlow(_:)``.
    @discardableResult
    public func write(
        _ device: DeviceID, _ capability: Capability, _ value: JSONValue, origin: WriteOrigin = .user
    ) async throws -> JSONValue {
        guard let backend = backends[device.backend] else {
            throw DeviceError.backendNotFound(device.backend)
        }
        let known = self.device(device)
        let target = known?.backendCapability(for: capability) ?? capability
        if target.isVendor {
            guard let known, known.canWrite(target) else { throw DeviceError.notWritable(target) }
            guard known.alias(for: target)?.validate(value) == true else {
                throw DeviceError.invalidValue(target, value)
            }
        }
        guard origin == .flow else {
            return try await backend.write(device, target, value)
        }
        let key = WriteKey(device: device, capability: target)
        flowWritesInFlight[key, default: 0] += 1
        let written: JSONValue
        do {
            written = try await backend.write(device, target, value)
        } catch {
            flowWriteFinished(key)
            throw error
        }
        let now = await clock.now
        if let index = changesDuringFlowWrite[key]?.firstIndex(where: { Self.changedValue($0).map {
            LooseValue.equal($0, written)
        } == true }) {
            if let change = changesDuringFlowWrite[key]?.remove(at: index) {
                markAttributed(change)
            }
        } else {
            recentWrites[key] = RecentWrite(value: written, at: now)
        }
        flowWriteFinished(key)
        return written
    }

    /// Whether `change` (a `stateChanged` this hub emitted) is the effect of a `.flow` write: same device and
    /// capability, a value `LooseValue.equal` to the as-written one, within ``flowWriteWindow`` of the write. One
    /// write explains one change. Attribution is by value and time, not by who touched the device: a person setting
    /// the same value inside the window is attributed too (ADR 0040 §7, the known miss). While a `.flow` write to
    /// the change's key is still awaiting its backend, this waits for it, at most ``flowWriteWindow`` on the clock:
    /// a write that has not returned by then did not produce this change in time, and the answer is `false`.
    public func attributedToFlow(_ change: DeviceEvent) async -> Bool {
        guard case let .stateChanged(device, capability, _, _, _) = change else { return false }
        let key = WriteKey(device: device, capability: capability)
        guard !attributed.contains(change), (flowWritesInFlight[key] ?? 0) > 0 else {
            return attributed.contains(change)
        }
        let deadline = await clock.now.addingTimeInterval(flowWriteWindow)
        while !attributed.contains(change), (flowWritesInFlight[key] ?? 0) > 0 {
            guard await waitForFlowWrites(on: key, until: deadline) else { return attributed.contains(change) }
        }
        return attributed.contains(change)
    }

    /// Suspends until `key`'s in-flight `.flow` writes return (`true`) or the clock reaches `deadline` (`false`).
    private func waitForFlowWrites(on key: WriteKey, until deadline: Date) async -> Bool {
        let id = nextAttributionWaiter
        nextAttributionWaiter += 1
        let clock = clock
        let timer = Task { [weak self] in
            try? await clock.sleep(until: deadline)
            guard !Task.isCancelled else { return }
            await self?.expireAttributionWaiter(id)
        }
        defer { timer.cancel() }
        return await withCheckedContinuation { attributionWaiters[id] = (key, $0) }
    }

    private func expireAttributionWaiter(_ id: Int) {
        attributionWaiters.removeValue(forKey: id)?.continuation.resume(returning: false)
    }

    private func flowWriteFinished(_ key: WriteKey) {
        let remaining = (flowWritesInFlight[key] ?? 1) - 1
        flowWritesInFlight[key] = remaining > 0 ? remaining : nil
        guard remaining <= 0 else { return }
        changesDuringFlowWrite[key] = nil
        for (id, waiter) in attributionWaiters where waiter.key == key {
            attributionWaiters[id] = nil
            waiter.continuation.resume(returning: true)
        }
    }

    private func markAttributed(_ change: DeviceEvent) {
        attributed.append(change)
        if attributed.count > Self.attributedLimit {
            attributed.removeFirst(attributed.count - Self.attributedLimit)
        }
    }

    private static func changedValue(_ event: DeviceEvent) -> JSONValue? {
        guard case let .stateChanged(_, _, value, _, _) = event else { return nil }
        return value
    }

    /// Matches a change against its key's recent `.flow` write (consuming it) or, while a write is in flight,
    /// keeps it for that write to match when it returns. `now` is the clock's time, read only when a slot exists.
    private func attribute(_ event: DeviceEvent, key: WriteKey, value: JSONValue, now: Date?) {
        if let slot = recentWrites[key], let now {
            if now.timeIntervalSince(slot.at) > flowWriteWindow {
                recentWrites[key] = nil
            } else if LooseValue.equal(slot.value, value) {
                recentWrites[key] = nil
                markAttributed(event)
                return
            }
        }
        if (flowWritesInFlight[key] ?? 0) > 0 {
            changesDuringFlowWrite[key, default: []].append(event)
        }
    }

    /// The most recent value observed for `capability` on `device`, updated from `stateChanged`
    /// events and from successful `read`s (PRD §7.1 T1 "previous value"; §7.2 A2 write-then-verify). A treated
    /// standard capability answers with its custom's value.
    public func lastKnownValue(_ device: DeviceID, _ capability: Capability) -> JSONValue? {
        lastKnownValues[device]?[backendCapability(for: capability, on: device)]
    }

    private func backendCapability(for capability: Capability, on device: DeviceID) -> Capability {
        guard !aliases.isEmpty, !capability.isVendor else { return capability }
        return self.device(device)?.backendCapability(for: capability) ?? capability
    }

    /// A fresh, independent event stream: every subscriber receives every event merged from every
    /// registered backend, from the moment it subscribes onward (multi-subscriber fan-out).
    public func events() -> AsyncStream<DeviceEvent> {
        let subscriberID = UUID()
        return AsyncStream { continuation in
            subscribers[subscriberID] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.removeSubscriber(subscriberID) }
            }
        }
    }

    /// Cancels every backend event pump and finishes every subscriber stream. Call once, when the
    /// hub itself is being torn down.
    public func shutdown() {
        for task in pumps.values {
            task.cancel()
        }
        pumps.removeAll()
        for task in homePumps.values {
            task.cancel()
        }
        homePumps.removeAll()
        for continuation in subscribers.values {
            continuation.finish()
        }
        subscribers.removeAll()
        for continuation in homeSubscribers.values {
            continuation.finish()
        }
        homeSubscribers.removeAll()
    }

    private func removeSubscriber(_ id: UUID) {
        subscribers.removeValue(forKey: id)
    }

    private func startPump(for backend: any DeviceBackend) {
        let backendID = backend.id
        pumps[backendID]?.cancel()
        let stream = backend.events
        pumps[backendID] = Task { [weak self] in
            for await event in stream {
                await self?.handle(event)
            }
        }
        homePumps[backendID]?.cancel()
        let homeStream = backend.homeUpdates
        homePumps[backendID] = Task { [weak self] in
            for await homes in homeStream {
                await self?.updateHomes(homes, from: backendID)
            }
        }
    }

    private func handle(_ event: DeviceEvent) async {
        switch event {
        case let .stateChanged(device, capability, value, _, _):
            let key = WriteKey(device: device, capability: capability)
            // The clock is read only when a `.flow` write left a slot here; nothing below suspends.
            let now = recentWrites[key] == nil ? nil : await clock.now
            attribute(event, key: key, value: value, now: now)
            changeCounts[device, default: [:]][capability, default: 0] += 1
            setLastKnownValue(value, for: device, capability: capability)
            deviceCache[device]?.state[capability.stringValue] = value
        case let .reachabilityChanged(device, reachable, _):
            deviceCache[device]?.reachable = reachable
        case let .deviceAdded(device):
            deviceCache[device.id] = device
            emit(.deviceAdded(aliases.apply(to: device)))
            return
        case let .deviceRemoved(device):
            deviceCache.removeValue(forKey: device)
        case let .backendStateChanged(backend, state):
            backendStates[backend] = state
        }
        emit(event)
    }

    private func setLastKnownValue(_ value: JSONValue, for device: DeviceID, capability: Capability) {
        lastKnownValues[device, default: [:]][capability] = value
    }

    private func emit(_ event: DeviceEvent) {
        for continuation in subscribers.values {
            continuation.yield(event)
        }
    }
}
