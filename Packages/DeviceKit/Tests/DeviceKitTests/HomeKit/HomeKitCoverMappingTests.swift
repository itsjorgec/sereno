@testable import DeviceKit
import FlowEngine
import Testing

/// ADR 0034 §2, §5 (D-112): blinds, doors and windows get `position` / `percent_open` / `position_state`; the
/// garage door keeps its enums; the security system pairs like the lock.
@Suite("HomeKitMapping coverings and security (ADR 0034)")
struct HomeKitCoverMappingTests {
    typealias Char = HAPCharacteristic

    struct ScopeRow: Sendable, CustomTestStringConvertible {
        let characteristic: String
        let capability: Capability
        let services: [String]
        var testDescription: String {
            capability.stringValue + " " + characteristic.prefix(8)
        }
    }

    static let coverings = [HAPService.windowCovering, HAPService.door, HAPService.window]
    static let everyKnownService = [
        HAPService.windowCovering, HAPService.door, HAPService.window, HAPService.garageDoor, HAPService.light,
        HAPService.lock, HAPService.securitySystem, HAPService.fanV2, HAPService.thermostat, HAPService.valve,
        "E863F007-079E-48FF-8F27-9C2605A29F52",
    ]

    static let scoped: [ScopeRow] = [
        ScopeRow(characteristic: Char.targetPosition, capability: .position, services: coverings),
        ScopeRow(characteristic: Char.currentPosition, capability: .percentOpen, services: coverings),
        ScopeRow(characteristic: Char.positionState, capability: .positionState, services: coverings),
        ScopeRow(
            characteristic: Char.securitySystemCurrentState,
            capability: .securitySystem,
            services: [HAPService.securitySystem]
        ),
        ScopeRow(
            characteristic: Char.securitySystemTargetState,
            capability: .securitySystem,
            services: [HAPService.securitySystem]
        ),
        ScopeRow(characteristic: Char.targetDoorState, capability: .targetPosition, services: [HAPService.garageDoor]),
        ScopeRow(
            characteristic: Char.currentDoorState,
            capability: .currentPosition,
            services: [HAPService.garageDoor]
        ),
    ]

    /// Maps in its scoped services, and is `custom` in every other.
    @Test(arguments: scoped)
    func mapsOnlyInItsServices(_ row: ScopeRow) throws {
        for service in Self.everyKnownService {
            let expected = row.services.contains(service) ? row.capability : nil
            #expect(
                HomeKitMapping.capability(forCharacteristic: row.characteristic, in: service) == expected,
                "\(service)"
            )
            let device = try #require(HomeKitMapping.devices(from: HAP.accessory([
                HAP.service("SVC", service, [HAP.char(row.characteristic, 1)]),
            ])).first)
            #expect(device.capabilities == [expected ?? .custom(row.characteristic)], "\(service)")
        }
    }

    // MARK: - Position (split like the garage door, D-112)

    static func blind(targetWritable: Bool = true) -> HAPAccessorySnapshot {
        HAP.accessory("BLIND", name: "Blind", [
            HAP.service("SVC", HAPService.windowCovering, [
                HAP.char(Char.currentPosition, 30),
                HAP.char(
                    Char.targetPosition,
                    40,
                    metadata: HAPMetadata(minValue: 0, maxValue: 100, stepValue: 1, units: "percentage"),
                    writable: targetWritable
                ),
                HAP.char(Char.positionState, 1),
                HAP.char(Char.obstructionDetected, false),
                HAP.char(Char.holdPosition, .null, readable: false, writable: true, notifies: false),
            ]),
        ])
    }

    @Test func blindSplitsPositionAndPercentOpen() throws {
        let accessory = Self.blind()
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.type == .windowCovering)
        #expect(mapped.device.capabilities == [.position, .percentOpen, .positionState, .obstructionDetected])
        #expect(mapped.device.state == [
            "position": 40, "percent_open": 30, "position_state": "opening", "obstruction_detected": false,
        ])
        let position = try #require(mapped.binding(for: .position))
        #expect(position.readCharacteristics == [Char.targetPosition])
        #expect(position.writeCharacteristics == [Char.targetPosition])
        #expect(mapped.binding(for: .percentOpen)?.readCharacteristics == [Char.currentPosition])
        #expect(mapped.binding(for: .percentOpen)?.writeCharacteristics == [])
        #expect(mapped.binding(for: .positionState)?.writeCharacteristics == [])
        #expect(try HomeKitMapping.writes(40.6, for: position, in: accessory) == [
            HAPWrite(serviceUUID: "SVC", characteristicType: Char.targetPosition, value: 41),
        ])
        #expect(try HomeKitMapping.writes(140, for: position, in: accessory).first?.value == 100)
        #expect(throws: HomeKitMappingError.invalidValue(.position, "open")) {
            try HomeKitMapping.writes("open", for: position, in: accessory)
        }
    }

    @Test func readOnlyBlindReadsReadOnly() throws {
        let mapped = try #require(HomeKitMapping.mappedDevices(from: Self.blind(targetWritable: false)).first)
        #expect(mapped.readOnlyCapabilities == [.position])
        #expect(!mapped.isWritable(.position))
    }

    @Test(arguments: [(0, "closing"), (1, "opening"), (2, "stopped")])
    func positionStateLabelsRoundTrip(index: Int, word: String) {
        #expect(HomeKitMapping.normalize(
            .number(Double(index)),
            characteristic: Char.positionState,
            capability: .positionState
        ) == .string(word))
    }

    @Test func positionStateIsNotWritable() {
        #expect(throws: HomeKitMappingError.notWritable(.positionState)) {
            try HomeKitMapping.denormalize("stopped", capability: .positionState, characteristic: Char.positionState)
        }
        #expect(throws: HomeKitMappingError.notWritable(.percentOpen)) {
            try HomeKitMapping.denormalize(10, capability: .percentOpen, characteristic: Char.currentPosition)
        }
    }

    // MARK: - Garage door unchanged

    @Test func garageDoorKeepsItsEnums() throws {
        let accessory = HAP.accessory("GARAGE", name: "Garage", [
            HAP.service("SVC", HAPService.garageDoor, [
                HAP.char(Char.currentDoorState, 1),
                HAP.char(Char.targetDoorState, 1, writable: true),
                HAP.char(Char.obstructionDetected, true),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.capabilities == [.targetPosition, .currentPosition, .obstructionDetected])
        #expect(mapped.device.state == [
            "target_position": "closed", "current_position": "closed", "obstruction_detected": true,
        ])
        let target = try #require(mapped.binding(for: .targetPosition))
        #expect(target.writeCharacteristics == [Char.targetDoorState])
        #expect(try HomeKitMapping.writes("open", for: target, in: accessory).first?.value == 0)
        #expect(mapped.binding(for: .currentPosition)?.writeCharacteristics == [])
        #expect(Capability.targetPosition.valueKind == .enumeration(["open", "closed"]))
        #expect(Capability.currentPosition.valueKind
            == .enumeration(["open", "closed", "opening", "closing", "stopped"]))
    }

    // MARK: - Security system (paired like the lock)

    static func securitySystem(targetWritable: Bool = true, current: JSONValue = 4) -> HAPAccessorySnapshot {
        HAP.accessory("ALARM", name: "Alarm", [
            HAP.service("SVC", HAPService.securitySystem, [
                HAP.char(Char.securitySystemTargetState, 1, writable: targetWritable),
                HAP.char(Char.securitySystemCurrentState, current),
            ]),
        ])
    }

    @Test func securitySystemReadsCurrentAndWritesTarget() throws {
        let accessory = Self.securitySystem()
        let mapped = try #require(HomeKitMapping.mappedDevices(from: accessory).first)
        #expect(mapped.device.type == .securitySystem)
        #expect(mapped.device.capabilities == [.securitySystem])
        #expect(mapped.device.state == ["security_system": "triggered"])
        let binding = try #require(mapped.binding(for: .securitySystem))
        #expect(binding.readCharacteristics == [Char.securitySystemCurrentState])
        #expect(binding.writeCharacteristics == [Char.securitySystemTargetState])
        #expect(try HomeKitMapping.writes("away", for: binding, in: accessory) == [
            HAPWrite(serviceUUID: "SVC", characteristicType: Char.securitySystemTargetState, value: 1),
        ])
        #expect(throws: HomeKitMappingError.invalidValue(.securitySystem, "triggered")) {
            try HomeKitMapping.writes("triggered", for: binding, in: accessory)
        }
        #expect(!Capability.securitySystem.validateWrite("triggered", on: .securitySystem))
    }

    @Test(arguments: [(0, "home"), (1, "away"), (2, "night"), (3, "off"), (4, "triggered")])
    func securitySystemLabelsRoundTrip(index: Int, word: String) throws {
        let hap = JSONValue.number(Double(index))
        #expect(HomeKitMapping.normalize(
            hap,
            characteristic: Char.securitySystemCurrentState,
            capability: .securitySystem
        ) == .string(word))
        if word == "triggered" {
            #expect(HomeKitMapping.normalize(
                hap,
                characteristic: Char.securitySystemTargetState,
                capability: .securitySystem
            ) == .null)
        } else {
            #expect(try HomeKitMapping.denormalize(
                .string(word),
                capability: .securitySystem,
                characteristic: Char.securitySystemTargetState
            ) == hap)
        }
    }

    @Test func securitySystemWithOneStateCharacteristic() throws {
        let targetOnly = HAP.accessory([
            HAP.service("SVC", HAPService.securitySystem, [
                HAP.char(Char.securitySystemTargetState, 2, writable: true),
            ]),
        ])
        let mapped = try #require(HomeKitMapping.mappedDevices(from: targetOnly).first)
        #expect(mapped.device.state == ["security_system": "night"])
        #expect(mapped.binding(for: .securitySystem)?.readCharacteristics == [Char.securitySystemTargetState])
        let readOnly = try #require(HomeKitMapping.mappedDevices(from: Self.securitySystem(targetWritable: false))
            .first)
        #expect(readOnly.readOnlyCapabilities == [.securitySystem])
        let currentOnly = HAP.accessory([
            HAP.service("SVC", HAPService.securitySystem, [HAP.char(Char.securitySystemCurrentState, 0)]),
        ])
        let binding = try #require(HomeKitMapping.mappedDevices(from: currentOnly).first?.binding(for: .securitySystem))
        #expect(binding.writeCharacteristics.isEmpty)
        #expect(throws: HomeKitMappingError.notWritable(.securitySystem)) {
            try HomeKitMapping.writes("home", for: binding, in: currentOnly)
        }
    }
}
