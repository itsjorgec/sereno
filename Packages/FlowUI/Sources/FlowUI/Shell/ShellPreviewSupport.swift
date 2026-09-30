// ShellPreviewSupport — an in-memory runtime and a sample Flow for the shell's #Previews.

import FlowEngine
import FlowServices
import Foundation
import SimulatedBackend

/// Preview fixtures (never used by the app).
@MainActor
enum ShellPreview {
    /// A runtime on an in-memory database with no devices.
    static func runtime() -> AppRuntime {
        AppRuntime(
            configuration: AppRuntimeConfiguration(webhook: WebhookServerConfiguration(port: 0)),
            backends: [SimulatedBackend(id: "homekit", devices: [])],
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
    }

    /// `motion → check → lamp / notify`.
    static let flow = Flow(
        slug: "porch_lights",
        name: "Porch lights at dusk",
        tags: ["lights", "evening"],
        actions: [
            Action(slug: "motion", type: .deviceEvent, name: "Motion", position: Point(x: 0, y: 0)),
            Action(slug: "check", type: .condition, name: "Is it dark?", position: Point(x: 0, y: 140)),
            Action(slug: "lamp", type: .deviceAction, name: "Porch lamp on", position: Point(x: -160, y: 280)),
            Action(slug: "notify", type: .notify, name: "Tell me", position: Point(x: 200, y: 280), enabled: false),
        ],
        edges: [
            Edge(from: "motion", to: "check"),
            Edge(from: "check", port: .true, to: "lamp"),
            Edge(from: "check", port: .false, to: "notify"),
        ]
    )

    static func document(selecting selection: Set<Slug> = []) -> EditorDocument {
        let document = EditorDocument(
            flow: flow, runtime: nil, clipboard: MemoryClipboard(), autosaveDelay: nil
        )
        document.setSelection(selection)
        return document
    }

    static func model() -> AppModel {
        AppModel(runtime: runtime(), clipboard: MemoryClipboard(), autosaveDelay: nil)
    }
}
