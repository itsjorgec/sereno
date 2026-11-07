/// Apple-defined HomeKit Accessory Protocol service UUIDs, in the canonical long form HomeKit reports
/// (`HMService.serviceType`): `000000XX-0000-1000-8000-0026BB765291`, where `XX` is the HAP short id cited
/// per entry. The first block is the set the fixture devices and the Phase 0 mockups use
/// (`mockups/shared/sample-flow.js`, the `S` table); the rest is what `HomeKitMapping` needs (ADR 0025 §1).
public enum HAPService {
    public static let motion = "00000085-0000-1000-8000-0026BB765291" // 0x85 Motion Sensor
    public static let light = "00000043-0000-1000-8000-0026BB765291" // 0x43 Lightbulb
    public static let lock = "00000045-0000-1000-8000-0026BB765291" // 0x45 Lock Mechanism
    public static let contact = "00000080-0000-1000-8000-0026BB765291" // 0x80 Contact Sensor
    public static let temperature = "0000008A-0000-1000-8000-0026BB765291" // 0x8A Temperature Sensor
    public static let airQuality = "0000008D-0000-1000-8000-0026BB765291" // 0x8D Air Quality Sensor
    public static let garageDoor = "00000041-0000-1000-8000-0026BB765291" // 0x41 Garage Door Opener
    public static let leak = "00000083-0000-1000-8000-0026BB765291" // 0x83 Leak Sensor
    public static let outlet = "00000047-0000-1000-8000-0026BB765291" // 0x47 Outlet
    public static let humidifier = "000000BD-0000-1000-8000-0026BB765291" // 0xBD Humidifier-Dehumidifier
    public static let occupancy = "00000086-0000-1000-8000-0026BB765291" // 0x86 Occupancy Sensor

    public static let `switch` = "00000049-0000-1000-8000-0026BB765291" // 0x49 Switch
    public static let fan = "00000040-0000-1000-8000-0026BB765291" // 0x40 Fan
    public static let fanV2 = "000000B7-0000-1000-8000-0026BB765291" // 0xB7 Fan v2
    public static let windowCovering = "0000008C-0000-1000-8000-0026BB765291" // 0x8C Window Covering
    public static let door = "00000081-0000-1000-8000-0026BB765291" // 0x81 Door
    public static let window = "0000008B-0000-1000-8000-0026BB765291" // 0x8B Window
    public static let thermostat = "0000004A-0000-1000-8000-0026BB765291" // 0x4A Thermostat
    public static let humidity = "00000082-0000-1000-8000-0026BB765291" // 0x82 Humidity Sensor
    public static let smoke = "00000087-0000-1000-8000-0026BB765291" // 0x87 Smoke Sensor
    public static let carbonDioxide = "00000097-0000-1000-8000-0026BB765291" // 0x97 Carbon Dioxide Sensor
    public static let carbonMonoxide = "0000007F-0000-1000-8000-0026BB765291" // 0x7F Carbon Monoxide Sensor
    public static let lightSensor = "00000084-0000-1000-8000-0026BB765291" // 0x84 Light Sensor
    public static let statelessProgrammableSwitch = "00000089-0000-1000-8000-0026BB765291" // 0x89
    public static let doorbell = "00000121-0000-1000-8000-0026BB765291" // 0x121 Doorbell
    public static let battery = "00000096-0000-1000-8000-0026BB765291" // 0x96 Battery
    /// ADR 0034 §4.
    public static let airPurifier = "000000BB-0000-1000-8000-0026BB765291" // 0xBB Air Purifier
    public static let heaterCooler = "000000BC-0000-1000-8000-0026BB765291" // 0xBC Heater-Cooler
    public static let valve = "000000D0-0000-1000-8000-0026BB765291" // 0xD0 Valve
    public static let irrigationSystem = "000000CF-0000-1000-8000-0026BB765291" // 0xCF Irrigation System
    public static let faucet = "000000D7-0000-1000-8000-0026BB765291" // 0xD7 Faucet
    public static let securitySystem = "0000007E-0000-1000-8000-0026BB765291" // 0x7E Security System

    /// Informational services (never a `Device`, ADR 0025 §1): 0x3E Accessory Information, 0xA2 Protocol
    /// Information, 0xCC Service Label, 0x55 Pairing, 0x129 Data Stream Transport Management,
    /// 0x22A Wi-Fi Transport, 0x239 Accessory Runtime Information, 0x701 Thread Transport.
    public static let accessoryInformation = "0000003E-0000-1000-8000-0026BB765291" // 0x3E
    public static let protocolInformation = "000000A2-0000-1000-8000-0026BB765291" // 0xA2
    public static let serviceLabel = "000000CC-0000-1000-8000-0026BB765291" // 0xCC
    public static let pairing = "00000055-0000-1000-8000-0026BB765291" // 0x55
    public static let dataStreamTransport = "00000129-0000-1000-8000-0026BB765291" // 0x129
    public static let wiFiTransport = "0000022A-0000-1000-8000-0026BB765291" // 0x22A
    public static let accessoryRuntimeInformation = "00000239-0000-1000-8000-0026BB765291" // 0x239
    public static let threadTransport = "00000701-0000-1000-8000-0026BB765291" // 0x701
    /// Lock Management, Firmware Update and TV Input Source carry no user-facing state (verified on a real
    /// Home 2026-09-30: they surfaced as 23 "unknown" devices), so they are informational too.
    public static let lockManagement = "00000044-0000-1000-8000-0026BB765291" // 0x44
    public static let firmwareUpdate = "00000236-0000-1000-8000-0026BB765291" // 0x236
    public static let inputSource = "000000D9-0000-1000-8000-0026BB765291" // 0xD9
    /// Wi-Fi Router and Wi-Fi Satellite carry no user-facing state (ADR 0034 §4).
    public static let wiFiRouter = "0000020A-0000-1000-8000-0026BB765291" // 0x20A
    public static let wiFiSatellite = "0000020F-0000-1000-8000-0026BB765291" // 0x20F

    public static let informational: Set<String> = [
        accessoryInformation, protocolInformation, serviceLabel, pairing,
        dataStreamTransport, wiFiTransport, accessoryRuntimeInformation, threadTransport,
        lockManagement, firmwareUpdate, inputSource, wiFiRouter, wiFiSatellite,
    ]

    /// Whether a service type never becomes a `Device` (the documented informational list above).
    public static func isInformational(_ uuid: String) -> Bool {
        informational.contains(uuid.uppercased())
    }

    /// The `DeviceType` a HomeKit service maps to (ADR 0025 §1). Unknown (vendor or unmapped Apple) services
    /// are `.unknown`: they still become devices whose characteristics surface as `custom(...)` (PRD §12).
    public static func deviceType(forService uuid: String) -> DeviceType {
        descriptors[uuid.uppercased()]?.type ?? .unknown
    }

    /// A short human label for a service type ("Motion", "Light", …), used to disambiguate device names when
    /// one accessory exposes several user-facing services of different types. `nil` for unknown services.
    public static func label(forService uuid: String) -> String? {
        descriptors[uuid.uppercased()]?.label
    }

    private struct Descriptor: Sendable {
        let type: DeviceType
        let label: String
    }

    private static let descriptors: [String: Descriptor] = [
        light: Descriptor(type: .light, label: "Light"),
        `switch`: Descriptor(type: .switch, label: "Switch"),
        outlet: Descriptor(type: .outlet, label: "Outlet"),
        fan: Descriptor(type: .fan, label: "Fan"),
        fanV2: Descriptor(type: .fan, label: "Fan"),
        lock: Descriptor(type: .lock, label: "Lock"),
        garageDoor: Descriptor(type: .garageDoor, label: "Garage Door"),
        windowCovering: Descriptor(type: .windowCovering, label: "Window Covering"),
        door: Descriptor(type: .door, label: "Door"),
        window: Descriptor(type: .window, label: "Window"),
        thermostat: Descriptor(type: .thermostat, label: "Thermostat"),
        humidifier: Descriptor(type: .humidifier, label: "Humidifier"),
        temperature: Descriptor(type: .sensor, label: "Temperature"),
        humidity: Descriptor(type: .sensor, label: "Humidity"),
        motion: Descriptor(type: .sensor, label: "Motion"),
        contact: Descriptor(type: .sensor, label: "Contact"),
        occupancy: Descriptor(type: .sensor, label: "Occupancy"),
        leak: Descriptor(type: .sensor, label: "Leak"),
        smoke: Descriptor(type: .sensor, label: "Smoke"),
        carbonDioxide: Descriptor(type: .sensor, label: "CO₂"),
        carbonMonoxide: Descriptor(type: .sensor, label: "CO"),
        airQuality: Descriptor(type: .sensor, label: "Air Quality"),
        lightSensor: Descriptor(type: .sensor, label: "Light Level"),
        battery: Descriptor(type: .sensor, label: "Battery"),
        statelessProgrammableSwitch: Descriptor(type: .button, label: "Button"),
        doorbell: Descriptor(type: .doorbell, label: "Doorbell"),
        airPurifier: Descriptor(type: .airPurifier, label: "Air Purifier"),
        heaterCooler: Descriptor(type: .heaterCooler, label: "Heater-Cooler"),
        valve: Descriptor(type: .valve, label: "Valve"),
        irrigationSystem: Descriptor(type: .valve, label: "Irrigation"),
        faucet: Descriptor(type: .valve, label: "Faucet"),
        securitySystem: Descriptor(type: .securitySystem, label: "Security System"),
    ]
}

/// Apple-defined HAP characteristic UUIDs (`HMCharacteristic.characteristicType`), canonical long form;
/// the HAP short id is cited per entry. Covers the ADR 0025 §1 mapping list plus the characteristics the
/// `HAPService` services carry that surface as `custom(...)`.
public enum HAPCharacteristic {
    public static let on = "00000025-0000-1000-8000-0026BB765291" // 0x25 On
    public static let active = "000000B0-0000-1000-8000-0026BB765291" // 0xB0 Active
    public static let brightness = "00000008-0000-1000-8000-0026BB765291" // 0x08 Brightness
    public static let colorTemperature = "000000CE-0000-1000-8000-0026BB765291" // 0xCE Color Temperature
    public static let hue = "00000013-0000-1000-8000-0026BB765291" // 0x13 Hue
    public static let saturation = "0000002F-0000-1000-8000-0026BB765291" // 0x2F Saturation
    public static let currentTemperature = "00000011-0000-1000-8000-0026BB765291" // 0x11 Current Temperature
    public static let targetTemperature = "00000035-0000-1000-8000-0026BB765291" // 0x35 Target Temperature
    public static let currentRelativeHumidity = "00000010-0000-1000-8000-0026BB765291" // 0x10
    public static let motionDetected = "00000022-0000-1000-8000-0026BB765291" // 0x22 Motion Detected
    public static let contactSensorState = "0000006A-0000-1000-8000-0026BB765291" // 0x6A Contact Sensor State
    public static let occupancyDetected = "00000071-0000-1000-8000-0026BB765291" // 0x71 Occupancy Detected
    public static let lockCurrentState = "0000001D-0000-1000-8000-0026BB765291" // 0x1D Lock Current State
    public static let lockTargetState = "0000001E-0000-1000-8000-0026BB765291" // 0x1E Lock Target State
    public static let targetDoorState = "00000032-0000-1000-8000-0026BB765291" // 0x32 Target Door State
    public static let currentDoorState = "0000000E-0000-1000-8000-0026BB765291" // 0x0E Current Door State
    public static let obstructionDetected = "00000024-0000-1000-8000-0026BB765291" // 0x24 Obstruction Detected
    public static let targetPosition = "0000007C-0000-1000-8000-0026BB765291" // 0x7C Target Position
    public static let currentPosition = "0000006D-0000-1000-8000-0026BB765291" // 0x6D Current Position
    public static let positionState = "00000072-0000-1000-8000-0026BB765291" // 0x72 Position State
    public static let holdPosition = "0000006F-0000-1000-8000-0026BB765291" // 0x6F Hold Position
    public static let batteryLevel = "00000068-0000-1000-8000-0026BB765291" // 0x68 Battery Level
    public static let statusLowBattery = "00000079-0000-1000-8000-0026BB765291" // 0x79 Status Low Battery
    public static let chargingState = "0000008F-0000-1000-8000-0026BB765291" // 0x8F Charging State
    public static let outletInUse = "00000026-0000-1000-8000-0026BB765291" // 0x26 Outlet In Use
    public static let airQuality = "00000095-0000-1000-8000-0026BB765291" // 0x95 Air Quality
    public static let carbonDioxideLevel = "00000093-0000-1000-8000-0026BB765291" // 0x93 Carbon Dioxide Level
    public static let currentAmbientLightLevel = "0000006B-0000-1000-8000-0026BB765291" // 0x6B
    public static let leakDetected = "00000070-0000-1000-8000-0026BB765291" // 0x70 Leak Detected
    public static let smokeDetected = "00000076-0000-1000-8000-0026BB765291" // 0x76 Smoke Detected
    public static let programmableSwitchEvent = "00000073-0000-1000-8000-0026BB765291" // 0x73
    public static let targetHeatingCoolingState = "00000033-0000-1000-8000-0026BB765291" // 0x33
    public static let currentHeatingCoolingState = "0000000F-0000-1000-8000-0026BB765291" // 0x0F
    public static let rotationSpeed = "00000029-0000-1000-8000-0026BB765291" // 0x29 Rotation Speed
    public static let relativeHumidityHumidifierThreshold = "000000CA-0000-1000-8000-0026BB765291" // 0xCA

    /// ADR 0034 §2: fans.
    public static let rotationDirection = "00000028-0000-1000-8000-0026BB765291" // 0x28 Rotation Direction
    public static let swingMode = "000000B6-0000-1000-8000-0026BB765291" // 0xB6 Swing Mode
    public static let targetFanState = "000000BF-0000-1000-8000-0026BB765291" // 0xBF Target Fan State
    public static let targetAirPurifierState = "000000A8-0000-1000-8000-0026BB765291" // 0xA8
    /// Climate.
    public static let targetHeaterCoolerState = "000000B2-0000-1000-8000-0026BB765291" // 0xB2
    public static let currentHeaterCoolerState = "000000B1-0000-1000-8000-0026BB765291" // 0xB1
    public static let heatingThresholdTemperature = "00000012-0000-1000-8000-0026BB765291" // 0x12
    public static let coolingThresholdTemperature = "0000000D-0000-1000-8000-0026BB765291" // 0x0D
    public static let targetRelativeHumidity = "00000034-0000-1000-8000-0026BB765291" // 0x34
    public static let relativeHumidityDehumidifierThreshold = "000000C9-0000-1000-8000-0026BB765291" // 0xC9
    public static let targetHumidifierDehumidifierState = "000000B4-0000-1000-8000-0026BB765291" // 0xB4
    public static let currentHumidifierDehumidifierState = "000000B3-0000-1000-8000-0026BB765291" // 0xB3
    /// Security, safety, status.
    public static let securitySystemCurrentState = "00000066-0000-1000-8000-0026BB765291" // 0x66
    public static let securitySystemTargetState = "00000067-0000-1000-8000-0026BB765291" // 0x67
    public static let carbonMonoxideDetected = "00000069-0000-1000-8000-0026BB765291" // 0x69
    public static let carbonMonoxideLevel = "00000090-0000-1000-8000-0026BB765291" // 0x90
    public static let carbonDioxideDetected = "00000092-0000-1000-8000-0026BB765291" // 0x92
    public static let statusTampered = "0000007A-0000-1000-8000-0026BB765291" // 0x7A Status Tampered
    public static let statusFault = "00000077-0000-1000-8000-0026BB765291" // 0x77 Status Fault
    /// Water.
    public static let inUse = "000000D2-0000-1000-8000-0026BB765291" // 0xD2 In Use
    /// Air.
    public static let pm25Density = "000000C6-0000-1000-8000-0026BB765291" // 0xC6 PM2.5 Density
    public static let pm10Density = "000000C7-0000-1000-8000-0026BB765291" // 0xC7 PM10 Density
    public static let vocDensity = "000000C8-0000-1000-8000-0026BB765291" // 0xC8 VOC Density

    /// Descriptive characteristics that never surface as a capability, not even `custom(...)`: 0x23 Name,
    /// 0xE3 Configured Name, 0x14 Identify, 0xCB Service Label Index.
    public static let name = "00000023-0000-1000-8000-0026BB765291" // 0x23 Name
    public static let configuredName = "000000E3-0000-1000-8000-0026BB765291" // 0xE3 Configured Name
    public static let identify = "00000014-0000-1000-8000-0026BB765291" // 0x14 Identify
    public static let serviceLabelIndex = "000000CB-0000-1000-8000-0026BB765291" // 0xCB Service Label Index

    public static let informational: Set<String> = [name, configuredName, identify, serviceLabelIndex]
}
