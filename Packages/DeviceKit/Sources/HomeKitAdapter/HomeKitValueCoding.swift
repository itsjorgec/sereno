// HomeKitValueCoding — HomeKit objects and values ↔ DeviceKit value types (ADR 0025 §1). Called on the main
// actor by `HomeKitBridge` (snapshots) and from its delegate callbacks (values, authorization).

#if canImport(HomeKit)
    import DeviceKit
    import FlowEngine
    import Foundation
    import HomeKit

    enum HomeKitValueCoding {
        /// `HMHomeManagerAuthorizationStatus`, reduced to the session's three cases.
        static func authorization(_ status: HMHomeManagerAuthorizationStatus) -> HomeKitSession.Authorization {
            if status.contains(.authorized) {
                return .authorized
            }
            if status.contains(.restricted) {
                return .denied(restricted: true)
            }
            return status.contains(.determined) ? .denied(restricted: false) : .notDetermined
        }

        /// One home as values (ADR 0041 §1). `isPrimary` is `HMHome.isPrimary` (`HMHomeManager.primaryHome` is
        /// deprecated, "No longer supported", since iOS 16.1); `isAdministrator` is the current user's
        /// `HMHomeAccessControl`. HomeKit exposes no home location (ADR 0041 open question 1).
        static func home(_ home: HMHome) -> HomeInfo {
            HomeInfo(
                id: HomeID(home.uniqueIdentifier.uuidString),
                name: home.name,
                isPrimary: home.isPrimary,
                isAdministrator: home.homeAccessControl(for: home.currentUser).isAdministrator
            )
        }

        static func snapshot(of accessory: HMAccessory) -> HAPAccessorySnapshot {
            HAPAccessorySnapshot(
                uuid: accessory.uniqueIdentifier.uuidString,
                name: accessory.name,
                room: accessory.room?.name,
                isReachable: accessory.isReachable,
                services: accessory.services.map(snapshot(of:)),
                // Cached properties of `HMAccessory` (plain `readonly copy` strings, iOS 11 / Catalyst): reading
                // them sends nothing to the accessory. The serial number is not read.
                hardware: Device.Hardware.make(
                    manufacturer: accessory.manufacturer,
                    model: accessory.model,
                    firmware: accessory.firmwareVersion
                )
            )
        }

        static func snapshot(of service: HMService) -> HAPServiceSnapshot {
            HAPServiceSnapshot(
                uuid: service.uniqueIdentifier.uuidString,
                typeUUID: service.serviceType,
                name: service.name,
                isPrimary: service.isPrimaryService,
                characteristics: service.characteristics.map(snapshot(of:))
            )
        }

        static func snapshot(of characteristic: HMCharacteristic) -> HAPCharacteristicSnapshot {
            let properties = Set(characteristic.properties)
            return HAPCharacteristicSnapshot(
                typeUUID: characteristic.characteristicType,
                value: json(characteristic.value),
                metadata: characteristic.metadata.map(metadata(of:)),
                isReadable: properties.contains(HMCharacteristicPropertyReadable),
                isWritable: properties.contains(HMCharacteristicPropertyWritable),
                supportsNotification: properties.contains(HMCharacteristicPropertySupportsEventNotification),
                name: HomeKitCharacteristicNaming.name(
                    localizedDescription: characteristic.localizedDescription,
                    manufacturerDescription: characteristic.metadata?.manufacturerDescription
                )
            )
        }

        static func metadata(of metadata: HMCharacteristicMetadata) -> HAPMetadata {
            HAPMetadata(
                minValue: metadata.minimumValue?.doubleValue,
                maxValue: metadata.maximumValue?.doubleValue,
                stepValue: metadata.stepValue?.doubleValue,
                units: metadata.units,
                validValues: metadata.validValues?.map(\.intValue),
                format: metadata.format
            )
        }

        /// A HomeKit value as JSON: `NSNumber` booleans stay booleans, other numbers become doubles, `Data`
        /// (TLV8) becomes base64, anything else unknown becomes `null`.
        static func json(_ value: Any?) -> JSONValue {
            guard let value else { return .null }
            switch value {
            case let number as NSNumber:
                return CFGetTypeID(number) == CFBooleanGetTypeID() ? .bool(number.boolValue) :
                    .number(number.doubleValue)
            case let string as String:
                return .string(string)
            case let data as Data:
                return .string(data.base64EncodedString())
            case let array as [Any]:
                return .array(array.map(json))
            default:
                return .null
            }
        }

        /// A HAP-form JSON value (from `HomeKitMapping.writes`) as the object `writeValue` takes: booleans and
        /// numbers as `NSNumber` (integral numbers as integers, which HAP's int formats require), strings as-is.
        static func object(_ value: JSONValue) -> Any? {
            switch value {
            case let .bool(bool):
                return NSNumber(value: bool)
            case let .number(number):
                let integral = number.rounded() == number && abs(number) < 9_007_199_254_740_992
                return integral ? NSNumber(value: Int(number)) : NSNumber(value: number)
            case let .string(string):
                return string
            case .null, .array, .object:
                return nil
            }
        }
    }
#endif
