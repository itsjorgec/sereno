// ApprovalTestSupport — an AppRuntime over a temporary database file with recording approval channels, so a test can
// ask, answer, time out, cancel and "relaunch" (a second runtime over the same file). Invented data only.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

struct ApprovalHarness {
    static let t0 = Date(timeIntervalSince1970: 1_795_000_000)

    let runtime: AppRuntime
    let clock: ManualClock
    let mac: RecordingApprovalChannel
    let slack: RecordingApprovalChannel
    let lines: LineLog
    let databaseURL: URL

    /// A runtime over `databaseURL` (a fresh temporary file when `nil`); pass the same URL, clock, channels and lines
    /// to "relaunch".
    init(
        databaseURL: URL? = nil,
        clock: ManualClock = ManualClock(now: ApprovalHarness.t0),
        mac: RecordingApprovalChannel = RecordingApprovalChannel(kind: .mac),
        slack: RecordingApprovalChannel = RecordingApprovalChannel(kind: .slack),
        lines: LineLog = LineLog(),
        handlers: [any ApprovalInboundHandler] = []
    ) {
        let url = databaseURL ?? Self.temporaryDatabase()
        self.databaseURL = url
        self.clock = clock
        self.mac = mac
        self.slack = slack
        self.lines = lines
        let secrets = InMemorySecretStore()
        runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(
                databaseURL: url,
                webhook: WebhookServerConfiguration(port: 0),
                approvals: ApprovalServerConfiguration(port: 0),
                approvalsLog: { lines.append($0) }
            ),
            backends: [],
            clock: clock,
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in secrets },
            approvalChannels: [mac, slack],
            approvalHandlers: handlers
        )
    }

    /// The same database, clock, channels and log in a new runtime (the previous one must be stopped).
    func relaunched() -> ApprovalHarness {
        ApprovalHarness(databaseURL: databaseURL, clock: clock, mac: mac, slack: slack, lines: lines)
    }

    static func temporaryDatabase() -> URL {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sereno-approvals-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "sereno.sqlite")
    }

    /// The Porch Light case: webhook trigger → Approval → `approved`: "yes", `denied`: "no".
    static func flow(
        slug: Slug = "porch",
        channel: String = "mac",
        timeout: JSONValue = "10m",
        onTimeout: String = "denied",
        extra: [String: JSONValue] = [:]
    ) -> Flow {
        var config: [String: JSONValue] = [
            "channel": .string(channel), "title": "Was that you?",
            "body": "{{ flow.name }} just came on.", "timeout": timeout,
            "on_timeout": .string(onTimeout),
        ]
        config.merge(extra) { $1 }
        return Flow(
            slug: slug,
            name: "Porch light",
            actions: [
                Action(slug: "start", type: .webhook, name: "Start", config: ["path": .string(slug.rawValue)]),
                Action(slug: "ask", type: .approval, name: "Ask", config: config),
                Action(slug: "yes", type: .transform, name: "Yes", config: ["template": ["ok": true]]),
                Action(slug: "no", type: .transform, name: "No", config: ["template": ["ok": false]]),
            ],
            edges: [
                Edge(from: "start", to: "ask"),
                Edge(from: "ask", port: .approved, to: "yes"),
                Edge(from: "ask", port: .denied, to: "no"),
            ]
        )
    }

    func start() async {
        await runtime.start()
    }

    @discardableResult
    func save(_ flow: Flow) async throws -> Flow {
        let repository = try #require(await runtime.flowRepository)
        let saved = try await repository.save(flow, at: clock.now)
        await runtime.apply(flow: saved)
        return saved
    }

    func run(_ flow: Flow) async throws -> RunID {
        try await runtime.runFlow(flowID: flow.id)
    }

    func run(_ id: RunID) async throws -> Run? {
        try await #require(await runtime.runRepository).run(id: id)
    }

    func executions(_ id: RunID) async throws -> [ActionExecution] {
        try await #require(await runtime.runRepository).executions(of: id)
    }

    /// Waits until the run has `status`, and returns it.
    @discardableResult
    func wait(
        for id: RunID, _ status: RunStatus, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws -> Run {
        try await poll("run \(status.rawValue)", sourceLocation: sourceLocation) {
            try await run(id)?.status == status
        }
        return try #require(try await run(id), sourceLocation: sourceLocation)
    }

    /// The pending rows of the run.
    func approvals(of id: RunID) async throws -> [PendingApproval] {
        try await ApprovalRepository(database: #require(await runtime.database)).approvals(runID: id)
    }

    /// The token the Mac channel was last given for the run's question.
    func macToken(of id: RunID) async throws -> String {
        let approval = try #require(try await approvals(of: id).last)
        return try #require(await mac.token(of: approval.id))
    }

    /// The slug of the action each succeeded execution ran, in order.
    func succeededSlugs(_ id: RunID) async throws -> [String] {
        try await executions(id).filter { $0.status == .succeeded }.map(\.actionSlug.rawValue)
    }

    /// Saves a Slack channel `home-alerts` with `responders`, enabled.
    @discardableResult
    func saveSlackChannel(responders: [String] = ["U0SAMPLE1"]) async throws -> ApprovalChannelRecord {
        try await runtime.saveApprovalChannel(ApprovalChannelRecord(
            slug: "home-alerts", kind: .slack, name: "Home alerts",
            config: [
                "channel_id": "C0SAMPLE", "bot_token": "slack_approvals", "signing_secret": "slack_approvals_signing",
                "responders": .array(responders.map(JSONValue.string)),
            ]
        ))
    }
}

/// Polls `condition` every 5 ms of wall time until it holds or `testWaitLimit` passes.
func poll(
    _ what: String,
    sourceLocation: SourceLocation = #_sourceLocation,
    _ condition: () async throws -> Bool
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
