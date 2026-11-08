@testable import DeviceKit
import FlowEngine
import Foundation
import SimulatedBackend
import Testing

@Suite("Device capability ranges (ADR 0034 §6, D-115)")
struct DeviceCapabilityRangeTests {
    typealias Char = HAPCharacteristic

    static let fan = HAP.accessory("FAN", name: "Ceiling Fan", [
        HAP.service("SVC", HAPService.fan, [
            HAP.char(Char.on, true, writable: true),
            HAP.char(
                Char.rotationSpeed, 25,
                metadata: HAPMetadata(minValue: 0, maxValue: 100, stepValue: 25, units: "percentage"),
                writable: true
            ),
            HAP.char(Char.rotationDirection, 0, writable: true),
        ]),
    ])

    static let thermostat = HAP.accessory("TH", name: "Thermostat", [
        HAP.service("SVC", HAPService.thermostat, [
            HAP.char(
                Char.currentTemperature, 22,
                metadata: HAPMetadata(minValue: 0, maxValue: 100, stepValue: 0.1, units: "celsius")
            ),
            HAP.char(
                Char.targetTemperature, 20.8,
                metadata: HAPMetadata(minValue: 10, maxValue: 38, stepValue: 0.1, units: "celsius"),
                writable: true
            ),
            HAP.char(
                Char.targetHeatingCoolingState,
                1,
                metadata: HAPMetadata(minValue: 0, maxValue: 3),
                writable: true
            ),
        ]),
    ])

    static let light = HAP.accessory("LIGHT", name: "Lamp", [
        HAP.service("SVC", HAPService.light, [
            HAP.char(Char.on, true, writable: true),
            HAP.char(Char.brightness, 60, writable: true),
            HAP.char(Char.colorTemperature, 370, metadata: HAPMetadata(minValue: 153, maxValue: 500), writable: true),
        ]),
    ])

    @Test func mappingFillsRangesFromMetadataInTheStoredUnit() throws {
        let fan = try #require(HomeKitMapping.devices(from: Self.fan).first)
        #expect(fan.capabilityRanges == [.fanSpeed: CapabilityRange(min: 0, max: 100, step: 25)])

        let thermostat = try #require(HomeKitMapping.devices(from: Self.thermostat).first)
        #expect(thermostat.range(of: .targetTemperature) == CapabilityRange(min: 10, max: 38, step: 0.1))
        #expect(thermostat.range(of: .temperature) == CapabilityRange(min: 0, max: 100, step: 0.1))
        #expect(thermostat.range(of: .thermostatMode) == nil, "enumerations carry no range")
    }

    @Test func colourTemperatureBecomesKelvinBoundsWithoutAStep() throws {
        let light = try #require(HomeKitMapping.devices(from: Self.light).first)
        #expect(light.range(of: .colorTemperature) == CapabilityRange(min: 2000, max: 6536, step: nil))
        #expect(light.range(of: .brightness) == nil, "no metadata, no range")
    }

    @Test func codedOnlyWhenNonEmptyAndRoundTrips() throws {
        let fan = try #require(HomeKitMapping.devices(from: Self.fan).first)
        let data = try JSONEncoder().encode(fan)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let ranges = try #require(object["capability_ranges"] as? [String: [String: Double]])
        #expect(ranges == ["fan_speed": ["min": 0, "max": 100, "step": 25]])
        #expect(try JSONDecoder().decode(Device.self, from: data) == fan)

        var plain = fan
        plain.capabilityRanges = [:]
        let text = try #require(String(bytes: JSONEncoder().encode(plain), encoding: .utf8))
        #expect(!text.contains("capability_ranges"))
        #expect(try JSONDecoder().decode(Device.self, from: Data(text.utf8)).capabilityRanges.isEmpty)
    }

    @Test func partialRangeCodesOnlyKnownKeys() throws {
        let range = CapabilityRange(step: 0.5)
        let text = try #require(String(bytes: JSONEncoder().encode(range), encoding: .utf8))
        #expect(text == #"{"step":0.5}"#)
        #expect(try JSONDecoder().decode(CapabilityRange.self, from: Data(text.utf8)) == range)
    }

    @Test func unknownSlugInRangesIsADecodingError() {
        let json = """
        {"id": "simulated:A:S", "backend": "simulated", "name": "X", "type": "fan", "capabilities": ["fan_speed"],
         "reachable": true, "capability_ranges": {"warp_speed": {"step": 1}}}
        """
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Device.self, from: Data(json.utf8))
        }
    }

    @Test func snappedMirrorsTheHomeKitWriteRule() {
        let cases: [(HAPMetadata, Double)] = [
            (HAPMetadata(minValue: 0, maxValue: 100, stepValue: 25), 30),
            (HAPMetadata(minValue: 0, maxValue: 100, stepValue: 25), 90),
            (HAPMetadata(minValue: 0, maxValue: 100, stepValue: 33.3), 98),
            (HAPMetadata(minValue: 10, maxValue: 38, stepValue: 0.5), 20.83),
            (HAPMetadata(minValue: 10, maxValue: 38, stepValue: 0.1), 20.83),
            (HAPMetadata(minValue: 10, maxValue: 38), 40),
            (HAPMetadata(stepValue: 5), 7),
        ]
        for (metadata, number) in cases {
            let range = CapabilityRange(min: metadata.minValue, max: metadata.maxValue, step: metadata.stepValue)
            #expect(
                range.snapped(number) == HomeKitMapping.snap(
                    number,
                    characteristic: Char.rotationSpeed,
                    metadata: metadata
                ),
                "\(number) with \(metadata)"
            )
        }
        #expect(CapabilityRange(min: 0, max: 100, step: 25).snapped(30) == 25)
        #expect(CapabilityRange(min: 0, max: 100, step: 33.3).snapped(98) == 100)
        #expect(CapabilityRange(min: 10, max: 38, step: 0.1).snapped(20.83) == 20.8)
    }

    @Test func fixtureCarriesTheOwnersFanSteps() async throws {
        let url = try #require(Bundle.module.url(
            forResource: "devices",
            withExtension: "json",
            subdirectory: "Resources"
        ))
        let backend = try SimulatedBackend(snapshotData: Data(contentsOf: url))
        let devices = try await backend.devices()
        let fan = try #require(devices.first { $0.name == "Bedroom Fan" })
        #expect(fan.range(of: .fanSpeed) == CapabilityRange(min: 0, max: 100, step: 25))
        let thermostat = try #require(devices.first { $0.name == "Hallway Thermostat" })
        #expect(thermostat.range(of: .targetTemperature)?.step == 0.5)
        let blind = try #require(devices.first { $0.name == "Study Blind" })
        #expect(blind.range(of: .position)?.step == 1)

        // The simulator snaps like HomeKit and returns what it stored.
        #expect(try await backend.write(fan.id, .fanSpeed, 30) == .number(25))
        #expect(try await backend.read(fan.id, .fanSpeed) == .number(25))
        #expect(try await backend.write(fan.id, .fanSpeed, 90) == .number(100))
    }
}
