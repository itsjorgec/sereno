@testable import DeviceKit
import FlowEngine
import Testing

/// What a write put on a binding, normalised back (`HomeKitMapping.writtenValue`): the HomeKit adapter returns it
/// from `DeviceBackend.write` so the Device Action verifies a snapped or clamped write (ADR 0034 §6) against it.
@Suite("HomeKitMapping written value (ADR 0034 §6)")
struct HomeKitWrittenValueTests {
    typealias Char = HAPCharacteristic

    @Test func writtenValueIsTheSnappedOrClampedWriteNormalised() throws {
        let accessory = HAP.accessory([
            HAP.service("FAN", HAPService.fanV2, [
                HAP.char(Char.active, 1, writable: true),
                HAP.char(
                    Char.rotationSpeed,
                    0,
                    metadata: HAPMetadata(minValue: 0, maxValue: 100, stepValue: 33.3),
                    writable: true
                ),
            ]),
            HAP.service("TSTAT", HAPService.thermostat, [
                HAP.char(Char.targetHeatingCoolingState, 1, writable: true),
                HAP.char(Char.currentHeatingCoolingState, 1),
                HAP.char(
                    Char.targetTemperature,
                    20,
                    metadata: HAPMetadata(minValue: 10, maxValue: 38, stepValue: 0.5),
                    writable: true
                ),
            ]),
            HAP.service("LOCK", HAPService.lock, [
                HAP.char(Char.lockTargetState, 0, writable: true), HAP.char(Char.lockCurrentState, 0),
            ]),
            HAP.service("BULB", HAPService.light, [
                HAP.char(Char.on, true, writable: true),
                HAP.char(Char.brightness, 40, metadata: HAPMetadata(minValue: 0, maxValue: 100), writable: true),
                HAP.char(Char.hue, 10, writable: true),
                HAP.char(Char.saturation, 20, writable: true),
            ]),
        ])
        let devices = HomeKitMapping.mappedDevices(from: accessory)
        func written(_ value: JSONValue, _ capability: Capability) throws -> JSONValue {
            let binding = try #require(devices.lazy.compactMap { $0.binding(for: capability) }.first)
            let writes = try HomeKitMapping.writes(value, for: binding, in: accessory)
            return HomeKitMapping.writtenValue(writes, for: binding, in: accessory)
        }
        #expect(try written(50, .fanSpeed) == 66.6)
        #expect(try written(21.3, .targetTemperature) == 21.5)
        #expect(try written(45, .targetTemperature) == 38)
        #expect(try written("secured", .lock) == "secured")
        #expect(try written(["h": 200, "s": 50], .colorHSB) == ["h": 200, "s": 50, "b": 40])
        let fan = try #require(devices.first { $0.binding(for: .fanSpeed) != nil }?.binding(for: .fanSpeed))
        #expect(HomeKitMapping.writtenValue([], for: fan, in: accessory) == .null)
    }
}
