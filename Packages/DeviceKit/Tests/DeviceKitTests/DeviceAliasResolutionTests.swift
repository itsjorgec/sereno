import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

/// A backend over one device that records the slugs it is asked to read and write, stores what is written and
/// announces it, so a test can see what the hub hands a backend (ADR 0037 §7: backends never see an alias).
actor RecordingBackend: DeviceBackend {
    nonisolated let id: String
    nonisolated let events: AsyncStream<DeviceEvent>
    private let continuation: AsyncStream<DeviceEvent>.Continuation
    private var device: Device
    private(set) var reads: [Capability] = []
    private(set) var writes: [Capability] = []

    init(device: Device) {
        id = device.id.backend
        self.device = device
        (events, continuation) = AsyncStream.makeStream(of: DeviceEvent.self)
    }

    func connect() async throws {}

    func devices() async throws -> [Device] {
        [device]
    }

    func read(_: DeviceID, _ cap: Capability) async throws -> JSONValue {
        reads.append(cap)
        return device.state[cap.stringValue] ?? .null
    }

    func write(_ target: DeviceID, _ cap: Capability, _ value: JSONValue) async throws -> JSONValue {
        writes.append(cap)
        let previous = device.state[cap.stringValue]
        device.state[cap.stringValue] = value
        continuation.yield(.stateChanged(device: target, capability: cap, value: value, previous: previous, at: Date()))
        return value
    }

    func emit(_ event: DeviceEvent) {
        continuation.yield(event)
    }
}

/// Shared characteristics and devices for the alias tests.
enum AliasFixture {
    static let consumption = "E863F10D-079E-48FF-8F27-9C2605A29F52"
    static let totalConsumption = "E863F10C-079E-48FF-8F27-9C2605A29F52"
    static let warmth = "A1B2C3D4-0000-4000-8000-0000000000C0"
    static let relay = "A1B2C3D4-0000-4000-8000-0000000000B0"
    static let mode = "A1B2C3D4-0000-4000-8000-0000000000A0"
    static let tvPlugID = ExecutorFixture.tvPlugID
    static let hubID = DeviceID(backend: "vendor", accessory: "hub", service: "1")

    /// A vendor hub with a °C reading, a boolean relay and a mode number, all custom.
    static let vendorHub = makeDevice(
        id: hubID, name: "Vendor Hub", room: "Office", type: .sensor,
        capabilities: [.custom(warmth), .custom(relay), .custom(mode)],
        state: ["custom(\(warmth))": 21.5, "custom(\(relay))": false, "custom(\(mode))": 1]
    )

    static func number(
        _ id: String,
        _ name: String,
        unit: String?,
        min: Double? = nil,
        max: Double? = nil,
        treatAs: Capability? = nil,
        writable: Bool = false
    ) -> CapabilityAlias {
        CapabilityAlias(
            characteristic: id,
            name: name,
            unit: unit,
            kind: .number(min: min, max: max, step: nil),
            treatAs: treatAs,
            writable: writable
        )
    }

    static func relayAlias(writable: Bool, treatAs: Capability? = .onOff, hidden: Bool = false) -> CapabilityAlias {
        CapabilityAlias(
            characteristic: relay,
            name: "Relay",
            kind: .toggle,
            treatAs: treatAs,
            writable: writable,
            hidden: hidden
        )
    }

    static func modeAlias(writable: Bool) -> CapabilityAlias {
        CapabilityAlias(
            characteristic: mode, name: "Mode",
            kind: .list([
                .init(raw: "0", label: "Off"),
                .init(raw: "1", label: "Light"),
                .init(raw: "2", label: "Deep"),
            ]),
            writable: writable
        )
    }

    static let warmthAlias = number(warmth, "Warmth", unit: "°C", treatAs: .temperature)

    static func vendorHub(_ aliases: [CapabilityAlias], device: Device = vendorHub) async
        -> (hub: DeviceHub, backend: RecordingBackend)
    {
        let backend = RecordingBackend(device: device)
        let hub = DeviceHub()
        await hub.register(backend)
        await hub.connectAll()
        await hub.setCapabilityAliases(CapabilityAliasTable(aliases))
        return (hub, backend)
    }
}

@Suite("Device alias resolution (ADR 0037 §1 to §3, §7)", .timeLimit(.minutes(1)))
struct DeviceAliasResolutionTests {
    typealias Fix = AliasFixture

    // MARK: - Names

    @Test("the alias names a custom everywhere it is read; HomeKit's own name and the id are the fallbacks")
    func names() async throws {
        let hub = try await ExecutorFixture.fixtureHub()
        let consumption = Capability.custom(Fix.consumption)
        let total = Capability.custom(Fix.totalConsumption)
        var plug = try #require(await hub.device(Fix.tvPlugID))
        #expect(plug.displayName(of: consumption) == "Characteristic E863F10D")
        #expect(plug.displayName(of: total) == "Total Consumption")

        await hub.setCapabilityAliases(CapabilityAliasTable([Fix.number(Fix.consumption, "Consumption", unit: "W")]))
        plug = try #require(await hub.device(Fix.tvPlugID))
        #expect(plug.displayName(of: consumption) == "Consumption")
        #expect(plug.displayName(of: total) == "Total Consumption")
        #expect(plug.capabilityNames == ["custom(\(Fix.totalConsumption))": "Total Consumption"], "HomeKit's stay")
        #expect(plug.capabilityAliases[consumption]?.unit == "W")
        #expect(plug.alias(for: consumption)?.text(plug.value(of: consumption) ?? .null) == "42.6 W")
        #expect(plug.capabilities == [.onOff, .powerState, consumption, total], "a plain alias adds nothing")
        let listed = await hub.devices().first { $0.id == Fix.tvPlugID }
        #expect(listed?.displayName(of: consumption) == "Consumption", "devices() hands out aliased devices too")

        await hub.setCapabilityAliases(.empty)
        #expect(await hub.device(Fix.tvPlugID)?.displayName(of: consumption) == "Characteristic E863F10D")
    }

    @Test("aliases are not coded: the cache, exports and diagnostics never see them")
    func notCoded() throws {
        let device = CapabilityAliasTable([Fix.warmthAlias]).apply(to: Fix.vendorHub)
        let decoded = try JSONDecoder().decode(Device.self, from: JSONEncoder().encode(device))
        #expect(decoded.capabilityAliases.isEmpty)
        #expect(decoded.aliasedCapabilities.isEmpty)
        #expect(decoded.characteristicMetadata.isEmpty)
        let encoded = try String(bytes: JSONEncoder().encode(device), encoding: .utf8)
        #expect(encoded?.contains("Warmth") == false)
    }

    // MARK: - Treated capability

    @Test("a treated alias adds its standard capability at its rank, readable through the custom's value")
    func treatedPresent() {
        let device = CapabilityAliasTable([Fix.warmthAlias, Fix.relayAlias(writable: false)]).apply(to: Fix.vendorHub)
        let warmth = Capability.custom(Fix.warmth)
        #expect(device.capabilities == [.onOff, .temperature, warmth, .custom(Fix.relay), .custom(Fix.mode)])
        #expect(device.aliasedCapabilities == [.temperature: warmth, .onOff: .custom(Fix.relay)])
        #expect(device.value(of: .temperature) == 21.5)
        #expect(device.state["temperature"] == nil, "state keeps the backend's slugs")
        #expect(device.displayName(of: .temperature) == "Temperature")
        #expect(device.displayName(of: warmth) == "Warmth")
        #expect(device.backendCapability(for: .temperature) == warmth)
        #expect(device.treatedCapability(for: warmth) == .temperature)
        #expect(device.alias(for: .temperature)?.name == "Warmth")
    }

    @Test("a device that reports the standard capability itself keeps its own; a mismatched Treat as adds nothing")
    func nativeWins() {
        var sensor = Fix.vendorHub
        sensor.capabilities.insert(.temperature, at: 0)
        sensor.state["temperature"] = 19
        let device = CapabilityAliasTable([Fix.warmthAlias]).apply(to: sensor)
        #expect(device.capabilities.count { $0 == .temperature } == 1)
        #expect(device.aliasedCapabilities.isEmpty)
        #expect(device.value(of: .temperature) == 19)

        let wrong = Fix.number(Fix.warmth, "Warmth", unit: "%", treatAs: .temperature)
        #expect(CapabilityAliasTable([wrong]).apply(to: Fix.vendorHub).aliasedCapabilities.isEmpty)
    }

    @Test("applying again with another table undoes the first; Hidden marks the custom and its treated capability")
    func reapplyAndHidden() {
        let first = CapabilityAliasTable([Fix.warmthAlias]).apply(to: Fix.vendorHub)
        let second = CapabilityAliasTable([Fix.relayAlias(writable: false, hidden: true)]).apply(to: first)
        #expect(!second.capabilities.contains(.temperature))
        #expect(second.capabilities.contains(.onOff))
        #expect(second.capabilityAliases.keys.sorted { $0.stringValue < $1.stringValue } == [.custom(Fix.relay)])
        #expect(second.isHidden(.custom(Fix.relay)))
        #expect(second.isHidden(.onOff))
        #expect(!second.isHidden(.custom(Fix.mode)))
        #expect(CapabilityAliasTable.empty.apply(to: second) == Fix.vendorHub)
    }

    @Test("a Number alias's bounds are the custom's range when the device reported none")
    func aliasRange() {
        let device = CapabilityAliasTable([Fix.number(
            Fix.warmth,
            "Warmth",
            unit: "°C",
            min: 5,
            max: 30,
            treatAs: .temperature
        )]).apply(to: Fix.vendorHub)
        #expect(device.range(of: .custom(Fix.warmth)) == CapabilityRange(min: 5, max: 30))
        #expect(device.range(of: .temperature) == CapabilityRange(min: 5, max: 30))
    }

    // MARK: - Translation

    @Test("read and lastKnownValue translate a treated slug; the backend only ever sees the custom")
    func readTranslation() async throws {
        let (hub, backend) = await Fix.vendorHub([Fix.warmthAlias])
        #expect(try await hub.read(Fix.hubID, .temperature) == 21.5)
        #expect(await backend.reads == [.custom(Fix.warmth)])
        #expect(await hub.lastKnownValue(Fix.hubID, .temperature) == 21.5)
        #expect(await hub.lastKnownValue(Fix.hubID, .custom(Fix.warmth)) == 21.5)
    }

    @Test("write translates a treated slug under Writable")
    func writeTranslation() async throws {
        let (hub, backend) = await Fix.vendorHub([Fix.relayAlias(writable: true)])
        #expect(try await hub.write(Fix.hubID, .onOff, true) == true)
        #expect(await backend.writes == [.custom(Fix.relay)])
        #expect(try await hub.read(Fix.hubID, .onOff) == true)
        #expect(await backend.reads == [.custom(Fix.relay)])
    }

    @Test("the hub refuses a custom write with Writable off, without an alias, or with a value the alias refuses")
    func hubRefuses() async throws {
        let (hub, backend) = await Fix.vendorHub([Fix.relayAlias(writable: false), Fix.modeAlias(writable: true)])
        await #expect(throws: DeviceError.notWritable(.custom(Fix.relay))) {
            try await hub.write(Fix.hubID, .onOff, true)
        }
        await #expect(throws: DeviceError.notWritable(.custom(Fix.relay))) {
            try await hub.write(Fix.hubID, .custom(Fix.relay), true)
        }
        await #expect(throws: DeviceError.notWritable(.custom(Fix.warmth))) {
            try await hub.write(Fix.hubID, .custom(Fix.warmth), 20)
        }
        await #expect(throws: DeviceError.invalidValue(.custom(Fix.mode), 7)) {
            try await hub.write(Fix.hubID, .custom(Fix.mode), 7)
        }
        #expect(await backend.writes.isEmpty)
        #expect(try await hub.write(Fix.hubID, .custom(Fix.mode), 2) == 2)
        #expect(await backend.writes == [.custom(Fix.mode)])
    }

    @Test("a deviceAdded event carries the aliased device")
    func deviceAddedApplied() async {
        let (hub, backend) = await Fix.vendorHub([Fix.warmthAlias])
        let events = await hub.events()
        await backend.emit(.deviceAdded(Fix.vendorHub))
        let event = await firstEvent(in: events, timeout: .seconds(1)) { event in
            if case .deviceAdded = event {
                return true
            }
            return false
        }
        guard case let .deviceAdded(device) = event else {
            Issue.record("no deviceAdded")
            return
        }
        #expect(device.capabilities.contains(.temperature))
        #expect(device.displayName(of: .custom(Fix.warmth)) == "Warmth")
    }

    // MARK: - canWrite

    @Test("canWrite of a custom reads the alias's Writable; HomeKit's read-only flag wins over it")
    func canWrite() {
        let relay = Capability.custom(Fix.relay)
        #expect(!Fix.vendorHub.canWrite(relay), "no alias")
        #expect(!CapabilityAliasTable([Fix.relayAlias(writable: false)]).apply(to: Fix.vendorHub).canWrite(relay))
        #expect(!CapabilityAliasTable([Fix.relayAlias(writable: false)]).apply(to: Fix.vendorHub).canWrite(.onOff))
        let open = CapabilityAliasTable([Fix.relayAlias(writable: true)]).apply(to: Fix.vendorHub)
        #expect(open.canWrite(relay))
        #expect(open.canWrite(.onOff))

        var locked = Fix.vendorHub
        locked.readOnlyCapabilities = [relay]
        let homeKitSaysNo = CapabilityAliasTable([Fix.relayAlias(writable: true)]).apply(to: locked)
        #expect(!homeKitSaysNo.canWrite(relay))
        #expect(!homeKitSaysNo.canWrite(.onOff))

        let reading = CapabilityAliasTable([Fix.number(
            Fix.warmth,
            "Warmth",
            unit: "°C",
            treatAs: .temperature,
            writable: true
        )]).apply(to: Fix.vendorHub)
        #expect(reading.canWrite(.custom(Fix.warmth)))
        #expect(!reading.canWrite(.temperature), "a reading stays a reading even under a Writable alias")
    }

    // MARK: - HomeKit mapping of customs

    static let eve = HAP.accessory("EVE", name: "Eve Energy", [
        HAP.service("OUT", HAPService.outlet, [
            HAP.char(HAPCharacteristic.on, true, writable: true),
            HAP.char(
                Fix.consumption.lowercased(),
                42.6,
                metadata: HAPMetadata(minValue: 0, maxValue: 3000, stepValue: 0.1, format: "float")
            ),
            HAP.char(Fix.relay, false, metadata: HAPMetadata(format: "bool"), writable: true),
        ]),
    ])

    @Test("HomeKit's metadata of customs reaches the device; a custom HomeKit marks read-only is read-only")
    func homeKitCustoms() throws {
        let mapped = try #require(HomeKitMapping.mappedDevices(from: Self.eve).first)
        let consumption = Capability.custom(Fix.consumption)
        let relay = Capability.custom(Fix.relay)
        #expect(mapped.device.characteristicMetadata[consumption]?.format == "float")
        #expect(mapped.device.characteristicMetadata[relay]?.format == "bool")
        #expect(mapped.device.characteristicMetadata[.onOff] == nil, "customs only")
        #expect(mapped.device.readOnlyCapabilities == [consumption])
        #expect(mapped.binding(for: relay)?.writeCharacteristics == [Fix.relay])
        #expect(mapped.binding(for: consumption)?.writeCharacteristics.isEmpty == true)
        #expect(CapabilityAlias.defaultKind(for: mapped.device.characteristicMetadata[consumption])
            == .number(min: 0, max: 3000, step: 0.1))
    }

    @Test("a writable custom is written raw through its own characteristic; a read-only one is refused")
    func homeKitCustomWrites() throws {
        let mapped = try #require(HomeKitMapping.mappedDevices(from: Self.eve).first)
        let relay = try #require(mapped.binding(for: .custom(Fix.relay)))
        let writes = try HomeKitMapping.writes(true, for: relay, in: Self.eve)
        #expect(writes == [HAPWrite(serviceUUID: "OUT", characteristicType: Fix.relay, value: true)])
        #expect(HomeKitMapping.writtenValue(writes, for: relay, in: Self.eve) == true)
        let consumption = try #require(mapped.binding(for: .custom(Fix.consumption)))
        #expect(throws: HomeKitMappingError.self) {
            try HomeKitMapping.writes(10, for: consumption, in: Self.eve)
        }
    }
}
