import DeviceKit
import FlowEngine
import Foundation
import Testing

@Suite("Capability names and value text (D-43, D-44)")
struct CapabilityDisplayTests {
    @Test func standardNamesAreNonEmptyAndDistinct() {
        let names = Capability.standard.map(\.displayName)
        #expect(names.allSatisfy { !$0.isEmpty })
        #expect(Set(names).count == Capability.standard.count)
    }

    @Test(arguments: [
        (Capability.onOff, "On / off"), (.brightness, "Brightness"), (.colorTemperature, "Color temperature"),
        (.colorHSB, "Color"), (.co2, "CO₂"), (.lightLevel, "Light level"), (.powerState, "Power state"),
        (.fanSpeed, "Fan speed"), (.fanDirection, "Fan direction"), (.oscillate, "Oscillate"), (.fanMode, "Fan mode"),
        (.targetTemperature, "Target temperature"), (.thermostatMode, "Thermostat mode"),
        (.thermostatState, "Thermostat state"), (.heatingThreshold, "Heating threshold"),
        (.coolingThreshold, "Cooling threshold"), (.targetHumidity, "Target humidity"),
        (.humidifierThreshold, "Humidifier threshold"), (.dehumidifierThreshold, "Dehumidifier threshold"),
        (.humidifierMode, "Humidifier mode"), (.humidifierState, "Humidifier state"), (.position, "Position"),
        (.percentOpen, "Percent open"), (.positionState, "Position state"),
        (.obstructionDetected, "Obstruction detected"), (.securitySystem, "Security system"),
        (.carbonMonoxide, "Carbon monoxide"), (.carbonMonoxideLevel, "Carbon monoxide level"),
        (.co2Detected, "CO₂ detected"), (.tampered, "Tampered"), (.fault, "Fault"), (.lowBattery, "Low battery"),
        (.inUse, "In use"), (.pm25, "PM2.5"), (.pm10, "PM10"), (.voc, "VOC"),
    ])
    func names(capability: Capability, expected: String) {
        #expect(capability.displayName == expected)
    }

    @Test func unnamedCharacteristicsReadWithShortID() {
        let vendor = Capability.custom("23b88013-1f2a-4c5d-9e00-000000000000")
        #expect(vendor.displayName == "Characteristic 23B88013")
        #expect(Capability.custom("ab").displayName == "Characteristic AB")
        #expect(vendor.isVendor)
        #expect(Capability.standard.allSatisfy { !$0.isVendor })
    }

    @Test(arguments: [
        (Capability.onOff, JSONValue.bool(true), "On"),
        (.onOff, .bool(false), "Off"),
        (.motion, .bool(true), "Motion"),
        (.motion, .bool(false), "Clear"),
        (.occupancy, .bool(true), "Occupied"),
        (.occupancy, .bool(false), "Vacant"),
        (.leak, .bool(true), "Leak"),
        (.leak, .bool(false), "Dry"),
        (.smoke, .bool(true), "Smoke"),
        (.smoke, .bool(false), "Clear"),
        (.brightness, .number(72), "72%"),
        (.temperature, .number(21.34), "21.3 °C"),
        (.temperature, .number(20), "20 °C"),
        (.colorTemperature, .number(2700), "2700 K"),
        (.co2, .number(612), "612 ppm"),
        (.lock, .string("secured"), "Secured"),
        (.contact, .string("open"), "Open"),
        (.button, .string("single_press"), "Single_press"),
        (.colorHSB, .object(["h": 210, "s": 80, "b": 100]), "H 210 · S 80 · B 100"),
        (.custom("x"), .string("raw"), "raw"),
        (.custom("x"), .number(1.25), "1.3"),
        (.custom("x"), .bool(true), "true"),
        (.custom("x"), .array([1, 2]), "[1,2]"),
        (.battery, .null, "—"),
        // ADR 0034 §2 / D-110 words
        (.oscillate, .bool(true), "On"),
        (.oscillate, .bool(false), "Off"),
        (.obstructionDetected, .bool(true), "Obstructed"),
        (.obstructionDetected, .bool(false), "Clear"),
        (.carbonMonoxide, .bool(true), "CO detected"),
        (.carbonMonoxide, .bool(false), "Clear"),
        (.co2Detected, .bool(true), "CO₂ detected"),
        (.co2Detected, .bool(false), "Clear"),
        (.tampered, .bool(true), "Tampered"),
        (.tampered, .bool(false), "OK"),
        (.fault, .bool(true), "Fault"),
        (.fault, .bool(false), "OK"),
        (.lowBattery, .bool(true), "Low"),
        (.lowBattery, .bool(false), "OK"),
        (.inUse, .bool(true), "In use"),
        (.inUse, .bool(false), "Not in use"),
        (.fanSpeed, .number(33.3), "33.3%"),
        (.position, .number(40), "40%"),
        (.percentOpen, .number(100), "100%"),
        (.targetHumidity, .number(45), "45%"),
        (.carbonMonoxideLevel, .number(3), "3 ppm"),
        (.pm25, .number(12.25), "12.3 µg/m³"),
        (.pm10, .number(20), "20 µg/m³"),
        (.voc, .number(310), "310 µg/m³"),
        (.securitySystem, .string("away"), "Away"),
        (.securitySystem, .string("triggered"), "Triggered"),
        (.fanMode, .string("auto"), "Auto"),
        (.fanDirection, .string("counter_clockwise"), "Counterclockwise"),
        (.fanDirection, .string("clockwise"), "Clockwise"),
        (.thermostatMode, .string("cool"), "Cool"),
        (.thermostatState, .string("heating"), "Heating"),
        (.humidifierState, .string("dehumidifying"), "Dehumidifying"),
        (.positionState, .string("stopped"), "Stopped"),
    ])
    func formatsByValueKind(capability: Capability, value: JSONValue, expected: String) {
        #expect(CapabilityValueFormatter.text(value, for: capability, temperatureUnit: .celsius) == expected)
    }

    /// D-111: temperatures show in the given unit with its symbol; the value itself stays °C.
    @Test(arguments: [
        (Capability.temperature, JSONValue.number(21.3), TemperatureUnit.fahrenheit, "70.3 °F"),
        (.temperature, .number(21.3), .celsius, "21.3 °C"),
        (.targetTemperature, .number(20), .fahrenheit, "68 °F"),
        (.heatingThreshold, .number(0), .fahrenheit, "32 °F"),
        (.coolingThreshold, .number(-40), .fahrenheit, "-40 °F"),
        (.targetTemperature, .number(22.5), .celsius, "22.5 °C"),
        (.humidity, .number(40), .fahrenheit, "40%"),
        (.temperature, .string("warm"), .fahrenheit, "warm"),
    ])
    func temperaturesFollowTheUnit(capability: Capability, value: JSONValue, unit: TemperatureUnit, expected: String) {
        #expect(CapabilityValueFormatter.text(value, for: capability, temperatureUnit: unit) == expected)
    }

    @Test func temperatureUnitConvertsBothWays() {
        #expect(TemperatureUnit.fahrenheit.fromCelsius(100) == 212)
        #expect(TemperatureUnit.fahrenheit.toCelsius(212) == 100)
        #expect(TemperatureUnit.celsius.fromCelsius(21.3) == 21.3)
        #expect(TemperatureUnit.celsius.toCelsius(21.3) == 21.3)
        #expect(TemperatureUnit.fahrenheit.symbol == "°F")
        #expect(TemperatureUnit.celsius.symbol == "°C")
    }

    @Test func temperatureUnitFromLocale() {
        #expect(TemperatureUnit(locale: Locale(identifier: "en_US")) == .fahrenheit)
        #expect(TemperatureUnit(locale: Locale(identifier: "de_DE")) == .celsius)
        #expect(TemperatureUnit(locale: Locale(identifier: "en_GB")) == .celsius)
    }

    /// The default unit is Celsius until the host sets it, so value text never depends on the machine's locale.
    @Test func displayUnitDefaultsToCelsius() {
        #expect(CapabilityValueFormatter.displayTemperatureUnit == .celsius)
        #expect(CapabilityValueFormatter.text(.number(21.34), for: .temperature) == "21.3 °C")
    }

    @Test func temperatureCapabilitiesAreTheFourInCelsius() {
        let temperatures = Capability.standard.filter(CapabilityValueFormatter.isTemperature)
        #expect(temperatures == [.temperature, .targetTemperature, .heatingThreshold, .coolingThreshold])
    }

    @Test func valuesThatDoNotFitTheKindFallBackToPlainText() {
        #expect(CapabilityValueFormatter.text("yes", for: .onOff) == "yes")
        #expect(CapabilityValueFormatter.text("high", for: .brightness) == "high")
        #expect(CapabilityValueFormatter.text(.bool(true), for: .battery) == "true")
        #expect(CapabilityValueFormatter.text(.object(["x": 1]), for: .colorHSB) == #"{"x":1}"#)
        #expect(CapabilityValueFormatter.text("pink", for: .colorHSB) == "pink")
    }

    @Test func placeholder() {
        #expect(CapabilityValueFormatter.placeholder == "—")
    }

    @Test func numberText() {
        #expect(CapabilityValueFormatter.numberText(72) == "72")
        #expect(CapabilityValueFormatter.numberText(21.34) == "21.3")
        #expect(CapabilityValueFormatter.numberText(-0.04) == "0")
        #expect(CapabilityValueFormatter.numberText(9.96) == "10")
    }
}
