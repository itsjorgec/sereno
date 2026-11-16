// CustomCapabilitiesFixtures — invented devices with vendor characteristics for the Custom capabilities pane tests
// (ADR 0037, D-130, D-131): an Eve-style plug pair reporting Consumption (number, W) and a vibration sensor with a
// listed characteristic HomeKit names and marks read-only. Ids and names are made up.

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

enum CapabilityFixtures {
    static let consumptionID = "E9A1C40D-27B3-4F18-9C61-3D7B0A55F21C"
    static let vibrationID = "4C7F02B8-91D6-4E0A-B35F-8A1E6C9D2704"
    static let counterID = "9A3C11F0-5B2E-4D71-A0C8-2F64E1B7D93A"
    /// An alias for a characteristic no device reports.
    static let orphanID = "1B1515F2-0000-4000-8000-000000000001"

    static var consumption: Capability {
        .custom(consumptionID)
    }

    static var vibration: Capability {
        .custom(vibrationID)
    }

    static var counter: Capability {
        .custom(counterID)
    }

    static let consumptionMetadata = HAPMetadata(
        minValue: 0,
        maxValue: 3680,
        stepValue: 0.1,
        units: "W",
        format: "float"
    )
    static let vibrationMetadata = HAPMetadata(validValues: [0, 1, 2], format: "uint8")

    static func id(_ index: Int) -> DeviceID {
        DeviceID(backend: "homekit", accessory: "CAFE0000-0000-4000-8000-00000000000\(index)", service: "1")
    }

    static let lamp = Device(
        id: id(1), backend: "homekit", name: "Living Room Lamp", room: "Living Room", type: .outlet,
        capabilities: [.onOff, consumption], reachable: true, lastSeen: Date(timeIntervalSince1970: 100),
        state: ["on_off": true, consumption.stringValue: 42.6],
        characteristicMetadata: [consumption: consumptionMetadata]
    )
    static let plug = Device(
        id: id(2), backend: "homekit", name: "Eve Energy", room: "Den", type: .outlet,
        capabilities: [.onOff, consumption, counter], reachable: true, lastSeen: Date(timeIntervalSince1970: 200),
        state: [consumption.stringValue: 118.9, counter.stringValue: 3],
        characteristicMetadata: [consumption: consumptionMetadata]
    )
    static let plugTwo = Device(
        id: id(3), backend: "homekit", name: "Eve Energy", room: "Office", type: .outlet,
        capabilities: [.onOff, consumption], reachable: true, lastSeen: nil,
        state: [consumption.stringValue: 7],
        characteristicMetadata: [consumption: consumptionMetadata]
    )
    static let sensor = Device(
        id: id(4), backend: "homekit", name: "Aqara Vibration Sensor", room: "Garage", type: .sensor,
        capabilities: [.battery, vibration], reachable: true, lastSeen: Date(timeIntervalSince1970: 50),
        state: [vibration.stringValue: 1],
        capabilityNames: [vibration.stringValue: "Vibration level"],
        readOnlyCapabilities: [vibration],
        characteristicMetadata: [vibration: vibrationMetadata]
    )

    static let devices = [lamp, plug, plugTwo, sensor]

    static func listing(_ alias: CapabilityAlias, devices: [Device] = []) -> CapabilityAliasListing {
        CapabilityAliasListing(
            alias: alias,
            devices: devices.map {
                CapabilityAliasDeviceValue(deviceID: $0.id, deviceName: $0.name, value: $0.state[alias.capability
                        .stringValue])
            },
            createdAt: UITest.t0, updatedAt: UITest.t0
        )
    }

    static let consumptionAlias = CapabilityAlias(
        characteristic: consumptionID, name: "Consumption", unit: "W", kind: .number(min: 0, max: 3680, step: 0.1)
    )
    static let orphanAlias = CapabilityAlias(
        characteristic: orphanID, name: "Old counter", kind: .number(min: nil, max: nil, step: nil), hidden: true
    )

    /// A service over fixed listings and devices that records what the model asks.
    @MainActor
    final class FakeService {
        var listings: [CapabilityAliasListing]
        var devices: [Device]
        var saved: [CapabilityAlias] = []
        var removed: [String] = []
        var imported: [(CapabilityAliasesDocument, Set<String>)] = []
        var refusal: (any Error)?

        init(listings: [CapabilityAliasListing] = [], devices: [Device] = CapabilityFixtures.devices) {
            self.listings = listings
            self.devices = devices
        }

        nonisolated func service() -> CustomCapabilitiesService {
            CustomCapabilitiesService(
                load: { await (self.listings, self.devices) },
                save: { alias in try await self.save(alias) },
                remove: { id in await self.remove(id) },
                importDocument: { document, keep in
                    await self.record(document, keep)
                    return CapabilityAliasImportResult(added: document.aliases.map(\.characteristic))
                },
                document: { only in
                    let aliases = await self.listings.map(\.alias)
                        .filter { only?.contains($0.characteristic) ?? true }
                        .map {
                            CapabilityAliasesDocument.Alias(
                                characteristic: $0.characteristic, name: $0.name, unit: $0.unit,
                                kind: .number(min: nil, max: nil, step: nil)
                            )
                        }
                    return CapabilityAliasesDocument(aliases: aliases)
                }
            )
        }

        private func save(_ alias: CapabilityAlias) throws {
            if let refusal {
                throw refusal
            }
            saved.append(alias)
            listings.removeAll { $0.id == alias.characteristic }
            listings.append(CapabilityFixtures.listing(alias))
        }

        private func remove(_ id: String) {
            removed.append(id)
            listings.removeAll { $0.id == id }
        }

        private func record(_ document: CapabilityAliasesDocument, _ keep: Set<String>) {
            imported.append((document, keep))
        }
    }

    @MainActor
    static func model(
        _ fake: FakeService, flows: [Flow] = [], clipboard: MemoryClipboard = MemoryClipboard(),
        announced: AnnouncementLog = AnnouncementLog()
    ) async -> CustomCapabilitiesModel {
        let model = CustomCapabilitiesModel(
            service: fake.service(), flowSource: { flows }, clipboard: { clipboard },
            announce: { announced.lines.append($0) }, now: { UITest.t0 }
        )
        await model.refresh()
        return model
    }

    @MainActor
    final class AnnouncementLog {
        var lines: [String] = []
    }
}
