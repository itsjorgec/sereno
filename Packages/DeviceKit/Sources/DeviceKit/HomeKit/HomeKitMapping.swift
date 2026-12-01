import FlowEngine

/// Which HomeKit characteristics back one capability of one device (ADR 0025 §1). `HomeKitAdapter` uses it to
/// route reads, writes and notifications: a `DeviceID` + `Capability` resolves to a binding, the binding to
/// `HMCharacteristic`s by service instance UUID and characteristic type.
public struct HAPBinding: Sendable, Hashable {
    public var capability: Capability
    /// Instance UUID of the service holding the characteristics; for a battery merged into a sensor this is
    /// the accessory's Battery service, not the device's own service.
    public var serviceUUID: String
    /// Characteristics read (and subscribed) to produce the value: one, or Hue + Saturation (+ Brightness)
    /// for `color_hsb`, or Lock Current State for `lock`.
    public var readCharacteristics: [String]
    /// Characteristics a write goes through: the capability's write set (`HomeKitMapping.writeCharacteristics`)
    /// limited to the characteristics this device marks writable (`HAPCharacteristicSnapshot.isWritable`, D-113);
    /// empty when the capability is read-only on this device.
    public var writeCharacteristics: [String]

    public init(
        capability: Capability,
        serviceUUID: String,
        readCharacteristics: [String],
        writeCharacteristics: [String]
    ) {
        self.capability = capability
        self.serviceUUID = serviceUUID
        self.readCharacteristics = readCharacteristics
        self.writeCharacteristics = writeCharacteristics
    }
}

/// One characteristic write the adapter performs (already in HAP form).
public struct HAPWrite: Sendable, Hashable {
    public var serviceUUID: String
    public var characteristicType: String
    public var value: JSONValue

    public init(serviceUUID: String, characteristicType: String, value: JSONValue) {
        self.serviceUUID = serviceUUID
        self.characteristicType = characteristicType
        self.value = value
    }
}

/// A mapped `Device` plus the bindings behind each of its capabilities, in `device.capabilities` order.
public struct HomeKitMappedDevice: Sendable, Hashable {
    public var device: Device
    public var bindings: [HAPBinding]

    public init(device: Device, bindings: [HAPBinding]) {
        self.device = device
        self.bindings = bindings
    }

    public func binding(for capability: Capability) -> HAPBinding? {
        bindings.first { $0.capability == capability }
    }

    /// Whether this device can write `capability`: it is one of the writable capabilities (D-109) and this
    /// device's HomeKit implementation marks a characteristic behind it writable (D-113). `false` for a capability
    /// the device does not have.
    public func isWritable(_ capability: Capability) -> Bool {
        capability.isWritable && binding(for: capability)?.writeCharacteristics.isEmpty == false
    }

    /// The writable capabilities (D-109) this device reports but cannot write ("Read only", D-113), in
    /// `device.capabilities` order.
    public var readOnlyCapabilities: [Capability] {
        device.capabilities.filter { $0.isWritable && !isWritable($0) }
    }
}

/// The pure HomeKit → Sereno mapping (PRD §12, ADR 0025 §1): HAP service → `DeviceType` + capabilities, HAP
/// characteristic ↔ `Capability`, value normalisation both ways (`HomeKitValues.swift`). No HomeKit import:
/// `HomeKitAdapter` feeds it `HAPAccessorySnapshot`s.
///
/// Rules:
/// - One `Device` per user-facing service; `HAPService.informational` services are skipped, and so is any
///   service left with no capability. Id: `homekit:<accessory-UUID>:<service-UUID>` (service instance UUID).
/// - A Battery service (0x96) is folded into every other device of its accessory (`battery`, plus its
///   unmapped characteristics as `custom`), after the device's own capabilities (as in `Fixtures/devices.json`:
///   `motion, light_level, battery`); it is its own `sensor` device only when nothing else remains.
/// - Capabilities: mapped ones in `Capability.standard` order (the ADR 0025 order), then `custom("<UUID>")`
///   for every other readable or notifying characteristic, except `HAPCharacteristic.informational`. A `custom`
///   characteristic's own name (`HAPCharacteristicSnapshot.name`) goes into `Device.capabilityNames` (D-71).
/// - Window covering / door / window Target and Current Position (0–100 %) are `position` (written and read
///   through 0x7C) and `percent_open` (0x6D), split like the garage door's `target_position` / `current_position`
///   enums, which stay the garage door's only (ADR 0034 §5, D-112).
/// - A writable capability writes only through the characteristics the device marks writable (D-113), and
///   `lock` / `security_system` read their current state and write their target state (ADR 0034 §5).
public enum HomeKitMapping {
    /// Characteristic → capability, before service scoping (ADR 0025 §1 list).
    private static let capabilities: [String: Capability] = [
        HAPCharacteristic.on: .onOff,
        HAPCharacteristic.active: .onOff,
        HAPCharacteristic.brightness: .brightness,
        HAPCharacteristic.colorTemperature: .colorTemperature,
        HAPCharacteristic.hue: .colorHSB,
        HAPCharacteristic.saturation: .colorHSB,
        HAPCharacteristic.currentTemperature: .temperature,
        HAPCharacteristic.currentRelativeHumidity: .humidity,
        HAPCharacteristic.motionDetected: .motion,
        HAPCharacteristic.contactSensorState: .contact,
        HAPCharacteristic.occupancyDetected: .occupancy,
        HAPCharacteristic.lockCurrentState: .lock,
        HAPCharacteristic.lockTargetState: .lock,
        HAPCharacteristic.targetDoorState: .targetPosition,
        HAPCharacteristic.currentDoorState: .currentPosition,
        HAPCharacteristic.batteryLevel: .battery,
        HAPCharacteristic.outletInUse: .powerState,
        HAPCharacteristic.airQuality: .airQuality,
        HAPCharacteristic.carbonDioxideLevel: .co2,
        HAPCharacteristic.currentAmbientLightLevel: .lightLevel,
        HAPCharacteristic.leakDetected: .leak,
        HAPCharacteristic.smokeDetected: .smoke,
        HAPCharacteristic.programmableSwitchEvent: .button,
        // ADR 0034 §2
        HAPCharacteristic.rotationSpeed: .fanSpeed,
        HAPCharacteristic.rotationDirection: .fanDirection,
        HAPCharacteristic.swingMode: .oscillate,
        HAPCharacteristic.targetFanState: .fanMode,
        HAPCharacteristic.targetAirPurifierState: .fanMode,
        HAPCharacteristic.targetTemperature: .targetTemperature,
        HAPCharacteristic.targetHeatingCoolingState: .thermostatMode,
        HAPCharacteristic.targetHeaterCoolerState: .thermostatMode,
        HAPCharacteristic.currentHeatingCoolingState: .thermostatState,
        HAPCharacteristic.currentHeaterCoolerState: .thermostatState,
        HAPCharacteristic.heatingThresholdTemperature: .heatingThreshold,
        HAPCharacteristic.coolingThresholdTemperature: .coolingThreshold,
        HAPCharacteristic.targetRelativeHumidity: .targetHumidity,
        HAPCharacteristic.relativeHumidityHumidifierThreshold: .humidifierThreshold,
        HAPCharacteristic.relativeHumidityDehumidifierThreshold: .dehumidifierThreshold,
        HAPCharacteristic.targetHumidifierDehumidifierState: .humidifierMode,
        HAPCharacteristic.currentHumidifierDehumidifierState: .humidifierState,
        HAPCharacteristic.targetPosition: .position,
        HAPCharacteristic.currentPosition: .percentOpen,
        HAPCharacteristic.positionState: .positionState,
        HAPCharacteristic.obstructionDetected: .obstructionDetected,
        HAPCharacteristic.securitySystemCurrentState: .securitySystem,
        HAPCharacteristic.securitySystemTargetState: .securitySystem,
        HAPCharacteristic.carbonMonoxideDetected: .carbonMonoxide,
        HAPCharacteristic.carbonMonoxideLevel: .carbonMonoxideLevel,
        HAPCharacteristic.carbonDioxideDetected: .co2Detected,
        HAPCharacteristic.statusTampered: .tampered,
        HAPCharacteristic.statusFault: .fault,
        HAPCharacteristic.statusLowBattery: .lowBattery,
        HAPCharacteristic.inUse: .inUse,
        HAPCharacteristic.pm25Density: .pm25,
        HAPCharacteristic.pm10Density: .pm10,
        HAPCharacteristic.vocDensity: .voc,
    ]

    /// Characteristics that map only inside the listed services (elsewhere they are `custom`): Active is power on
    /// a Fan v2, Humidifier-Dehumidifier, Heater-Cooler, Air Purifier, Valve, Irrigation System or Faucet (a
    /// Television's stays `custom`); door states are the garage door's position enums; percentage positions belong
    /// to coverings, doors and windows; the security system's states to the Security System service.
    private static let scopes: [String: Set<String>] = {
        let coverings: Set<String> = [HAPService.windowCovering, HAPService.door, HAPService.window]
        return [
            HAPCharacteristic.active: [
                HAPService.fanV2, HAPService.humidifier, HAPService.heaterCooler, HAPService.airPurifier,
                HAPService.valve, HAPService.irrigationSystem, HAPService.faucet,
            ],
            HAPCharacteristic.targetDoorState: [HAPService.garageDoor],
            HAPCharacteristic.currentDoorState: [HAPService.garageDoor],
            HAPCharacteristic.targetPosition: coverings,
            HAPCharacteristic.currentPosition: coverings,
            HAPCharacteristic.positionState: coverings,
            HAPCharacteristic.securitySystemCurrentState: [HAPService.securitySystem],
            HAPCharacteristic.securitySystemTargetState: [HAPService.securitySystem],
        ]
    }()

    /// Capabilities backed by a current-state characteristic (read) and a target-state one (written), merged
    /// into one value (ADR 0034 §5): `lock` and `security_system`.
    private static let mergedPairs: [Capability: (read: String, write: String)] = [
        .lock: (HAPCharacteristic.lockCurrentState, HAPCharacteristic.lockTargetState),
        .securitySystem: (HAPCharacteristic.securitySystemCurrentState, HAPCharacteristic.securitySystemTargetState),
    ]

    /// The capability a characteristic maps to inside a service type, or `nil` (→ `custom("<UUID>")`).
    public static func capability(forCharacteristic typeUUID: String, in serviceTypeUUID: String) -> Capability? {
        let type = typeUUID.uppercased()
        guard let capability = capabilities[type] else { return nil }
        if let scope = scopes[type], !scope.contains(serviceTypeUUID.uppercased()) {
            return nil
        }
        return capability
    }

    /// The devices one accessory produces (see the type's rules).
    public static func devices(
        from accessory: HAPAccessorySnapshot,
        backend: String = DeviceKit.homeKitBackendID
    ) -> [Device] {
        mappedDevices(from: accessory, backend: backend).map(\.device)
    }

    /// The devices one accessory produces, with the bindings the adapter routes reads and writes through.
    public static func mappedDevices(
        from accessory: HAPAccessorySnapshot,
        backend: String = DeviceKit.homeKitBackendID
    ) -> [HomeKitMappedDevice] {
        let userFacing = accessory.services.filter { !HAPService.isInformational($0.typeUUID) }
        let isBattery = { (service: HAPServiceSnapshot) in service.typeUUID.uppercased() == HAPService.battery }
        var candidates = userFacing.filter { !isBattery($0) }.map { ($0, bindings(for: $0)) }.filter { !$0.1.isEmpty }
        var batteryBindings = userFacing.filter(isBattery).flatMap(bindings(for:))
        if candidates.isEmpty {
            candidates = userFacing.filter(isBattery).map { ($0, bindings(for: $0)) }.filter { !$0.1.isEmpty }
            batteryBindings = []
        }
        let labels = Set(candidates.map { HAPService.label(forService: $0.0.typeUUID) ?? $0.0.typeUUID })
        return candidates.map { service, own in
            let extras = batteryBindings.filter { extra in !own.contains { $0.capability == extra.capability } }
            let merged = order(own) + order(extras)
            let device = Device(
                id: DeviceID(backend: backend, accessory: accessory.uuid, service: service.uuid),
                backend: backend,
                name: name(of: service, in: accessory, disambiguate: labels.count > 1),
                room: accessory.room,
                type: HAPService.deviceType(forService: service.typeUUID),
                capabilities: merged.map(\.capability),
                reachable: accessory.isReachable,
                lastSeen: nil,
                state: state(of: merged, in: accessory),
                capabilityNames: names(of: merged, in: accessory),
                hardware: accessory.hardware,
                readOnlyCapabilities: Set(
                    merged
                        .filter {
                            ($0.capability.isWritable || $0.capability.isVendor) && $0.writeCharacteristics.isEmpty
                        }
                        .map(\.capability)
                ),
                capabilityRanges: ranges(of: merged, in: accessory),
                characteristicMetadata: customMetadata(of: merged, in: accessory),
                home: accessory.home
            )
            return HomeKitMappedDevice(device: device, bindings: merged)
        }
    }

    /// The device's own range of each numeric capability among `bindings` (ADR 0034 §6, note 2026-11-07), from the
    /// metadata of the characteristic a write goes through (else the one read): `HAPMetadata.minValue`, `maxValue`
    /// and `stepValue`, which the adapter takes from `HMCharacteristicMetadata.minimumValue`, `maximumValue` and
    /// `stepValue`. A `passthrough` number is already in the stored unit (°C, percent). Colour temperature
    /// (mireds) becomes kelvin bounds (1 000 000 / max mireds … 1 000 000 / min mireds, rounded as `normalize`
    /// rounds) with no step, because an even mired step is uneven in kelvin. `custom` capabilities, objects and
    /// enumerations get none; a characteristic with no metadata gets none.
    public static func ranges(
        of bindings: [HAPBinding],
        in accessory: HAPAccessorySnapshot
    ) -> [Capability: CapabilityRange] {
        var ranges: [Capability: CapabilityRange] = [:]
        for binding in bindings {
            guard !binding.capability.isVendor, case .number = binding.capability.valueKind,
                  let type = binding.writeCharacteristics.first ?? binding.readCharacteristics.first,
                  let metadata = accessory.service(binding.serviceUUID)?.characteristic(type)?.metadata
            else { continue }
            let range: CapabilityRange
            switch codec(for: type) {
            case .passthrough:
                range = CapabilityRange(min: metadata.minValue, max: metadata.maxValue, step: metadata.stepValue)
            case .mireds:
                let kelvin = { (mireds: Double?) in
                    mireds.flatMap { $0 > 0 ? (1_000_000 / $0).rounded() : nil }
                }
                range = CapabilityRange(min: kelvin(metadata.maxValue), max: kelvin(metadata.minValue))
            default:
                continue
            }
            if !range.isEmpty {
                ranges[binding.capability] = range
            }
        }
        return ranges
    }

    /// HomeKit's metadata of each `custom(…)` capability among `bindings`, from the characteristic it reads
    /// (`Device.characteristicMetadata`, ADR 0037 §1); a characteristic without metadata has no entry.
    public static func customMetadata(
        of bindings: [HAPBinding],
        in accessory: HAPAccessorySnapshot
    ) -> [Capability: HAPMetadata] {
        var metadata: [Capability: HAPMetadata] = [:]
        for binding in bindings where binding.capability.isVendor {
            guard let type = binding.readCharacteristics.first,
                  let found = accessory.service(binding.serviceUUID)?.characteristic(type)?.metadata
            else { continue }
            metadata[binding.capability] = found
        }
        return metadata
    }

    /// The bindings of one service, unordered: mapped capabilities plus `custom` for the rest.
    public static func bindings(for service: HAPServiceSnapshot) -> [HAPBinding] {
        var mapped: [Capability: [String]] = [:]
        var customs: [HAPBinding] = []
        for characteristic in service.characteristics {
            let type = characteristic.typeUUID.uppercased()
            if HAPCharacteristic.informational.contains(type) {
                continue
            }
            if let capability = capability(forCharacteristic: type, in: service.typeUUID) {
                mapped[capability, default: []].append(type)
            } else if characteristic.isReadable || characteristic.supportsNotification {
                customs.append(custom(type, in: service))
            }
        }
        let hasHue = mapped[.colorHSB]?.contains(HAPCharacteristic.hue) == true
        let hasSaturation = mapped[.colorHSB]?.contains(HAPCharacteristic.saturation) == true
        if !(hasHue && hasSaturation), let partial = mapped.removeValue(forKey: .colorHSB) {
            customs += partial.map { custom($0, in: service) }
        }
        let standard = mapped.map { capability, types in
            binding(capability, types: types, brightness: mapped[.brightness]?.first, in: service)
        }
        return standard + customs
    }

    /// The normalised current value of a binding, `null` when unknown or the service is gone.
    public static func value(of binding: HAPBinding, in accessory: HAPAccessorySnapshot) -> JSONValue {
        guard let service = accessory.service(binding.serviceUUID) else { return .null }
        return value(of: binding, in: service)
    }

    /// The normalised current value of a binding read from its service.
    public static func value(of binding: HAPBinding, in service: HAPServiceSnapshot) -> JSONValue {
        if binding.capability == .colorHSB {
            return assembleColorHSB(
                hue: service.characteristic(HAPCharacteristic.hue)?.value,
                saturation: service.characteristic(HAPCharacteristic.saturation)?.value,
                brightness: service.characteristic(HAPCharacteristic.brightness)?.value
            )
        }
        guard let type = binding.readCharacteristics.first,
              let characteristic = service.characteristic(type) else { return .null }
        return normalize(
            characteristic.value,
            characteristic: type,
            capability: binding.capability,
            metadata: characteristic.metadata
        )
    }

    /// The HAP writes that set `value` on a binding (D-31). A `color_hsb` object without a brightness
    /// component leaves Brightness untouched. A `custom(…)` binding whose characteristic HomeKit marks writable
    /// writes the raw value as it is (ADR 0037 §3); the hub lets one through only under a Writable alias whose kind
    /// accepts the value.
    public static func writes(
        _ value: JSONValue,
        for binding: HAPBinding,
        in accessory: HAPAccessorySnapshot
    ) throws(HomeKitMappingError) -> [HAPWrite] {
        if binding.capability.isVendor {
            guard let type = binding.writeCharacteristics.first else { throw .notWritable(binding.capability) }
            return [HAPWrite(serviceUUID: binding.serviceUUID, characteristicType: type, value: value)]
        }
        return try standardWrites(value, for: binding, in: accessory)
    }

    private static func standardWrites(
        _ value: JSONValue,
        for binding: HAPBinding,
        in accessory: HAPAccessorySnapshot
    ) throws(HomeKitMappingError) -> [HAPWrite] {
        guard binding.capability.isWritable, !binding.writeCharacteristics.isEmpty else {
            throw .notWritable(binding.capability)
        }
        let service = accessory.service(binding.serviceUUID)
        var writes: [HAPWrite] = []
        for type in binding.writeCharacteristics {
            if binding.capability == .colorHSB, type == HAPCharacteristic.brightness,
               colorComponent(of: value, characteristic: type) == nil
            {
                continue
            }
            let metadata = service?.characteristic(type)?.metadata
            let hapValue = try denormalize(
                value,
                capability: binding.capability,
                characteristic: type,
                metadata: metadata
            )
            writes.append(HAPWrite(serviceUUID: binding.serviceUUID, characteristicType: type, value: hapValue))
        }
        return writes
    }

    /// The normalised value `writes` (from ``writes(_:for:in:)``) put on the binding: each HAP value written,
    /// decoded back through `normalize` for its characteristic, so a snapped or clamped number (ADR 0034 §6) and a
    /// rounded mired reads as what the device was asked for. A `color_hsb` overlays the written components on the
    /// service's current Hue / Saturation / Brightness and assembles the object, as a notification would. `null`
    /// when nothing was written or the written value does not decode.
    public static func writtenValue(
        _ writes: [HAPWrite],
        for binding: HAPBinding,
        in accessory: HAPAccessorySnapshot
    ) -> JSONValue {
        guard let first = writes.first else { return .null }
        let service = accessory.service(binding.serviceUUID)
        if binding.capability == .colorHSB {
            func component(_ type: String) -> JSONValue? {
                writes.last { $0.characteristicType.uppercased() == type }?.value
                    ?? service?.characteristic(type)?.value
            }
            return assembleColorHSB(
                hue: component(HAPCharacteristic.hue),
                saturation: component(HAPCharacteristic.saturation),
                brightness: component(HAPCharacteristic.brightness)
            )
        }
        return normalize(
            first.value,
            characteristic: first.characteristicType,
            capability: binding.capability,
            metadata: service?.characteristic(first.characteristicType)?.metadata
        )
    }
}

private extension HomeKitMapping {
    /// A `custom(…)` binding: read through its own characteristic, and written through it only when HomeKit marks
    /// it writable (ADR 0037 §3; whether a write may happen at all is the alias's Writable, checked by the hub).
    static func custom(_ type: String, in service: HAPServiceSnapshot) -> HAPBinding {
        HAPBinding(
            capability: .custom(type),
            serviceUUID: service.uuid,
            readCharacteristics: [type],
            writeCharacteristics: service.characteristic(type)?.isWritable == true ? [type] : []
        )
    }

    static func binding(_ capability: Capability, types: [String], brightness: String?, in service: HAPServiceSnapshot)
        -> HAPBinding
    {
        var reads = [types[0]]
        var writes = [types[0]]
        if capability == .colorHSB {
            reads = [HAPCharacteristic.hue, HAPCharacteristic.saturation] + (brightness.map { [$0] } ?? [])
            writes = reads
        } else if let pair = mergedPairs[capability] {
            reads = [types.contains(pair.read) ? pair.read : types[0]]
            writes = types.filter { $0 == pair.write }
        }
        // D-113: only the capability's write set, and only what this device marks writable.
        let allowed = capability.isWritable ? writeCharacteristics[capability] ?? [] : []
        writes = writes.filter { allowed.contains($0) && service.characteristic($0)?.isWritable == true }
        return HAPBinding(
            capability: capability,
            serviceUUID: service.uuid,
            readCharacteristics: reads,
            writeCharacteristics: writes
        )
    }

    /// `Capability.standard` order first, customs after in their original order.
    static func order(_ bindings: [HAPBinding]) -> [HAPBinding] {
        let rank = { (binding: HAPBinding) in
            Capability.standard.firstIndex(of: binding.capability) ?? Capability.standard.count
        }
        return bindings.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }

    /// Service name if set, else the accessory name; suffixed with the service label (" · Motion") when the
    /// accessory has user-facing services of several types and the name would not tell them apart.
    static func name(of service: HAPServiceSnapshot, in accessory: HAPAccessorySnapshot, disambiguate: Bool) -> String {
        let own = service.name.flatMap { $0.isEmpty ? nil : $0 }
        let base = own ?? accessory.name
        guard disambiguate, base == accessory.name, let label = HAPService.label(forService: service.typeUUID) else {
            return base
        }
        return "\(base) · \(label)"
    }

    /// HomeKit's own names for the `custom` capabilities among `bindings`, by slug (D-71).
    static func names(of bindings: [HAPBinding], in accessory: HAPAccessorySnapshot) -> [String: String] {
        var names: [String: String] = [:]
        for binding in bindings where binding.capability.isVendor {
            guard let type = binding.readCharacteristics.first,
                  let name = accessory.service(binding.serviceUUID)?.characteristic(type)?.name else { continue }
            names[binding.capability.stringValue] = name
        }
        return names
    }

    static func state(of bindings: [HAPBinding], in accessory: HAPAccessorySnapshot) -> [String: JSONValue] {
        var state: [String: JSONValue] = [:]
        for binding in bindings {
            let value = value(of: binding, in: accessory)
            if !value.isNull {
                state[binding.capability.stringValue] = value
            }
        }
        return state
    }
}
