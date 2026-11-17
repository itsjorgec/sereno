import FlowEngine
import Foundation

/// One HomeKit characteristic, addressed by value: accessory and service instance UUIDs plus the
/// characteristic type. What the adapter hands its main-actor HomeKit holder to read or subscribe.
public struct HAPCharacteristicRef: Sendable, Hashable {
    public var accessory: String
    public var service: String
    public var characteristic: String

    public init(accessory: String, service: String, characteristic: String) {
        self.accessory = accessory
        self.service = service
        self.characteristic = characteristic.uppercased()
    }
}

/// The adapter's value-level view of the Home between reloads (ADR 0025 §1–§2): the latest accessory
/// snapshots, the bindings behind every device, and the last value published per device and capability.
/// Pure, so the notification → `stateChanged` routing and the reconcile diff are unit-tested; `HomeKitAdapter`
/// only translates HomeKit callbacks into `record`/`characteristicUpdated` calls.
///
/// - `load` replaces the snapshots on a home reload; devices seen before keep their last-known values so a
///   following `reconcile` finds the transitions HomeKit did not notify (PRD §7.1 T1).
/// - `characteristicUpdated` emits `stateChanged` for every capability the characteristic backs whose value
///   changed; `button` emits on every notification (a repeated press is a new event).
/// - Unknown values (`null`) never publish.
public struct HomeKitStateTracker: Sendable {
    public let backend: String
    private var accessories: [String: HAPAccessorySnapshot] = [:]
    private var mapped: [DeviceID: HomeKitMappedDevice] = [:]
    private var lastKnown: [DeviceID: [Capability: JSONValue]] = [:]
    private var seen: [DeviceID: Date] = [:]
    /// Notifications handled per characteristic, so a read that started before the latest one is known stale.
    private var notifications: [HAPCharacteristicRef: Int] = [:]

    public init(backend: String = DeviceKit.homeKitBackendID) {
        self.backend = backend
    }

    /// Accessory UUIDs, sorted.
    public var accessoryIDs: [String] {
        accessories.keys.sorted()
    }

    public func accessory(_ uuid: String) -> HAPAccessorySnapshot? {
        accessories[uuid]
    }

    public func mappedDevice(_ id: DeviceID) -> HomeKitMappedDevice? {
        mapped[id]
    }

    /// The last value published for a device's capability.
    public func lastKnownValue(_ id: DeviceID, _ capability: Capability) -> JSONValue? {
        lastKnown[id]?[capability]
    }

    /// When a value was last read or notified for the device (`Device.lastSeen`); `nil` before the first one.
    public func lastSeen(_ id: DeviceID) -> Date? {
        seen[id]
    }

    /// Every accessory snapshot with the values recorded since `load`, sorted by UUID.
    public var snapshots: [HAPAccessorySnapshot] {
        accessories.values.sorted { $0.uuid < $1.uuid }
    }

    /// Replaces every snapshot (home reload). Returns the devices not seen before, sorted: their last-known
    /// values are seeded from the snapshot (HomeKit's cached values, often empty until read — see `seed`).
    @discardableResult
    public mutating func load(_ snapshots: [HAPAccessorySnapshot]) -> [DeviceID] {
        accessories = Dictionary(snapshots.map { ($0.uuid, $0) }) { first, _ in first }
        var devices: [DeviceID: HomeKitMappedDevice] = [:]
        for accessory in snapshots {
            for device in HomeKitMapping.mappedDevices(from: accessory, backend: backend)
                where devices[device.device.id] == nil
            {
                devices[device.device.id] = device
            }
        }
        mapped = devices
        lastKnown = lastKnown.filter { devices[$0.key] != nil }
        seen = seen.filter { devices[$0.key] != nil }
        notifications = notifications.filter { accessories[$0.key.accessory] != nil }
        let added = devices.keys.filter { lastKnown[$0] == nil }.sorted { $0.rawValue < $1.rawValue }
        seed(added)
        return added
    }

    /// Makes the current values of these devices their last-known values without publishing (a device's
    /// first read is its baseline, not a transition).
    public mutating func seed(_ ids: [DeviceID]) {
        for id in ids {
            guard let device = mapped[id] else { continue }
            lastKnown[id] = currentValues(of: device)
        }
    }

    /// Current normalised state of a device, keyed by capability string (unknown values omitted).
    public func state(of id: DeviceID) -> [String: JSONValue] {
        guard let device = mapped[id] else { return [:] }
        return Dictionary(currentValues(of: device).map { ($0.key.stringValue, $0.value) }) { first, _ in first }
    }

    /// The normalised current value of one capability, `nil` if the device or capability is unknown.
    public func value(of id: DeviceID, _ capability: Capability) -> JSONValue? {
        guard let device = mapped[id], let binding = device.binding(for: capability),
              let accessory = accessories[id.accessory] else { return nil }
        return HomeKitMapping.value(of: binding, in: accessory)
    }

    /// The characteristics a read of this capability refreshes (every capability when `capability` is nil).
    public func readTargets(_ id: DeviceID, _ capability: Capability? = nil) -> [HAPCharacteristicRef] {
        guard let device = mapped[id] else { return [] }
        let bindings = device.bindings.filter { capability == nil || $0.capability == capability }
        return unique(bindings.flatMap { binding in
            binding.readCharacteristics.map {
                HAPCharacteristicRef(accessory: id.accessory, service: binding.serviceUUID, characteristic: $0)
            }
        }).filter { isReadable($0) }
    }

    /// Every bound characteristic of an accessory that supports notifications, in a stable order.
    public func subscriptionTargets(accessory uuid: String) -> [HAPCharacteristicRef] {
        let devices = mapped.values.filter { $0.device.id.accessory == uuid }
            .sorted { $0.device.id.rawValue < $1.device.id.rawValue }
        let refs = devices.flatMap { device in
            device.bindings.flatMap { binding in
                binding.readCharacteristics.map {
                    HAPCharacteristicRef(accessory: uuid, service: binding.serviceUUID, characteristic: $0)
                }
            }
        }
        return unique(refs).filter { characteristic($0)?.supportsNotification == true }
    }

    /// Stores a characteristic's raw HAP value without publishing (a read result before `reconcile`).
    /// Returns the devices whose bindings read it. When `at` is given and the value is known, those devices
    /// count as seen at that time (`lastSeen`).
    @discardableResult
    public mutating func record(_ value: JSONValue, for ref: HAPCharacteristicRef, at: Date? = nil) -> [DeviceID] {
        guard var accessory = accessories[ref.accessory],
              let serviceIndex = accessory.services.firstIndex(where: { $0.uuid == ref.service }),
              let charIndex = accessory.services[serviceIndex].characteristics
              .firstIndex(where: { $0.typeUUID.uppercased() == ref.characteristic }) else { return [] }
        accessory.services[serviceIndex].characteristics[charIndex].value = value
        accessories[ref.accessory] = accessory
        let ids = devices(reading: ref).map(\.device.id)
        if let at, !value.isNull {
            for id in ids {
                seen[id] = max(seen[id] ?? at, at)
            }
        }
        return ids
    }

    /// Updates an accessory's reachability in its snapshot.
    public mutating func setReachable(_ reachable: Bool, accessory uuid: String) {
        accessories[uuid]?.isReachable = reachable
    }

    /// How many notifications for `ref` were handled so far. Take it before a read starts and hand it to
    /// ``recordRead(_:for:startedAt:at:)``.
    public func notificationCount(_ ref: HAPCharacteristicRef) -> Int {
        notifications[ref] ?? 0
    }

    /// Stores a read result like ``record(_:for:at:)`` unless a notification for `ref` arrived after the read
    /// started (`startedAt` is ``notificationCount(_:)`` taken then): that notification is newer than the read, so
    /// the result is dropped and an empty list returned. Otherwise returns the devices whose bindings read it.
    @discardableResult
    public mutating func recordRead(
        _ value: JSONValue,
        for ref: HAPCharacteristicRef,
        startedAt count: Int,
        at: Date
    ) -> [DeviceID] {
        guard notificationCount(ref) == count else { return [] }
        return record(value, for: ref, at: at)
    }

    /// Whether a notification for `ref` gets a settle read (ADR 0025, 2026-11-16 note): it backs a state
    /// capability of a reachable accessory (never an event-like one such as `button`) and can be read.
    public func settles(_ ref: HAPCharacteristicRef) -> Bool {
        guard accessories[ref.accessory]?.isReachable == true, isReadable(ref) else { return false }
        return devices(reading: ref).contains { device in
            device.bindings.contains { reads($0, ref) && $0.capability.valueKind != .event }
        }
    }

    /// A notification: stores the value and publishes `stateChanged` for the capabilities it backs.
    public mutating func characteristicUpdated(_ value: JSONValue, for ref: HAPCharacteristicRef, at: Date)
        -> [DeviceEvent]
    {
        notifications[ref, default: 0] += 1
        record(value, for: ref, at: at)
        var events: [DeviceEvent] = []
        for device in devices(reading: ref) {
            for binding in device.bindings where reads(binding, ref) {
                events += publish(binding, of: device.device.id, at: at, force: binding.capability == .button)
            }
        }
        return events
    }

    /// Compares every capability of these devices with its last published value and publishes the
    /// differences (missed transitions after a reload, a wake, or a read).
    public mutating func reconcile(_ ids: [DeviceID], at: Date) -> [DeviceEvent] {
        var events: [DeviceEvent] = []
        for id in ids {
            guard let device = mapped[id] else { continue }
            for binding in device.bindings where binding.capability != .button {
                events += publish(binding, of: id, at: at, force: false)
            }
        }
        return events
    }
}

private extension HomeKitStateTracker {
    func characteristic(_ ref: HAPCharacteristicRef) -> HAPCharacteristicSnapshot? {
        accessories[ref.accessory]?.service(ref.service)?.characteristic(ref.characteristic)
    }

    func isReadable(_ ref: HAPCharacteristicRef) -> Bool {
        characteristic(ref)?.isReadable == true
    }

    func reads(_ binding: HAPBinding, _ ref: HAPCharacteristicRef) -> Bool {
        binding.serviceUUID == ref.service && binding.readCharacteristics
            .contains { $0.uppercased() == ref.characteristic }
    }

    func devices(reading ref: HAPCharacteristicRef) -> [HomeKitMappedDevice] {
        mapped.values
            .filter { $0.device.id.accessory == ref.accessory && $0.bindings.contains { reads($0, ref) } }
            .sorted { $0.device.id.rawValue < $1.device.id.rawValue }
    }

    func currentValues(of device: HomeKitMappedDevice) -> [Capability: JSONValue] {
        guard let accessory = accessories[device.device.id.accessory] else { return [:] }
        var values: [Capability: JSONValue] = [:]
        for binding in device.bindings {
            let value = HomeKitMapping.value(of: binding, in: accessory)
            if !value.isNull {
                values[binding.capability] = value
            }
        }
        return values
    }

    mutating func publish(_ binding: HAPBinding, of id: DeviceID, at: Date, force: Bool) -> [DeviceEvent] {
        guard let accessory = accessories[id.accessory] else { return [] }
        let value = HomeKitMapping.value(of: binding, in: accessory)
        let previous = lastKnown[id]?[binding.capability]
        guard !value.isNull, force || value != previous else { return [] }
        lastKnown[id, default: [:]][binding.capability] = value
        return [.stateChanged(device: id, capability: binding.capability, value: value, previous: previous, at: at)]
    }

    func unique(_ refs: [HAPCharacteristicRef]) -> [HAPCharacteristicRef] {
        var seen = Set<HAPCharacteristicRef>()
        return refs.filter { seen.insert($0).inserted }
    }
}
