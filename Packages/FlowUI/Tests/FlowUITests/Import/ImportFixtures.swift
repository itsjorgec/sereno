// ImportFixtures — `.flow.json` documents and a device-backed runtime for the import tests (ADR 0029 §1).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

enum ImportFixtures {
    /// motion (Device Event on `$device.hall_motion`) → lamp (Device Action on `$device.lamp`) → call (HTTP with a
    /// credential).
    static func document(
        slug: Slug = "evening",
        name: String = "Evening",
        extraEdges: [Edge] = [],
        credentials: [Slug] = ["hub_token"]
    ) -> FlowDocument {
        FlowDocument(
            flow: .init(slug: slug, name: name),
            actions: [
                .init(slug: "motion", type: .deviceEvent, name: "Motion", config: [
                    "device_id": "$device.hall_motion", "capability": "motion", "condition": "changed",
                ]),
                .init(
                    slug: "lamp", type: .deviceAction, name: "Lamp",
                    config: ["device_id": "$device.lamp", "capability": "on_off", "value": true],
                    position: Point(x: 0, y: 140)
                ),
                .init(
                    slug: "call", type: .httpRequest, name: "Call",
                    config: ["method": "GET", "url": "https://example.com/{{ credentials.hub_token }}"],
                    position: Point(x: 0, y: 280)
                ),
            ],
            edges: [Edge(from: "motion", to: "lamp"), Edge(from: "lamp", to: "call")] + extraEdges,
            deviceRefs: [
                "lamp": .init(type: "light", capabilities: ["on_off", "brightness"], hint: "Living Room · Lamp"),
                "hall_motion": .init(type: "sensor", capabilities: ["motion"], hint: "Hallway · Motion"),
            ],
            credentialRefs: credentials
        )
    }

    static func data(_ document: FlowDocument = document()) throws -> Data {
        try FlowFormat.encode(document)
    }

    static let kitchenLight = Device(
        id: DeviceFixtures.id(10), backend: "homekit", name: "Ceiling", room: "Kitchen", type: .light,
        capabilities: [.onOff], reachable: true, lastSeen: nil, state: [:]
    )
    static let bedroomLight = Device(
        id: DeviceFixtures.id(11), backend: "homekit", name: "Bedside", room: "Bedroom", type: .light,
        capabilities: [.onOff, .brightness], reachable: true, lastSeen: nil, state: [:]
    )
    static let outlet = Device(
        id: DeviceFixtures.id(12), backend: "homekit", name: "Plug", room: nil, type: .outlet,
        capabilities: [.onOff], reachable: true, lastSeen: nil, state: [:]
    )

    /// Lamp (Living Room, light, exact), Bedside (Bedroom, light, exact), Ceiling (Kitchen, light only), Hall
    /// Motion, Bedroom Climate, Front Door, Plug.
    static let devices = DeviceFixtures.all + [kitchenLight, bedroomLight, outlet]

    /// A started runtime with `devices` and a credential named `hub_token`.
    static func runtime(devices: [Device] = devices) async throws -> AppRuntime {
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(webhook: WebhookServerConfiguration(port: 0)),
            backends: [SimulatedBackend(id: "homekit", devices: devices)],
            clock: ManualClock(now: UITest.t0),
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore(["hub_token": "test-only"]) }
        )
        await runtime.start()
        try await UITest.waitUntil("devices connected") {
            await runtime.deviceHub?.devices().count == devices.count
        }
        return runtime
    }

    @MainActor
    static func model(_ runtime: AppRuntime) async throws -> AppModel {
        let model = try AppModel(
            runtime: runtime,
            defaults: UITest.defaults(),
            clipboard: MemoryClipboard(),
            autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    /// Writes `data` to a fresh temporary file named `name`.
    static func file(_ data: Data, name: String = "evening.flow.json") throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sereno-import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appending(path: name)
        try data.write(to: url)
        return url
    }
}
