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

    public init() {}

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
    @discardableResult
    public func write(_ device: DeviceID, _ capability: Capability, _ value: JSONValue) async throws -> JSONValue {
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
        return try await backend.write(device, target, value)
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
        for continuation in subscribers.values {
            continuation.finish()
        }
        subscribers.removeAll()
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
    }

    private func handle(_ event: DeviceEvent) {
        switch event {
        case let .stateChanged(device, capability, value, _, _):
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
