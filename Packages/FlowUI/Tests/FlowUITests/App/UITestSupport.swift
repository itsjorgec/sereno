// UITestSupport — an in-memory AppRuntime on SimulatedBackend + ManualClock (like FlowServicesTests'
// RuntimeTestSupport), sample Flows, and isolated UserDefaults for the FlowUI model tests (ADR 0027 §6).

import CoreGraphics
import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

/// How long a polling wait may take before it records an issue and gives up. A hang guard only: a passing test
/// never reaches it, so it is generous. `swift test --parallel` on a shared CI runner can hold the main actor for
/// several seconds at once, and a 3–5 s limit then failed waits whose condition was about to hold.
let testWaitLimit: Duration = .seconds(30)

enum UITest {
    static let t0 = Date(timeIntervalSince1970: 1_790_769_600) // 2026-09-30T12:00:00Z

    /// A runtime with an in-memory database, no devices, a manual clock and recording channels.
    static func runtime() -> AppRuntime {
        AppRuntime(
            configuration: AppRuntimeConfiguration(webhook: WebhookServerConfiguration(port: 0)),
            backends: [SimulatedBackend(id: "homekit", devices: [])],
            clock: ManualClock(now: t0),
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
    }

    /// Fresh defaults per test so persisted `ui.*` keys never leak between tests.
    static func defaults() throws -> UserDefaults {
        let suite = "sereno.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    /// `start → lamp → notify`, with `notify` referencing `lamp` and `start`, in a vertical column.
    static func chain() -> Flow {
        Flow(
            slug: "evening",
            name: "Evening",
            actions: [
                Action(slug: "start", type: .schedule, name: "Start", position: Point(x: 0, y: 0)),
                Action(
                    slug: "lamp", type: .transform, name: "Lamp",
                    config: ["template": ["on": "{{ start.fired_at }}"]], position: Point(x: 0, y: 140)
                ),
                Action(
                    slug: "notify", type: .notify, name: "Notify",
                    config: ["title": "{{ lamp.on }}", "body": "{{ start.fired_at }}"], position: Point(x: 0, y: 280)
                ),
            ],
            edges: [Edge(from: "start", to: "lamp"), Edge(from: "lamp", to: "notify")]
        )
    }

    /// A settable clock for coalescing tests.
    @MainActor
    final class Clock {
        var now = UITest.t0

        func advance(_ seconds: TimeInterval) {
            now = now.addingTimeInterval(seconds)
        }
    }

    @MainActor
    static func document(
        _ flow: Flow = chain(),
        runtime: AppRuntime? = nil,
        clock: Clock = Clock(),
        clipboard: MemoryClipboard = MemoryClipboard(),
        autosaveDelay: Duration? = nil,
        defaults: UserDefaults? = nil
    ) throws -> EditorDocument {
        try EditorDocument(
            flow: flow,
            runtime: runtime,
            defaults: defaults ?? Self.defaults(),
            clipboard: clipboard,
            autosaveDelay: autosaveDelay,
            now: { clock.now }
        )
    }

    /// Polls `condition` every 5 ms until it holds or `testWaitLimit` passes.
    @MainActor
    static func waitUntil(
        _ what: String,
        sourceLocation: SourceLocation = #_sourceLocation,
        _ condition: @MainActor () async throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + testWaitLimit
        while ContinuousClock.now < deadline {
            if try await condition() {
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("Timed out waiting for \(what)", sourceLocation: sourceLocation)
    }
}

extension Flow {
    func edgeSet() -> Set<Edge> {
        Set(edges)
    }
}
