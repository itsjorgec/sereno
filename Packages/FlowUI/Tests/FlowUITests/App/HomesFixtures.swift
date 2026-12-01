// HomesFixtures — two invented homes for the multi-home UI tests (ADR 0041, D-157 to D-161): "Home A" (primary,
// administered) and "Beach House" (shared), each with a "Living Room Lamp", Beach House also a "Deck Motion" and a
// "Porch Light". A started runtime on SimulatedBackend and a loaded AppModel over it.

import DeviceKit
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

enum HomesFixtures {
    static let homeA = HomeID("0A000000-0000-4000-8000-00000000000A")
    static let beach = HomeID("0B000000-0000-4000-8000-00000000000B")

    static let homes = [
        HomeInfo(id: homeA, name: "Home A", isPrimary: true, isAdministrator: true),
        HomeInfo(id: beach, name: "Beach House", isAdministrator: false),
    ]

    /// A light (on/off) or a sensor (motion) in `home`.
    static func device(_ n: Int, _ name: String, room: String, type: DeviceType, home: HomeInfo) -> Device {
        Device(
            id: DeviceFixtures.id(100 + n), backend: "homekit", name: name, room: room, type: type,
            capabilities: type == .light ? [.onOff] : [.motion], reachable: true, lastSeen: nil, state: [:],
            home: home.ref
        )
    }

    static let lampA = device(1, "Living Room Lamp", room: "Living Room", type: .light, home: homes[0])
    static let lampB = device(2, "Living Room Lamp", room: "Living Room", type: .light, home: homes[1])
    static let porchB = device(3, "Porch Light", room: "Porch", type: .light, home: homes[1])
    static let deckB = device(4, "Deck Motion", room: "Deck", type: .sensor, home: homes[1])
    static let devices = [lampA, lampB, porchB, deckB]

    /// A started runtime whose homes are cached (`status.homes` lists both).
    static func runtime(homes: [HomeInfo] = homes, devices: [Device] = devices) async throws -> AppRuntime {
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(webhook: WebhookServerConfiguration(port: 0)),
            backends: [SimulatedBackend(id: "homekit", devices: devices, homes: homes)],
            clock: ManualClock(now: UITest.t0),
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
        await runtime.start()
        try await UITest.waitUntil("homes cached") {
            let cached = await runtime.status.homes.count == homes.count
            let listed = await runtime.deviceHub?.devices().count == devices.count
            return cached && listed
        }
        return runtime
    }

    /// A loaded model over `runtime` with its status read.
    @MainActor
    static func model(_ runtime: AppRuntime) async throws -> AppModel {
        let model = try AppModel(
            runtime: runtime, defaults: UITest.defaults(), clipboard: MemoryClipboard(), autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        await model.observer.refresh()
        return model
    }

    /// Saves `flow` in `home` through the repository and applies it.
    /// `at` defaults to a minute before the runtime's clock, so a Flow the runtime makes later is the newer one.
    static func save(
        _ flow: Flow, in home: HomeID, _ runtime: AppRuntime, at date: Date = UITest.t0.addingTimeInterval(-60)
    ) async throws -> Flow {
        var flow = flow
        flow.homeID = home
        let repository = try #require(await runtime.flowRepository)
        let saved = try await repository.save(flow, at: date)
        await runtime.apply(flow: saved)
        return saved
    }

    /// A Flow whose motion trigger and lamp step name `motion` and `lamp`, with an optional Webhook trigger and a
    /// Send to Flow step.
    static func flow(
        _ slug: Slug, name: String, lamp: Device? = nil, webhookPath: String? = nil, sendTo: String? = nil
    ) -> Flow {
        var actions: [Action] = []
        var edges: [Edge] = []
        if let webhookPath {
            actions.append(Action(slug: "hook", type: .webhook, name: "Hook", config: ["path": .string(webhookPath)]))
        } else {
            actions.append(Action(slug: "start", type: .schedule, name: "Start", config: [
                "mode": "interval", "expression": "1h",
            ]))
        }
        let first = actions[0].slug
        if let lamp {
            actions.append(Action(slug: "lamp", type: .deviceAction, name: "Lamp", config: [
                "device_id": .string(lamp.id.rawValue), "capability": "on_off", "value": true,
            ], position: Point(x: 0, y: 140)))
            edges.append(Edge(from: first, to: "lamp"))
        }
        if let sendTo {
            actions.append(Action(slug: "tell", type: .sendToFlow, name: "Tell", config: [
                "target_flow": .string(sendTo), "mode": "fire_and_forget",
            ], position: Point(x: 0, y: 280)))
            edges.append(Edge(from: actions[actions.count - 2].slug, to: "tell"))
        }
        return Flow(slug: slug, name: name, actions: actions, edges: edges)
    }
}
