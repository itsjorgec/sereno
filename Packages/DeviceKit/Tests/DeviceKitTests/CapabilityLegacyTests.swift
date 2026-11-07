import DeviceKit
import Testing

/// ADR 0034 §7: `Capability.legacyCustom` is the §2 mapping read backwards. Every expectation here is derived from
/// `HomeKitMapping.capability(forCharacteristic:in:)` over every known service, so the two tables cannot drift.
@Suite("Legacy custom capabilities (ADR 0034 §7)")
struct CapabilityLegacyTests {
    typealias Char = HAPCharacteristic

    /// Every user-facing service type `HAPService` knows, plus a vendor service (type `unknown`).
    static let services: [String] = [
        HAPService.motion, HAPService.light, HAPService.lock, HAPService.contact, HAPService.temperature,
        HAPService.airQuality, HAPService.garageDoor, HAPService.leak, HAPService.outlet, HAPService.humidifier,
        HAPService.occupancy, HAPService.switch, HAPService.fan, HAPService.fanV2, HAPService.windowCovering,
        HAPService.door, HAPService.window, HAPService.thermostat, HAPService.humidity, HAPService.smoke,
        HAPService.carbonDioxide, HAPService.carbonMonoxide, HAPService.lightSensor,
        HAPService.statelessProgrammableSwitch, HAPService.doorbell, HAPService.battery, HAPService.airPurifier,
        HAPService.heaterCooler, HAPService.valve, HAPService.irrigationSystem, HAPService.faucet,
        HAPService.securitySystem,
        "000000D8-0000-1000-8000-0026BB765291", // 0xD8 Television: no type yet
        "F00DF00D-0000-1000-8000-00000000BEEF", // a vendor service
    ]

    /// Every characteristic `HAPCharacteristic` names (the informational ones never surface).
    static let characteristics: [String] = [
        Char.on, Char.active, Char.brightness, Char.colorTemperature, Char.hue, Char.saturation,
        Char.currentTemperature, Char.targetTemperature, Char.currentRelativeHumidity, Char.motionDetected,
        Char.contactSensorState, Char.occupancyDetected, Char.lockCurrentState, Char.lockTargetState,
        Char.targetDoorState, Char.currentDoorState, Char.obstructionDetected, Char.targetPosition,
        Char.currentPosition, Char.positionState, Char.holdPosition, Char.batteryLevel, Char.statusLowBattery,
        Char.chargingState, Char.outletInUse, Char.airQuality, Char.carbonDioxideLevel, Char.currentAmbientLightLevel,
        Char.leakDetected, Char.smokeDetected, Char.programmableSwitchEvent, Char.targetHeatingCoolingState,
        Char.currentHeatingCoolingState, Char.rotationSpeed, Char.relativeHumidityHumidifierThreshold,
        Char.rotationDirection, Char.swingMode, Char.targetFanState, Char.targetAirPurifierState,
        Char.targetHeaterCoolerState, Char.currentHeaterCoolerState, Char.heatingThresholdTemperature,
        Char.coolingThresholdTemperature, Char.targetRelativeHumidity, Char.relativeHumidityDehumidifierThreshold,
        Char.targetHumidifierDehumidifierState, Char.currentHumidifierDehumidifierState,
        Char.securitySystemCurrentState, Char.securitySystemTargetState, Char.carbonMonoxideDetected,
        Char.carbonMonoxideLevel, Char.carbonDioxideDetected, Char.statusTampered, Char.statusFault, Char.inUse,
        Char.pm25Density, Char.pm10Density, Char.vocDensity,
    ]

    /// The mapping before ADR 0034 (frozen: slice 4's `HomeKitMapping`), what the device reported then.
    static func mappedBefore(_ characteristic: String, in service: String) -> Bool {
        let unscoped: Set<String> = [
            Char.on, Char.brightness, Char.colorTemperature, Char.hue, Char.saturation, Char.currentTemperature,
            Char.currentRelativeHumidity, Char.motionDetected, Char.contactSensorState, Char.occupancyDetected,
            Char.lockCurrentState, Char.lockTargetState, Char.batteryLevel, Char.outletInUse, Char.airQuality,
            Char.carbonDioxideLevel, Char.currentAmbientLightLevel, Char.leakDetected, Char.smokeDetected,
            Char.programmableSwitchEvent,
        ]
        switch characteristic {
        case Char.active: return [HAPService.fanV2, HAPService.humidifier].contains(service)
        case Char.targetDoorState, Char.currentDoorState: return service == HAPService.garageDoor
        default: return unscoped.contains(characteristic)
        }
    }

    @Test("every row maps to its capability on every service of the types it names, and only there")
    func rowsAgreeWithMapping() {
        for (characteristic, alias) in Capability.legacyCustom {
            #expect(characteristic == characteristic.uppercased())
            #expect(alias.capability.isVendor == false)
            for service in Self.services {
                let type = HAPService.deviceType(forService: service)
                let now = HomeKitMapping.capability(forCharacteristic: characteristic, in: service)
                if alias.applies(to: type) {
                    #expect(now == alias.capability, "\(characteristic) in \(service)")
                    #expect(!Self.mappedBefore(characteristic, in: service), "\(characteristic) in \(service)")
                }
            }
        }
    }

    @Test("everything that moved from custom to standard resolves, on the device type it moved on")
    func nothingMissing() {
        for characteristic in Self.characteristics {
            for service in Self.services {
                let type = HAPService.deviceType(forService: service)
                let now = HomeKitMapping.capability(forCharacteristic: characteristic, in: service)
                let resolved = Capability.resolvingLegacy(.custom(characteristic), on: type)
                if let now, !Self.mappedBefore(characteristic, in: service) {
                    #expect(resolved == now, "\(characteristic) in \(service) moved to \(now.stringValue)")
                } else if now == nil {
                    #expect(resolved == nil, "\(characteristic) in \(service) is still custom")
                }
            }
        }
    }

    @Test("ADR 0034's examples resolve; an untouched custom, or the wrong type, resolves to nil")
    func examples() {
        #expect(Capability.resolvingLegacy(.custom(Char.rotationSpeed), on: .fan) == .fanSpeed)
        #expect(Capability.resolvingLegacy(.custom(Char.rotationSpeed.lowercased()), on: .fan) == .fanSpeed)
        #expect(Capability.resolvingLegacy(.custom(Char.rotationSpeed), on: nil) == .fanSpeed)
        #expect(Capability.resolvingLegacy(.custom(Char.relativeHumidityHumidifierThreshold), on: .humidifier)
            == .humidifierThreshold)
        #expect(Capability.resolvingLegacy(.custom(Char.obstructionDetected), on: .garageDoor) == .obstructionDetected)
        #expect(Capability.resolvingLegacy(.custom(Char.statusLowBattery), on: .sensor) == .lowBattery)
        #expect(Capability.resolvingLegacy(.custom(Char.active), on: .heaterCooler) == .onOff)
        #expect(Capability.resolvingLegacy(.custom(Char.targetPosition), on: .windowCovering) == .position)
        // Not moved, or not on this type.
        #expect(Capability.resolvingLegacy(.custom(Char.active), on: .unknown) == nil, "a Television's Active")
        #expect(Capability.resolvingLegacy(.custom(Char.active), on: nil) == nil)
        #expect(Capability.resolvingLegacy(.custom(Char.targetPosition), on: .garageDoor) == nil)
        #expect(Capability.resolvingLegacy(.custom(Char.securitySystemCurrentState), on: .unknown) == nil)
        #expect(Capability.resolvingLegacy(.custom(Char.holdPosition), on: .windowCovering) == nil)
        #expect(Capability.resolvingLegacy(.custom(Char.chargingState), on: .sensor) == nil)
        #expect(Capability.resolvingLegacy(.custom("1B1515F2-0000-1000-8000-00000000BEEF"), on: .fan) == nil)
        #expect(Capability.resolvingLegacy(.fanSpeed, on: .fan) == nil)
        #expect(Capability.resolvingLegacy(.onOff, on: .light) == nil)
    }

    @Test("a device resolves a configured capability it reports, or the one a legacy custom became on it")
    func deviceResolution() {
        let fan = makeDevice(
            id: DeviceID(backend: "sim", accessory: "fan", service: "1"), name: "Fan", type: .fan,
            capabilities: [.onOff, .fanSpeed, .custom(Char.holdPosition)], state: [:]
        )
        #expect(fan.resolvedCapability(.fanSpeed) == .fanSpeed)
        #expect(fan.resolvedCapability(.custom(Char.rotationSpeed)) == .fanSpeed)
        #expect(fan.resolvedCapability(.custom(Char.holdPosition)) == .custom(Char.holdPosition))
        #expect(fan.resolvedCapability(.custom(Char.rotationDirection)) == nil, "moved, but this fan has none")
        #expect(fan.resolvedCapability(.brightness) == nil)
    }
}
