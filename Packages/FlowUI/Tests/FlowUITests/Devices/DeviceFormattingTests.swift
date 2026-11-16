import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

struct DeviceFormattingTests {
    @Test(arguments: [
        (Capability.onOff, JSONValue.bool(true), "On"),
        (.onOff, .bool(false), "Off"),
        (.motion, .bool(true), "Motion"),
        (.brightness, .number(72), "72%"),
        (.temperature, .number(21.34), "21.3 °C"),
        (.temperature, .number(20), "20 °C"),
        (.colorTemperature, .number(2700), "2700 K"),
        (.co2, .number(612), "612 ppm"),
        (.lock, .string("secured"), "Secured"),
        (.contact, .string("open"), "Open"),
        (.colorHSB, .object(["h": 210, "s": 80, "b": 100]), "H 210 · S 80 · B 100"),
        (.custom("x"), .string("raw"), "raw"),
        (.battery, .null, "—"),
    ])
    func formatsByValueKind(capability: Capability, value: JSONValue, expected: String) {
        // The unit is named, so the Mac's locale (or another test) never changes the text (D-111).
        #expect(DeviceValueFormatter.format(value, for: capability, temperatureUnit: .celsius) == expected)
    }

    @Test("temperatures read in the unit given, with the unit printed; other numbers do not convert (D-111)")
    func temperaturesFollowTheDisplayUnit() {
        #expect(DeviceValueFormatter.format(21.3, for: .temperature, temperatureUnit: .fahrenheit) == "70.3 °F")
        #expect(DeviceValueFormatter.format(21.5, for: .targetTemperature, temperatureUnit: .fahrenheit) == "70.7 °F")
        #expect(DeviceValueFormatter.format(20, for: .heatingThreshold, temperatureUnit: .celsius) == "20 °C")
        #expect(DeviceValueFormatter.format(40, for: .fanSpeed, temperatureUnit: .fahrenheit) == "40%")
    }

    @Test func everyStandardCapabilityHasOneGlyph() {
        for capability in Capability.standard where capability != .colorHSB {
            #expect(DeviceLabels.symbol(for: capability) != nil, "\(capability)")
        }
        #expect(DeviceLabels.symbol(for: .colorHSB) == nil)
        #expect(DeviceLabels.symbol(for: .custom("x")) == nil)
    }

    @Test("the new device types have their own glyph, not the cube (D-113)", arguments: [
        (DeviceType.airPurifier, "air.purifier"), (.heaterCooler, "air.conditioner.horizontal"), (.valve, "spigot"),
        (.securitySystem, "shield.lefthalf.filled"), (.fan, "fan"), (.unknown, "cube"),
    ])
    func newTypesHaveAGlyph(type: DeviceType, symbol: String) {
        #expect(DeviceLabels.symbol(for: type) == symbol)
    }

    @Test(arguments: [
        (JSONValue.number(100), "battery.100percent"), (.number(58), "battery.50percent"),
        (.number(28), "battery.25percent"), (.number(5), "battery.0percent"), (.null, "battery.0percent"),
        (.number(140), "battery.100percent"),
    ])
    func batteryGlyphFollowsTheLevel(level: JSONValue, symbol: String) {
        #expect(DeviceLabels.symbol(for: .battery, value: level) == symbol)
    }

    @Test func relativeTime() {
        let now = Date(timeIntervalSince1970: 100_000)
        #expect(DeviceValueFormatter.relative(nil, now: now) == "—")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-10), now: now) == "just now")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-300), now: now) == "5 min ago")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-7200), now: now) == "2 h ago")
        #expect(DeviceValueFormatter.relative(now.addingTimeInterval(-172_800), now: now) == "2 d ago")
    }

    @Test func lastSeenSaysUnreachableInWords() {
        let now = Date(timeIntervalSince1970: 1000 + 172_800)
        #expect(DeviceValueFormatter.lastSeen(of: DeviceFixtures.motion, now: Date(timeIntervalSince1970: 2300))
            == "5 min ago")
        #expect(DeviceValueFormatter.lastSeen(of: DeviceFixtures.lock, now: now) == "—")
        // Bedroom Climate is unreachable, last seen at 500.
        #expect(DeviceValueFormatter.lastSeen(of: DeviceFixtures.climate, now: now) == "Unreachable · 2 d ago")
        #expect(DeviceValueFormatter.lastSeen(of: DeviceFixtures.climate, now: now, short: true)
            == "Unreachable · 2 d")
        var never = DeviceFixtures.climate
        never.lastSeen = nil
        #expect(DeviceValueFormatter.lastSeen(of: never, now: now) == "Unreachable")
        #expect(DeviceValueFormatter.lastSeen(
            of: DeviceFixtures.climate,
            now: Date(timeIntervalSince1970: 510),
            short: true
        ) == "Unreachable · just now")
    }

    @Test func typeNamesAreReadable() {
        #expect(DeviceLabels.typeName(.garageDoor) == "Garage door")
        #expect(DeviceLabels.typeName(.light) == "Light")
        #expect(DeviceLabels.typeName(.airPurifier) == "Air purifier")
        #expect(DeviceLabels.typeName(.heaterCooler) == "Heater-cooler")
        #expect(DeviceLabels.typeName(.securitySystem) == "Security system")
    }

    // MARK: - Capability set v2 on the device page (ADR 0034)

    private static func device(
        _ type: DeviceType, _ capabilities: [Capability], readOnly: Set<Capability> = [],
        state: [String: JSONValue] = [:]
    ) -> Device {
        Device(
            id: DeviceID(backend: "homekit", accessory: "A", service: "1"), backend: "homekit", name: "Probe",
            room: nil, type: type, capabilities: capabilities, reachable: true, lastSeen: nil, state: state,
            readOnlyCapabilities: readOnly
        )
    }

    @Test("Low battery sits beside Battery at the end of Readings (ADR 0034 §3)")
    func lowBatteryClosesReadingsAfterBattery() {
        let sensor = Self.device(.sensor, [.lowBattery, .battery, .carbonMonoxide, .temperature, .tampered])
        #expect(DeviceReadings.readings(of: sensor).readings.map(\.capability)
            == [.temperature, .carbonMonoxide, .tampered, .battery, .lowBattery])
        #expect(DeviceReadings.controls(of: sensor).isEmpty)
    }

    @Test("a writable capability the device marks read-only stays in Controls and reads Read only (D-113)")
    func readOnlyPerDevice() {
        let fan = Self.device(
            .fan, [.onOff, .fanSpeed, .fanDirection], readOnly: [.fanDirection],
            state: ["on_off": true, "fan_speed": 40, "fan_direction": "clockwise"]
        )
        let controls = DeviceReadings.controls(of: fan).readings
        #expect(controls.map(\.capability) == [.onOff, .fanSpeed, .fanDirection])
        #expect(controls.map(\.canWrite) == [true, true, false])
        #expect(controls[1].tooltip == "Fan speed · 40% · A Flow can set it")
        #expect(controls[2].tooltip == "Fan direction · Clockwise · Read only")
        #expect(DevicePageLayout.sections(of: fan).first?.capabilities == [.onOff, .fanSpeed, .fanDirection])
        #expect(CapabilityRow.readOnlyWord == "Read only")
    }

    @Test("an enumeration offers what DeviceKit says the device can take (ADR 0034 §5)", arguments: [
        (Capability.lock, DeviceType.lock, ["secured", "unsecured"]),
        (.securitySystem, .securitySystem, ["home", "away", "night", "off"]),
        (.thermostatMode, .thermostat, ["off", "heat", "cool", "auto"]),
        (.thermostatMode, .heaterCooler, ["heat", "cool", "auto"]),
        (.fanMode, .fan, ["manual", "auto"]),
        (.humidifierMode, .humidifier, ["auto", "humidify", "dehumidify"]),
    ])
    func writableOptionsComeFromDeviceKit(capability: Capability, type: DeviceType, expected: [String]) {
        guard case let .enumeration(values) = capability.valueKind else {
            Issue.record("\(capability) is not an enumeration")
            return
        }
        #expect(CapabilityRow.writableOptions(for: capability, values: values, on: type) == expected)
    }

    @Test("slider tracks come from the bounds (ADR 0034 §6)", arguments: [
        (Capability.brightness, 0.0, 100.0), (.fanSpeed, 0, 100), (.position, 0, 100), (.targetHumidity, 0, 100),
        (.targetTemperature, 10, 38), (.heatingThreshold, 0, 25), (.coolingThreshold, 10, 35),
        (.colorTemperature, 2000, 6500),
    ])
    func sliderTracks(capability: Capability, low: Double, high: Double) {
        #expect(CapabilityRow.sliderRange(for: capability) == low ... high)
        if case let .number(unit, _, _) = capability.valueKind {
            #expect(SliderScale(for: capability, unit: unit, temperatureUnit: .celsius).range == low ... high)
        }
    }

    @Test("a temperature slider shows the Mac's unit and writes °C (D-111)")
    func temperatureSliderConverts() {
        let fahrenheit = SliderScale(for: .targetTemperature, unit: "°C", temperatureUnit: .fahrenheit)
        // 10 to 38 °C is 50 to 100.4 °F; the track rounds inward so its ends stay inside the bounds.
        #expect(fahrenheit.range == 50 ... 100)
        #expect(fahrenheit.unit == "°F")
        #expect(abs(fahrenheit.shown(21.5) - 70.7) < 1e-9)
        #expect(fahrenheit.stored(70) == 21.1)
        #expect(fahrenheit.stored(100) <= 38 && fahrenheit.stored(50) >= 10)
        let threshold = SliderScale(for: .coolingThreshold, unit: "°C", temperatureUnit: .fahrenheit)
        #expect(threshold.range == 50 ... 95)
        let celsius = SliderScale(for: .targetTemperature, unit: "°C", temperatureUnit: .celsius)
        #expect(celsius.unit == "°C" && celsius.stored(21) == 21 && celsius.shown(21) == 21)
        let percent = SliderScale(for: .fanSpeed, unit: "%", temperatureUnit: .fahrenheit)
        #expect(percent.unit == "%" && percent.stored(33) == 33 && percent.range == 0 ... 100)
    }

    // MARK: Custom capability aliases (ADR 0037, D-132)

    @Test("a named custom reads the alias name and its value with the unit, a List value its label")
    func aliasNameUnitAndLabel() {
        let consumption = Capability.custom(DeviceFixtures.consumptionID)
        let plug = DeviceFixtures.aliased(DeviceFixtures.tvPlug, [DeviceFixtures.consumption])
        #expect(DeviceLabels.name(of: consumption, on: plug) == "Consumption")
        #expect(DeviceValueFormatter.format(42.6, for: consumption, on: plug) == "42.6 W")
        #expect(DeviceValueFormatter.format(.null, for: consumption, on: plug) == "—")
        #expect(DeviceLabels.isCustom(consumption, on: plug))

        let level = CapabilityAlias(
            characteristic: DeviceFixtures.consumptionID, name: "Vibration level",
            kind: .list([.init(raw: "0", label: "Still"), .init(raw: "1", label: "Light")])
        )
        let listed = DeviceFixtures.aliased(DeviceFixtures.tvPlug, [level])
        #expect(DeviceValueFormatter.format(1, for: consumption, on: listed) == "Light")
        #expect(DeviceValueFormatter.format(7, for: consumption, on: listed) == "7", "an unlisted value reads raw")
    }

    @Test("an unnamed custom falls back to HomeKit's name, else \"Characteristic\" and its first 8 characters")
    func unnamedFallback() {
        let plug = DeviceFixtures.tvPlug
        let consumption = Capability.custom(DeviceFixtures.consumptionID)
        let total = Capability.custom(DeviceFixtures.totalID)
        #expect(DeviceLabels.name(of: consumption, on: plug) == "Characteristic E863F10D")
        #expect(DeviceLabels.name(of: total, on: plug) == "Total Consumption")
        #expect(DeviceValueFormatter.format(42.6, for: consumption, on: plug) == "42.6", "raw: no unit")
        #expect(!DeviceLabels.isCustom(consumption, on: plug))
        #expect(DevicePageLayout.unnamedLine(of: consumption, on: plug)
            == .identifier(DeviceFixtures.consumptionID))
        #expect(DevicePageLayout.unnamedLine(of: total, on: plug) == .homeKitName)
        #expect(DevicePageUnnamedLine.homeKitName.text == "HomeKit\u{2019}s name · not named in Sereno")
        let named = DeviceFixtures.aliased(plug, [DeviceFixtures.consumption])
        #expect(DevicePageLayout.unnamedLine(of: consumption, on: named) == nil)
    }

    @Test("a treated alias keeps the standard name and formatting and carries the Custom pill")
    func treatedAliasKeepsTheStandardName() {
        let sensor = DeviceFixtures.aliased(DeviceFixtures.ambientSensor, [DeviceFixtures.ambient])
        #expect(DeviceLabels.name(of: .temperature, on: sensor) == "Temperature")
        #expect(DeviceLabels.isCustom(.temperature, on: sensor))
        #expect(!DeviceLabels.isCustom(.battery, on: sensor))
        #expect(!DeviceLabels.isShown(.custom(DeviceFixtures.ambientID), on: sensor), "shown as Temperature")
        #expect(DeviceLabels.isShown(.temperature, on: sensor))
    }
}
