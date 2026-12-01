import DeviceKit
import FlowEngine
import Foundation

/// Fixture-driven `DeviceBackend` for contributors without HomeKit devices and for CI (PRD §14: "A
/// HomeKit simulator backend (`SimulatedBackend` in DeviceKit, fixture-driven) so contributors …
/// and CI can run the app and tests end-to-end").
public actor SimulatedBackend: DeviceBackend {
    /// The backend id used when none is given (PRD §14).
    public static let defaultID = "simulated"

    public nonisolated let id: String

    private var devicesByID: [DeviceID: Device]
    private var homeList: [HomeInfo]
    private let subscribers = Subscribers<DeviceEvent>()
    private let homeSubscribers = Subscribers<[HomeInfo]>()

    /// Builds a simulated backend directly from an in-memory device list. `id` defaults to
    /// `"simulated"` but is settable so tests can register two simulated backends side by side
    /// (e.g. `"simulated"` and `"sim2"`). `homes` are the homes it reports (ADR 0041 §1); each device's own
    /// `home` says which it is in. Without homes it behaves as a backend without homes.
    public init(id: String = SimulatedBackend.defaultID, devices: [Device], homes: [HomeInfo] = []) {
        self.id = id
        devicesByID = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
        homeList = homes
    }

    /// Decodes `{ "devices": [ … ] }` — the shape of `Fixtures/devices.json` (PRD §14) — and builds
    /// the backend from it. Devices named in `sampleHardware` get those invented hardware facts (the fixture
    /// does not carry them, as `Device`'s coding never does); the others have none, so both cases show.
    /// Optional homes (ADR 0041 §1): a top-level `"homes": [{ "id", "name", "is_primary" }]` and a `"home"` id on
    /// each device that belongs to one (a device naming an unlisted home has none).
    public init(id: String = SimulatedBackend.defaultID, snapshotData: Data) throws {
        struct Snapshot: Decodable {
            let devices: [Device]
            let homes: [HomeInfo]?
        }
        struct DeviceHome: Decodable {
            let home: String?
        }
        struct HomeSnapshot: Decodable {
            let devices: [DeviceHome]
        }
        let decoder = JSONDecoder()
        let snapshot = try decoder.decode(Snapshot.self, from: snapshotData)
        let homesByDevice = try decoder.decode(HomeSnapshot.self, from: snapshotData).devices.map(\.home)
        let homes = snapshot.homes ?? []
        let byID = Dictionary(homes.map { ($0.id.rawValue, $0.ref) }) { first, _ in first }
        self.init(id: id, devices: zip(snapshot.devices, homesByDevice).map { device, home in
            var device = device
            device.hardware = device.hardware ?? Self.sampleHardware[device.name]
            device.home = home.flatMap { byID[$0] }
            return device
        }, homes: homes)
    }

    /// Invented manufacturer, model and firmware for some fixture devices, by name. The Front Door has no firmware
    /// and the Office Air Monitor only a manufacturer, so partial facts show too; every other device has none.
    public static let sampleHardware: [String: Device.Hardware] = [
        "Living Room Motion": Device.Hardware(manufacturer: "Aqara", model: "Motion Sensor P1", firmware: "1.0.0_0025"),
        "Living Room Lamp": Device.Hardware(manufacturer: "Nanoleaf", model: "Essentials A19", firmware: "3.5.10"),
        "Front Door": Device.Hardware(manufacturer: "Yale", model: "Assure Lock 2"),
        "Office Air Monitor": Device.Hardware(manufacturer: "Eve Systems"),
    ]

    public func connect() async throws {
        subscribers.emit(.backendStateChanged(backend: id, state: .connected))
    }

    public func devices() async throws -> [Device] {
        Array(devicesByID.values)
    }

    public func read(_ device: Device.ID, _ cap: Capability) async throws -> JSONValue {
        let found = try findDevice(device, supporting: cap)
        return found.value(of: cap) ?? .null
    }

    /// Writes `value` to `cap` on `device`. Throws `notWritable` when the device cannot write `cap`
    /// (`Device.canWrite`: D-109, and the fixture's `read_only_capabilities`, D-113) and `invalidValue` when
    /// `cap.validateWrite(value, on: device.type)` fails (ADR 0034 §5), in addition to the `read` errors.
    /// Keeps `on_off`/`brightness` consistent: writing a `brightness` above zero also turns the
    /// light on; writing `on_off` to `false` leaves the stored `brightness` unchanged (a light
    /// remembers its brightness while off, matching HomeKit's own semantics). A number on a capability the
    /// fixture gives a range (`capability_ranges`) is snapped and clamped as HomeKit would
    /// (`CapabilityRange.snapped`, ADR 0034 §6); otherwise the value as written is `value` itself. The returned
    /// value is what was stored and announced. A `custom(…)` capability is written as its raw value unless the
    /// fixture marks it read-only (`read_only_capabilities`, HomeKit's flag): the hub is the gate that lets one
    /// through only under a Writable alias that accepts the value (ADR 0037 §3), and this backend's own devices
    /// carry no alias.
    @discardableResult
    public func write(_ device: Device.ID, _ cap: Capability, _ value: JSONValue) async throws -> JSONValue {
        var found = try findDevice(device, supporting: cap)
        if cap.isVendor {
            guard !found.readOnlyCapabilities.contains(cap) else { throw DeviceError.notWritable(cap) }
        } else {
            guard found.canWrite(cap) else { throw DeviceError.notWritable(cap) }
            guard cap.validateWrite(value, on: found.type) else { throw DeviceError.invalidValue(cap, value) }
        }

        var value = value
        if let range = found.range(of: cap), let number = value.doubleValue, number.isFinite {
            value = .number(range.snapped(number))
        }
        let previous = found.value(of: cap)
        found.state[cap.stringValue] = value
        if cap == .brightness, let level = value.doubleValue, level > 0 {
            found.state[Capability.onOff.stringValue] = .bool(true)
        }
        found.lastSeen = Date()
        devicesByID[device] = found

        subscribers.emit(.stateChanged(device: device, capability: cap, value: value, previous: previous, at: Date()))
        return value
    }

    public nonisolated var events: AsyncStream<DeviceEvent> {
        subscribers.makeStream()
    }

    public func homes() async -> [HomeInfo] {
        homeList
    }

    public nonisolated var homeUpdates: AsyncStream<[HomeInfo]> {
        homeSubscribers.makeStream()
    }

    // MARK: - Test / UI helpers (PRD §14)

    /// Applies `event`'s state to the simulated snapshot and re-emits it to subscribers, so tests
    /// and the future Devices UI can drive the simulator without going through `write`.
    public func simulate(_ event: DeviceEvent) {
        switch event {
        case let .stateChanged(device, capability, value, _, _):
            devicesByID[device]?.state[capability.stringValue] = value
        case let .reachabilityChanged(device, reachable, _):
            devicesByID[device]?.reachable = reachable
        case let .deviceAdded(device):
            devicesByID[device.id] = device
        case let .deviceRemoved(device):
            devicesByID.removeValue(forKey: device)
        case .backendStateChanged:
            break
        }
        subscribers.emit(event)
    }

    /// Replaces the reported homes and announces them on `homeUpdates` (a home added or renamed in Apple Home).
    /// Devices keep their `home`: rename a home's devices with `simulate(.deviceAdded(_:))`.
    public func setHomes(_ homes: [HomeInfo]) {
        homeList = homes
        homeSubscribers.emit(homes)
    }

    /// A home vanishing from HomeKit (removed, or hidden by an iCloud hiccup; ADR 0041 open question 5): every
    /// device in it is removed (`deviceRemoved`), then the shorter home list is announced.
    public func removeHome(_ id: HomeID) {
        for device in devicesByID.values.filter({ $0.home?.id == id }).sorted(by: { $0.id.rawValue < $1.id.rawValue }) {
            devicesByID[device.id] = nil
            subscribers.emit(.deviceRemoved(device.id))
        }
        setHomes(homeList.filter { $0.id != id })
    }

    /// Sets a device's reachability and emits `reachabilityChanged`.
    public func setReachable(_ device: DeviceID, _ reachable: Bool) {
        devicesByID[device]?.reachable = reachable
        subscribers.emit(.reachabilityChanged(device: device, reachable: reachable, at: Date()))
    }

    /// Looks up `device`, checking it exists, supports `cap`, and is reachable — the three checks
    /// common to both `read` and `write` (PRD §14 task spec order: `deviceNotFound`,
    /// `unsupportedCapability`, `unreachable`).
    private func findDevice(_ device: Device.ID, supporting cap: Capability) throws -> Device {
        guard let found = devicesByID[device] else { throw DeviceError.deviceNotFound(device) }
        guard found.capabilities.contains(cap) else {
            throw DeviceError.unsupportedCapability(device, cap)
        }
        guard found.reachable else { throw DeviceError.unreachable(device) }
        return found
    }
}
