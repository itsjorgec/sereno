import FlowEngine

/// Why a value could not be translated into HAP for a write (ADR 0025 §1, D-31).
public enum HomeKitMappingError: Error, Sendable, Hashable {
    /// The capability is outside D-109's writable set, or the device exposes no writable characteristic for it
    /// (D-113).
    case notWritable(Capability)
    /// The value has the wrong JSON type or is not one of the capability's enum strings.
    case invalidValue(Capability, JSONValue)
    /// The characteristic is not one the capability writes through (e.g. `lock` through Brightness).
    case unsupportedCharacteristic(Capability, characteristic: String)

    /// The `DeviceError` the adapter throws for this mapping failure.
    public var deviceError: DeviceError {
        switch self {
        case let .notWritable(capability), let .unsupportedCharacteristic(capability, _):
            .notWritable(capability)
        case let .invalidValue(capability, value):
            .invalidValue(capability, value)
        }
    }
}

/// How a characteristic's raw HAP value translates to the capability's value (ADR 0025 §1).
enum HAPValueCodec: Sendable, Hashable {
    /// Numbers pass through (percentages, °C, ppm, lux, hue degrees).
    case passthrough
    /// `bool` or `uint8` 0/1 ↔ boolean; `writesAsNumber` for `uint8` formats (Active).
    case boolean(writesAsNumber: Bool)
    /// Color temperature: HAP mireds ↔ our kelvin.
    case mireds
    /// A HAP enum: index ↔ label; a `nil` label is HAP's "unknown" and normalises to `null`.
    case labels([String?])
    /// Outlet In Use: boolean → `"on"` / `"off"` (`power_state`).
    case inUse
    /// Programmable Switch Event 0/1/2 → `{ "press": "single" | "double" | "long" }`.
    case press
}

public extension HomeKitMapping {
    /// `color_hsb` object keys, matching the fixture devices and mockups (`{ "h", "s", "b" }`,
    /// `Fixtures/devices.json`). `denormalize` also accepts `hue` / `saturation` / `brightness`.
    enum ColorKey {
        public static let hue = "h"
        public static let saturation = "s"
        public static let brightness = "b"
    }

    /// Default HAP Color Temperature bounds in mireds (0xCE: 140…500) when the metadata has none.
    static let defaultMiredsRange: ClosedRange<Double> = 140 ... 500

    /// HAP → ours for one characteristic value (ADR 0025 §1). `custom(...)` capabilities pass the raw value
    /// through unchanged; HAP "unknown" and out-of-range enum values normalise to `null` (omitted from
    /// `Device.state`). Hue and Saturation pass through as numbers: `assembleColorHSB` builds `color_hsb`.
    static func normalize(
        _ value: JSONValue,
        characteristic typeUUID: String,
        capability: Capability,
        metadata _: HAPMetadata? = nil
    ) -> JSONValue {
        if value.isNull {
            return .null
        }
        if case .custom = capability {
            return value
        }
        switch codec(for: typeUUID) {
        case .passthrough:
            return value
        case .boolean:
            return truth(value).map(JSONValue.bool) ?? .null
        case .mireds:
            guard let mireds = value.doubleValue, mireds > 0 else { return .null }
            return .number((1_000_000 / mireds).rounded())
        case let .labels(labels):
            return label(at: value, in: labels).map(JSONValue.string) ?? .null
        case .inUse:
            return truth(value).map { JSONValue.string($0 ? "on" : "off") } ?? .null
        case .press:
            return label(at: value, in: pressLabels).map { JSONValue.object(["press": .string($0)]) } ?? .null
        }
    }

    /// Builds a `color_hsb` object from the Hue, Saturation and (optional) Brightness characteristic values.
    /// A light without Brightness reports `b: 100`. `null` when hue or saturation is missing.
    static func assembleColorHSB(hue: JSONValue?, saturation: JSONValue?, brightness: JSONValue?) -> JSONValue {
        guard let hue = hue?.doubleValue, let saturation = saturation?.doubleValue else { return .null }
        return .object([
            ColorKey.hue: .number(hue),
            ColorKey.saturation: .number(saturation),
            ColorKey.brightness: .number(brightness?.doubleValue ?? 100),
        ])
    }

    /// Ours → HAP for a write through one characteristic, for D-109's writable set. Kelvin → mireds is clamped to
    /// the characteristic's min/max (default 140…500); numbers snap to `metadata.stepValue` (counted from
    /// `minValue`, a 3-speed fan's 33.3 step) and are clamped to `metadata`'s range; Brightness without a step is
    /// rounded to an integer (ADR 0034 §6). An enumeration word the characteristic has no value for (`off` on a
    /// Heater-Cooler's 0xB2, `triggered` on 0x67) is `invalidValue`. For `color_hsb` the characteristic selects
    /// the object's component.
    static func denormalize(
        _ value: JSONValue,
        capability: Capability,
        characteristic typeUUID: String,
        metadata: HAPMetadata? = nil
    ) throws(HomeKitMappingError) -> JSONValue {
        let type = typeUUID.uppercased()
        guard capability.isWritable else { throw .notWritable(capability) }
        guard writeCharacteristics[capability]?.contains(type) == true else {
            throw .unsupportedCharacteristic(capability, characteristic: type)
        }
        var input = value
        if capability == .colorHSB {
            guard let component = colorComponent(of: value, characteristic: type) else {
                throw .invalidValue(capability, value)
            }
            input = component
        }
        guard let output = encode(input, codec: codec(for: type), characteristic: type, metadata: metadata) else {
            throw .invalidValue(capability, value)
        }
        return output
    }

    /// The `color_hsb` component a Hue / Saturation / Brightness write carries, or `nil` if absent.
    static func colorComponent(of value: JSONValue, characteristic typeUUID: String) -> JSONValue? {
        guard let object = value.objectValue,
              let keys = colorKeys[typeUUID.uppercased()] else { return nil }
        return keys.lazy.compactMap { object[$0] }.first
    }
}

extension HomeKitMapping {
    static let pressLabels: [String?] = ["single", "double", "long"]

    /// Characteristics each writable capability may write through (D-109).
    static let writeCharacteristics: [Capability: Set<String>] = [
        .onOff: [HAPCharacteristic.on, HAPCharacteristic.active],
        .brightness: [HAPCharacteristic.brightness],
        .colorTemperature: [HAPCharacteristic.colorTemperature],
        .colorHSB: [HAPCharacteristic.hue, HAPCharacteristic.saturation, HAPCharacteristic.brightness],
        .lock: [HAPCharacteristic.lockTargetState],
        .targetPosition: [HAPCharacteristic.targetDoorState],
        .fanSpeed: [HAPCharacteristic.rotationSpeed],
        .fanDirection: [HAPCharacteristic.rotationDirection],
        .oscillate: [HAPCharacteristic.swingMode],
        .fanMode: [HAPCharacteristic.targetFanState, HAPCharacteristic.targetAirPurifierState],
        .targetTemperature: [HAPCharacteristic.targetTemperature],
        .thermostatMode: [HAPCharacteristic.targetHeatingCoolingState, HAPCharacteristic.targetHeaterCoolerState],
        .heatingThreshold: [HAPCharacteristic.heatingThresholdTemperature],
        .coolingThreshold: [HAPCharacteristic.coolingThresholdTemperature],
        .targetHumidity: [HAPCharacteristic.targetRelativeHumidity],
        .humidifierThreshold: [HAPCharacteristic.relativeHumidityHumidifierThreshold],
        .dehumidifierThreshold: [HAPCharacteristic.relativeHumidityDehumidifierThreshold],
        .humidifierMode: [HAPCharacteristic.targetHumidifierDehumidifierState],
        .position: [HAPCharacteristic.targetPosition],
        .securitySystem: [HAPCharacteristic.securitySystemTargetState],
    ]

    private static let colorKeys: [String: [String]] = [
        HAPCharacteristic.hue: [ColorKey.hue, "hue"],
        HAPCharacteristic.saturation: [ColorKey.saturation, "saturation"],
        HAPCharacteristic.brightness: [ColorKey.brightness, "brightness"],
    ]

    /// Per-characteristic codecs; anything absent passes through.
    private static let codecs: [String: HAPValueCodec] = [
        HAPCharacteristic.on: .boolean(writesAsNumber: false),
        HAPCharacteristic.active: .boolean(writesAsNumber: true),
        HAPCharacteristic.colorTemperature: .mireds,
        HAPCharacteristic.motionDetected: .boolean(writesAsNumber: false),
        HAPCharacteristic.occupancyDetected: .boolean(writesAsNumber: true),
        HAPCharacteristic.leakDetected: .boolean(writesAsNumber: true),
        HAPCharacteristic.smokeDetected: .boolean(writesAsNumber: true),
        HAPCharacteristic.contactSensorState: .labels(["closed", "open"]),
        HAPCharacteristic.lockCurrentState: .labels(["unsecured", "secured", "jammed", "unknown"]),
        HAPCharacteristic.lockTargetState: .labels(["unsecured", "secured"]),
        HAPCharacteristic.targetDoorState: .labels(["open", "closed"]),
        HAPCharacteristic.currentDoorState: .labels(["open", "closed", "opening", "closing", "stopped"]),
        HAPCharacteristic.airQuality: .labels([nil, "excellent", "good", "fair", "inferior", "poor"]),
        HAPCharacteristic.outletInUse: .inUse,
        HAPCharacteristic.programmableSwitchEvent: .press,
        // ADR 0034 §2
        HAPCharacteristic.rotationDirection: .labels(["clockwise", "counter_clockwise"]),
        HAPCharacteristic.swingMode: .boolean(writesAsNumber: true),
        HAPCharacteristic.targetFanState: .labels(["manual", "auto"]),
        HAPCharacteristic.targetAirPurifierState: .labels(["manual", "auto"]),
        HAPCharacteristic.targetHeatingCoolingState: .labels(["off", "heat", "cool", "auto"]),
        HAPCharacteristic.targetHeaterCoolerState: .labels(["auto", "heat", "cool"]),
        HAPCharacteristic.currentHeatingCoolingState: .labels(["off", "heating", "cooling"]),
        HAPCharacteristic.currentHeaterCoolerState: .labels(["off", "idle", "heating", "cooling"]),
        HAPCharacteristic.targetHumidifierDehumidifierState: .labels(["auto", "humidify", "dehumidify"]),
        HAPCharacteristic.currentHumidifierDehumidifierState: .labels(["off", "idle", "humidifying", "dehumidifying"]),
        HAPCharacteristic.positionState: .labels(["closing", "opening", "stopped"]),
        HAPCharacteristic.obstructionDetected: .boolean(writesAsNumber: false),
        HAPCharacteristic.securitySystemCurrentState: .labels(["home", "away", "night", "off", "triggered"]),
        HAPCharacteristic.securitySystemTargetState: .labels(["home", "away", "night", "off"]),
        HAPCharacteristic.carbonMonoxideDetected: .boolean(writesAsNumber: true),
        HAPCharacteristic.carbonDioxideDetected: .boolean(writesAsNumber: true),
        HAPCharacteristic.statusTampered: .boolean(writesAsNumber: true),
        HAPCharacteristic.statusFault: .boolean(writesAsNumber: true),
        HAPCharacteristic.statusLowBattery: .boolean(writesAsNumber: true),
        HAPCharacteristic.inUse: .boolean(writesAsNumber: true),
    ]

    static func codec(for typeUUID: String) -> HAPValueCodec {
        codecs[typeUUID.uppercased()] ?? .passthrough
    }

    private static func truth(_ value: JSONValue) -> Bool? {
        if let bool = value.boolValue {
            return bool
        }
        return value.doubleValue.map { $0 != 0 }
    }

    private static func label(at value: JSONValue, in labels: [String?]) -> String? {
        guard let index = value.intValue, labels.indices.contains(index) else { return nil }
        return labels[index]
    }

    static func encode(
        _ value: JSONValue,
        codec: HAPValueCodec,
        characteristic type: String,
        metadata: HAPMetadata?
    ) -> JSONValue? {
        switch codec {
        case let .boolean(writesAsNumber):
            guard let bool = value.boolValue else { return nil }
            return writesAsNumber ? .number(bool ? 1 : 0) : .bool(bool)
        case .mireds:
            guard let kelvin = value.doubleValue, kelvin > 0 else { return nil }
            let low = metadata?.minValue ?? defaultMiredsRange.lowerBound
            let high = metadata?.maxValue ?? defaultMiredsRange.upperBound
            return .number(min(max((1_000_000 / kelvin).rounded(), low), high))
        case let .labels(labels):
            guard let string = value.stringValue, let index = labels.firstIndex(of: string) else { return nil }
            return .number(Double(index))
        case .passthrough:
            guard let number = value.doubleValue, number.isFinite else { return nil }
            return .number(snap(number, characteristic: type, metadata: metadata))
        case .inUse, .press:
            return nil
        }
    }

    /// A number written through a `passthrough` characteristic (ADR 0034 §6): snapped to the nearest
    /// `stepValue` counted from `minValue` (else 0), a value within half a step of `maxValue` written as
    /// `maxValue` (a 33.3 step reaches 100, not 99.9), then clamped to the range. Without a step, Brightness
    /// rounds to an integer and anything else is only clamped.
    static func snap(_ number: Double, characteristic type: String, metadata: HAPMetadata?) -> Double {
        let low = metadata?.minValue ?? -.infinity
        let high = metadata?.maxValue ?? .infinity
        var result = number
        if let step = metadata?.stepValue, step > 0, step.isFinite {
            let base = low.isFinite ? low : 0
            // Rounded to 1e-9 so a 0.1 step writes 21.3, not 21.300000000000001.
            result = ((base + ((number - base) / step).rounded() * step) * 1e9).rounded() / 1e9
            if high.isFinite, high - result < step / 2 {
                result = high
            }
        } else if type == HAPCharacteristic.brightness {
            result = number.rounded()
        }
        return min(max(result, low), high)
    }
}
