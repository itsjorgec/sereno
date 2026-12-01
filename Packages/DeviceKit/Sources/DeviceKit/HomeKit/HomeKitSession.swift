import FlowEngine
import Foundation

/// The HomeKit connection state machine `HomeKitAdapter` drives (ADR 0025 §1–§2, PRD §12 reliability
/// requirements). Pure: the adapter feeds it `SessionEvent`s translated from `HMHomeManagerDelegate` /
/// `HMAccessoryDelegate` callbacks and performs the returned `SessionEffect`s.
///
/// - Authorization: `notDetermined` → `connecting`; `authorized` → `connecting` + `enumerate`; denied or
///   restricted → `notAuthorized` (DESIGN §10's red "Not authorized" pill), `connectionError` set (the
///   adapter throws it from `connect()`).
/// - Home reload (`homesUpdated`, first or later): re-map every accessory, emit `deviceAdded` /
///   `deviceRemoved` / `reachabilityChanged` for the diff against the previous set (a device whose name, room,
///   type, capabilities, hardware (manufacturer, model, firmware) or home (ADR 0041) changed is re-emitted as
/// `deviceAdded`, an
///   upsert in `DeviceHub`, never a `stateChanged`), `subscribeAll`, and `reconcile` the devices
///   that survived the reload (missed transitions, PRD §7.1 T1).
/// - Read/subscribe failures back off per accessory: 1, 2, 4 … 60 s; a success resets the accessory.
/// - `wake` (the app forwards `NSWorkspace.didWakeNotification`): `reconnecting`, `subscribeAll`, reconcile all;
///   the next `subscribed` or `homesUpdated` returns to `connected`.
public struct HomeKitSession: Sendable {
    /// `HMHomeManagerAuthorizationStatus`, reduced.
    public enum Authorization: Sendable, Hashable, Codable {
        case notDetermined
        case authorized
        case denied(restricted: Bool)
    }

    public enum SessionEvent: Sendable, Hashable {
        case authorizationChanged(Authorization)
        /// Every accessory of every home (ADR 0025 §2), each snapshot carrying its home, and every home, also the
        /// ones without accessories (ADR 0041 §1; their `deviceCount` is ignored: the session counts).
        case homesUpdated([HAPAccessorySnapshot], homes: [HomeInfo], at: Date)
        /// Characteristics with notifications enabled after a `subscribeAll`.
        case subscribed(count: Int)
        case subscribeFailed(accessory: String)
        case subscribeSucceeded(accessory: String)
        case readFailed(accessory: String)
        case readSucceeded(accessory: String)
        case reachabilityChanged(accessory: String, reachable: Bool, at: Date)
        case eventReceived(at: Date)
        case wake
    }

    public enum SessionEffect: Sendable, Hashable {
        /// Wait for / walk `HMHomeManager.homes` and send `homesUpdated`.
        case enumerate
        /// Enable notifications on every bound characteristic, then send `subscribed(count:)`.
        case subscribeAll
        case emit([DeviceEvent])
        /// Retry the failed read/subscribe for this accessory after the delay.
        case retry(accessory: String, after: TimeInterval)
        /// Read these devices' bound characteristics and emit `stateChanged` where they differ from the hub.
        case reconcile([DeviceID])
    }

    /// Upper bound of the per-accessory backoff (ADR 0025 §1).
    public static let maxRetryDelay: TimeInterval = 60

    /// Backoff delay for the n-th consecutive failure (1-based): 1, 2, 4, 8, 16, 32, 60, 60, …
    public static func retryDelay(attempt: Int) -> TimeInterval {
        min(maxRetryDelay, TimeInterval(1 << min(max(attempt, 1) - 1, 6)))
    }

    public let backend: String
    public private(set) var backendState: BackendState = .disconnected
    public private(set) var authorization: Authorization = .notDetermined
    public private(set) var devices: [DeviceID: Device] = [:]
    private var reportedHomes: [HomeInfo] = []
    private var lastEventAt: Date?
    private var subscriptionCount = 0
    private var lastError: String?
    private var failures: [String: Int] = [:]
    private var hasEnumerated = false

    public init(backend: String = DeviceKit.homeKitBackendID) {
        self.backend = backend
    }

    public var health: HomeKitHealth {
        let reachable = devices.values.count(where: \.reachable)
        return HomeKitHealth(
            state: backendState,
            authorization: authorization,
            homes: homes.map(\.ref),
            lastEventAt: lastEventAt,
            subscriptionCount: subscriptionCount,
            reachableCount: reachable,
            unreachableCount: devices.count - reachable,
            lastError: lastError
        )
    }

    /// Every home of the last enumeration in display order (`HomeInfo.sorted`), each with the number of mapped
    /// devices in it (ADR 0041 §1).
    public var homes: [HomeInfo] {
        var counts: [HomeID: Int] = [:]
        for device in devices.values {
            if let id = device.home?.id {
                counts[id, default: 0] += 1
            }
        }
        return HomeInfo.sorted(reportedHomes.map { home in
            var home = home
            home.deviceCount = counts[home.id] ?? 0
            return home
        })
    }

    /// The error `connect()` fails with while access is denied. `DeviceError` has no `notAuthorized` case yet,
    /// so it is `backendUnavailable` with reason `not_authorized`.
    public var connectionError: DeviceError? {
        guard case .denied = authorization else { return nil }
        return .backendUnavailable(backend: backend, reason: DeviceError.notAuthorizedReason)
    }

    /// Consecutive failures recorded for an accessory (0 after a success).
    public func retryAttempts(for accessory: String) -> Int {
        failures[accessory] ?? 0
    }

    public mutating func handle(_ event: SessionEvent) -> [SessionEffect] {
        switch event {
        case let .authorizationChanged(authorization):
            return authorizationChanged(to: authorization)
        case let .homesUpdated(accessories, homes, at):
            return homesUpdated(accessories, homes: homes, at: at)
        case let .subscribed(count):
            subscriptionCount = count
            return emitting(backendState == .reconnecting ? transition(to: .connected) : [])
        case let .subscribeFailed(accessory), let .readFailed(accessory):
            let isRead = if case .readFailed = event {
                true
            } else {
                false
            }
            return failed(accessory, operation: isRead ? "Read" : "Subscription")
        case let .subscribeSucceeded(accessory), let .readSucceeded(accessory):
            failures[accessory] = nil
            return []
        case let .reachabilityChanged(accessory, reachable, at):
            return reachabilityChanged(accessory: accessory, reachable: reachable, at: at)
        case let .eventReceived(at):
            lastEventAt = at
            return []
        case .wake:
            return wake()
        }
    }
}

private extension HomeKitSession {
    var isDenied: Bool {
        if case .denied = authorization {
            true
        } else {
            false
        }
    }

    mutating func authorizationChanged(to new: Authorization) -> [SessionEffect] {
        let previous = authorization
        authorization = new
        switch new {
        case .notDetermined:
            return emitting(transition(to: .connecting))
        case .authorized:
            guard previous != .authorized else { return [] }
            return emitting(transition(to: .connecting)) + [.enumerate]
        case let .denied(restricted):
            lastError = restricted ? "HomeKit access is restricted on this Mac" : "HomeKit access was denied"
            subscriptionCount = 0
            failures = [:]
            return emitting(transition(to: .notAuthorized))
        }
    }

    mutating func homesUpdated(_ accessories: [HAPAccessorySnapshot], homes: [HomeInfo], at: Date) -> [SessionEffect] {
        guard !isDenied else { return [] }
        reportedHomes = Dictionary(homes.map { ($0.id, $0) }) { first, _ in first }.values.map(\.self)
        hasEnumerated = true
        let mapped = accessories.flatMap { HomeKitMapping.devices(from: $0, backend: backend) }
        let current = Dictionary(mapped.map { ($0.id, $0) }) { first, _ in first }
        let events = transition(to: .connected) + Self.diff(from: devices, to: current, at: at)
        let retained = current.keys.filter { devices[$0] != nil }.sorted { $0.rawValue < $1.rawValue }
        devices = current
        let present = Set(accessories.map(\.uuid))
        failures = failures.filter { present.contains($0.key) }
        return emitting(events) + [.subscribeAll] + (retained.isEmpty ? [] : [.reconcile(retained)])
    }

    mutating func failed(_ accessory: String, operation: String) -> [SessionEffect] {
        let attempt = (failures[accessory] ?? 0) + 1
        failures[accessory] = attempt
        let delay = Self.retryDelay(attempt: attempt)
        lastError = "\(operation) failed for an accessory; retrying in \(Int(delay)) s"
        return [.retry(accessory: accessory, after: delay)]
    }

    mutating func reachabilityChanged(accessory: String, reachable: Bool, at: Date) -> [SessionEffect] {
        var events: [DeviceEvent] = []
        for id in sortedIDs where id.accessory == accessory && devices[id]?.reachable != reachable {
            devices[id]?.reachable = reachable
            events.append(.reachabilityChanged(device: id, reachable: reachable, at: at))
        }
        return emitting(events)
    }

    mutating func wake() -> [SessionEffect] {
        guard authorization == .authorized, hasEnumerated else { return [] }
        let ids = sortedIDs
        return emitting(transition(to: .reconnecting)) + [.subscribeAll] + (ids.isEmpty ? [] : [.reconcile(ids)])
    }

    var sortedIDs: [DeviceID] {
        devices.keys.sorted { $0.rawValue < $1.rawValue }
    }

    mutating func transition(to state: BackendState) -> [DeviceEvent] {
        guard backendState != state else { return [] }
        backendState = state
        return [.backendStateChanged(backend: backend, state: state)]
    }

    func emitting(_ events: [DeviceEvent]) -> [SessionEffect] {
        events.isEmpty ? [] : [.emit(events)]
    }

    static func diff(from old: [DeviceID: Device], to new: [DeviceID: Device], at: Date) -> [DeviceEvent] {
        var events: [DeviceEvent] = old.keys.filter { new[$0] == nil }
            .sorted { $0.rawValue < $1.rawValue }
            .map(DeviceEvent.deviceRemoved)
        for (id, device) in new.sorted(by: { $0.key.rawValue < $1.key.rawValue }) {
            guard let before = old[id] else {
                events.append(.deviceAdded(device))
                continue
            }
            let described = { (device: Device) in [device.name, device.room ?? "", device.type.rawValue] }
            if described(before) != described(device) || before.capabilities != device.capabilities
                || before.hardware != device.hardware || before.home != device.home
            {
                events.append(.deviceAdded(device))
            }
            if before.reachable != device.reachable {
                events.append(.reachabilityChanged(device: id, reachable: device.reachable, at: at))
            }
        }
        return events
    }
}
