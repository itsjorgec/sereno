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
    /// Characteristics a write goes through; empty when the capability is read-only on this device.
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
/// - Window covering / door / window Target and Current Position (0–100 %) are `custom` until `Capability`
///   has a percentage position; `target_position` / `current_position` are the garage door's enums.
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
    ]

    /// Characteristics that map only inside the listed services (elsewhere they are `custom`): Active is
    /// power on a Fan v2 or Humidifier-Dehumidifier; door states are the garage door's position enums.
    private static let scopes: [String: Set<String>] = [
        HAPCharacteristic.active: [HAPService.fanV2, HAPService.humidifier],
        HAPCharacteristic.targetDoorState: [HAPService.garageDoor],
        HAPCharacteristic.currentDoorState: [HAPService.garageDoor],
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
                hardware: accessory.hardware
            )
            return HomeKitMappedDevice(device: device, bindings: merged)
        }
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
    /// component leaves Brightness untouched.
    public static func writes(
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
}

private extension HomeKitMapping {
    static func custom(_ type: String, in service: HAPServiceSnapshot) -> HAPBinding {
        HAPBinding(
            capability: .custom(type),
            serviceUUID: service.uuid,
            readCharacteristics: [type],
            writeCharacteristics: []
        )
    }

    static func binding(_ capability: Capability, types: [String], brightness: String?, in service: HAPServiceSnapshot)
        -> HAPBinding
    {
        var reads = [types[0]]
        var writes = capability.isWritable ? [types[0]] : []
        switch capability {
        case .colorHSB:
            reads = [HAPCharacteristic.hue, HAPCharacteristic.saturation] + (brightness.map { [$0] } ?? [])
            writes = reads
        case .lock:
            reads = [types.contains(HAPCharacteristic.lockCurrentState) ? HAPCharacteristic.lockCurrentState : types[0]]
            writes = types.filter { $0 == HAPCharacteristic.lockTargetState }
        default:
            break
        }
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
