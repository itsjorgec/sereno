import FlowEngine

// Plain value copies of HomeKit's object graph (ADR 0025 §1). `HomeKitAdapter` translates each
// `HMAccessory` / `HMService` / `HMCharacteristic` into these and hands them to `HomeKitMapping` and
// `HomeKitSession`, which never see a HomeKit type (ADR 0016 import rule).

/// `HMCharacteristicMetadata`, reduced to what normalisation needs.
public struct HAPMetadata: Sendable, Hashable {
    public var minValue: Double?
    public var maxValue: Double?
    public var stepValue: Double?
    /// `HMCharacteristicMetadata.units` raw value (e.g. `"celsius"`, `"percentage"`).
    public var units: String?
    public var validValues: [Int]?
    /// HomeKit's value format (`HMCharacteristicMetadata.format`: `bool`, `int`, `float`, `string`, `uint8`, …),
    /// as HomeKit spells it; `nil` when unknown. The alias sheet's default kind reads it (ADR 0037 §1).
    public var format: String?

    public init(
        minValue: Double? = nil,
        maxValue: Double? = nil,
        stepValue: Double? = nil,
        units: String? = nil,
        validValues: [Int]? = nil,
        format: String? = nil
    ) {
        self.minValue = minValue
        self.maxValue = maxValue
        self.stepValue = stepValue
        self.units = units
        self.validValues = validValues
        self.format = format
    }
}

/// One `HMCharacteristic`: its type UUID, its last value as JSON (HomeKit's raw HAP value: numbers stay
/// numbers, `bool` formats may arrive as `true`/`false` or `0`/`1`), and its properties.
public struct HAPCharacteristicSnapshot: Sendable, Hashable {
    public var typeUUID: String
    public var value: JSONValue
    public var metadata: HAPMetadata?
    public var isReadable: Bool
    public var isWritable: Bool
    public var supportsNotification: Bool
    /// The characteristic's own name (`HomeKitCharacteristicNaming.name(...)` over `localizedDescription` and
    /// the metadata's manufacturer description); `nil` when it has none. Kept for unmapped (`custom`) ones (D-71).
    public var name: String?

    public init(
        typeUUID: String,
        value: JSONValue,
        metadata: HAPMetadata? = nil,
        isReadable: Bool = true,
        isWritable: Bool = false,
        supportsNotification: Bool = true,
        name: String? = nil
    ) {
        self.typeUUID = typeUUID
        self.value = value
        self.metadata = metadata
        self.isReadable = isReadable
        self.isWritable = isWritable
        self.supportsNotification = supportsNotification
        self.name = name
    }
}

/// One `HMService`: `uuid` is its `uniqueIdentifier` (the service part of the stable `DeviceID`, PRD §12),
/// `typeUUID` its `serviceType`.
public struct HAPServiceSnapshot: Sendable, Hashable {
    public var uuid: String
    public var typeUUID: String
    public var name: String?
    public var isPrimary: Bool
    public var characteristics: [HAPCharacteristicSnapshot]

    public init(
        uuid: String,
        typeUUID: String,
        name: String? = nil,
        isPrimary: Bool = false,
        characteristics: [HAPCharacteristicSnapshot]
    ) {
        self.uuid = uuid
        self.typeUUID = typeUUID
        self.name = name
        self.isPrimary = isPrimary
        self.characteristics = characteristics
    }

    /// The first characteristic of the given type (case-insensitive UUID match).
    public func characteristic(_ typeUUID: String) -> HAPCharacteristicSnapshot? {
        let wanted = typeUUID.uppercased()
        return characteristics.first { $0.typeUUID.uppercased() == wanted }
    }
}

/// One `HMAccessory`: `uuid` is its `uniqueIdentifier`, `room` its room's name, `hardware` its cached
/// manufacturer, model and firmware version (no serial number), `homeID` / `homeName` the home it was walked from
/// (ADR 0041 §1; `nil` in snapshots made without homes).
public struct HAPAccessorySnapshot: Sendable, Hashable {
    public var uuid: String
    public var name: String
    public var homeID: HomeID?
    public var homeName: String?
    public var room: String?
    public var isReachable: Bool
    public var services: [HAPServiceSnapshot]
    public var hardware: Device.Hardware?

    public init(
        uuid: String,
        name: String,
        room: String? = nil,
        isReachable: Bool = true,
        services: [HAPServiceSnapshot],
        hardware: Device.Hardware? = nil,
        homeID: HomeID? = nil,
        homeName: String? = nil
    ) {
        self.uuid = uuid
        self.name = name
        self.homeID = homeID
        self.homeName = homeName
        self.room = room
        self.isReachable = isReachable
        self.services = services
        self.hardware = hardware
    }

    /// The accessory's home as a device carries it; `nil` without a `homeID`.
    public var home: HomeRef? {
        homeID.map { HomeRef(id: $0, name: homeName ?? "") }
    }

    /// The service with the given instance UUID.
    public func service(_ uuid: String) -> HAPServiceSnapshot? {
        services.first { $0.uuid == uuid }
    }
}
