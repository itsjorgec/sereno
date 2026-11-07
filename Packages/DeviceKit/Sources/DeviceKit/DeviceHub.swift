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
    private var backendStates: [String: BackendState] = [:]
    private var backendErrors: [String: DeviceError] = [:]
    private var deviceCache: [DeviceID: Device] = [:]
    private var lastKnownValues: [DeviceID: [Capability: JSONValue]] = [:]
    private var subscribers: [UUID: AsyncStream<DeviceEvent>.Continuation] = [:]
    private var pumps: [String: Task<Void, Never>] = [:]

    public init() {}

    /// Registers a backend (or replaces the one previously registered under the same `id`). Does
    /// not connect it; call `connectAll()` afterward.
    public func register(_ backend: any DeviceBackend) {
        backends[backend.id] = backend
        if backendStates[backend.id] == nil {
            backendStates[backend.id] = .disconnected
        }
    }

    /// Connects every registered backend and refreshes the device cache from it. A backend that
    /// fails to connect does not throw out of this method: its state is recorded as `.disconnected`
    /// (`.notAuthorized` when access was refused, see `state(afterFailedConnect:reported:)`), its error
    /// is stored (`backendError(_:)`), and a `.backendStateChanged` event is emitted — one bad backend
    /// never blocks the others (PRD §12 reliability requirements).
    public func connectAll() async {
        for (backendID, backend) in backends {
            // Subscribe before connecting so a `.connected` event the backend emits synchronously
            // from within `connect()` is never missed (DeviceBackend.events fan-out contract).
            startPump(for: backend)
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

    /// The cached device list: populated by `connectAll()` and kept current by consuming every
    /// registered backend's `events` in a child `Task` this hub owns (cancelled in `shutdown()`).
    public func devices() async -> [Device] {
        Array(deviceCache.values)
    }

    /// A single cached device by id.
    public func device(_ id: DeviceID) -> Device? {
        deviceCache[id]
    }

    /// Reads a capability from `device`'s backend, routed by `DeviceID.backend`. Throws
    /// `DeviceError.backendNotFound` when no such backend is registered.
    public func read(_ device: DeviceID, _ capability: Capability) async throws -> JSONValue {
        guard let backend = backends[device.backend] else {
            throw DeviceError.backendNotFound(device.backend)
        }
        let value = try await backend.read(device, capability)
        setLastKnownValue(value, for: device, capability: capability)
        return value
    }

    /// Writes a capability through `device`'s backend, routed by `DeviceID.backend`. Throws
    /// `DeviceError.backendNotFound` when no such backend is registered. Returns the backend's value as written
    /// (after its snapping and clamping, `DeviceBackend.write`).
    @discardableResult
    public func write(_ device: DeviceID, _ capability: Capability, _ value: JSONValue) async throws -> JSONValue {
        guard let backend = backends[device.backend] else {
            throw DeviceError.backendNotFound(device.backend)
        }
        return try await backend.write(device, capability, value)
    }

    /// The most recent value observed for `capability` on `device`, updated from `stateChanged`
    /// events and from successful `read`s (PRD §7.1 T1 "previous value"; §7.2 A2 write-then-verify).
    public func lastKnownValue(_ device: DeviceID, _ capability: Capability) -> JSONValue? {
        lastKnownValues[device]?[capability]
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
            setLastKnownValue(value, for: device, capability: capability)
            deviceCache[device]?.state[capability.stringValue] = value
        case let .reachabilityChanged(device, reachable, _):
            deviceCache[device]?.reachable = reachable
        case let .deviceAdded(device):
            deviceCache[device.id] = device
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
