// Capability+Legacy — the characteristics that moved from `custom(<UUID>)` to a standard capability in capability
// set v2 (ADR 0034 §7), so a stored or imported reference to the old slug still finds its capability.

/// Where one characteristic that used to surface as `custom(<UUID>)` went (ADR 0034 §7): the standard capability
/// it maps to now, and the device types on which it does (`nil`: every type, the characteristic maps wherever it
/// appears). A device's id carries its service *instance* UUID, not the service type, so the device type is what
/// tells a Heater-Cooler's Active (now `on_off`) from a Television's (still `custom`).
public struct LegacyCustomAlias: Sendable, Hashable {
    public let capability: Capability
    public let deviceTypes: Set<DeviceType>?

    public init(_ capability: Capability, on deviceTypes: Set<DeviceType>? = nil) {
        self.capability = capability
        self.deviceTypes = deviceTypes
    }

    /// Whether the alias applies on a device of `type`; `nil` (type not known) matches only an alias with no
    /// type restriction.
    public func applies(to type: DeviceType?) -> Bool {
        guard let deviceTypes else { return true }
        return type.map(deviceTypes.contains) ?? false
    }
}

public extension Capability {
    /// Characteristic type UUID (upper-cased canonical form, as in `custom(<UUID>)`) → the capability it became in
    /// ADR 0034. It is the §2 mapping table read backwards, frozen at this release: only characteristics that were
    /// `custom` before ADR 0034 are listed (Active on a Fan v2 or Humidifier was `on_off` already, so Active applies
    /// only on the three types whose services gained it). `CapabilityLegacyTests` checks every row against
    /// `HomeKitMapping.capability(forCharacteristic:in:)`, and that nothing that moved is missing.
    static let legacyCustom: [String: LegacyCustomAlias] = {
        typealias Char = HAPCharacteristic
        let coverings: Set<DeviceType> = [.windowCovering, .door, .window]
        return [
            // Active (0xB0) in the services ADR 0034 §4 scoped it to; their devices were `unknown` before.
            Char.active: LegacyCustomAlias(.onOff, on: [.heaterCooler, .airPurifier, .valve]),
            // Fans
            Char.rotationSpeed: LegacyCustomAlias(.fanSpeed),
            Char.rotationDirection: LegacyCustomAlias(.fanDirection),
            Char.swingMode: LegacyCustomAlias(.oscillate),
            Char.targetFanState: LegacyCustomAlias(.fanMode),
            Char.targetAirPurifierState: LegacyCustomAlias(.fanMode),
            // Climate
            Char.targetTemperature: LegacyCustomAlias(.targetTemperature),
            Char.targetHeatingCoolingState: LegacyCustomAlias(.thermostatMode),
            Char.targetHeaterCoolerState: LegacyCustomAlias(.thermostatMode),
            Char.currentHeatingCoolingState: LegacyCustomAlias(.thermostatState),
            Char.currentHeaterCoolerState: LegacyCustomAlias(.thermostatState),
            Char.heatingThresholdTemperature: LegacyCustomAlias(.heatingThreshold),
            Char.coolingThresholdTemperature: LegacyCustomAlias(.coolingThreshold),
            Char.targetRelativeHumidity: LegacyCustomAlias(.targetHumidity),
            Char.relativeHumidityHumidifierThreshold: LegacyCustomAlias(.humidifierThreshold),
            Char.relativeHumidityDehumidifierThreshold: LegacyCustomAlias(.dehumidifierThreshold),
            Char.targetHumidifierDehumidifierState: LegacyCustomAlias(.humidifierMode),
            Char.currentHumidifierDehumidifierState: LegacyCustomAlias(.humidifierState),
            // Coverings, doors, windows
            Char.targetPosition: LegacyCustomAlias(.position, on: coverings),
            Char.currentPosition: LegacyCustomAlias(.percentOpen, on: coverings),
            Char.positionState: LegacyCustomAlias(.positionState, on: coverings),
            Char.obstructionDetected: LegacyCustomAlias(.obstructionDetected),
            // Security, safety, status
            Char.securitySystemCurrentState: LegacyCustomAlias(.securitySystem, on: [.securitySystem]),
            Char.securitySystemTargetState: LegacyCustomAlias(.securitySystem, on: [.securitySystem]),
            Char.carbonMonoxideDetected: LegacyCustomAlias(.carbonMonoxide),
            Char.carbonMonoxideLevel: LegacyCustomAlias(.carbonMonoxideLevel),
            Char.carbonDioxideDetected: LegacyCustomAlias(.co2Detected),
            Char.statusTampered: LegacyCustomAlias(.tampered),
            Char.statusFault: LegacyCustomAlias(.fault),
            Char.statusLowBattery: LegacyCustomAlias(.lowBattery),
            // Water, air
            Char.inUse: LegacyCustomAlias(.inUse),
            Char.pm25Density: LegacyCustomAlias(.pm25),
            Char.pm10Density: LegacyCustomAlias(.pm10),
            Char.vocDensity: LegacyCustomAlias(.voc),
        ]
    }()

    /// The standard capability a stored `custom(<UUID>)` became on a device of `type` (ADR 0034 §7), or `nil` when
    /// `capability` is not such a reference, or the characteristic did not move on that type. `type` `nil` (the
    /// device is not known) resolves only a characteristic that moved on every type.
    static func resolvingLegacy(_ capability: Capability, on type: DeviceType?) -> Capability? {
        guard case let .custom(id) = capability, let alias = legacyCustom[id.uppercased()],
              alias.applies(to: type) else { return nil }
        return alias.capability
    }
}

public extension Device {
    /// The capability of this device that a configured `capability` names: itself when the device reports it,
    /// else the standard capability a legacy `custom(<UUID>)` became on this device's type when the device reports
    /// that (ADR 0034 §7, the run-time fallback for imports and whatever the migration left); `nil` otherwise.
    func resolvedCapability(_ capability: Capability) -> Capability? {
        if capabilities.contains(capability) {
            return capability
        }
        guard let resolved = Capability.resolvingLegacy(capability, on: type),
              capabilities.contains(resolved) else { return nil }
        return resolved
    }
}
