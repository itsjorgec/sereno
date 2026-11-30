// ApprovalFinalQATests — seams found in the final approvals QA (ADR 0040): a Flow turned off while its question is
// still being posted must not leave the run waiting forever. Invented data only.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

/// A `mac` channel whose posts wait until the test releases them (a slow vendor), recording nothing else.
actor GatedApprovalChannel: ApprovalChannel {
    nonisolated let kind = ApprovalChannelRecord.Kind.mac
    private var waiting: [CheckedContinuation<Void, Never>] = []
    private var open = false
    private(set) var started = 0
    /// The `message_ref` of every update, with its outcome.
    private(set) var updates: [(reference: JSONValue?, outcome: ApprovalMessageOutcome)] = []

    func post(_: ApprovalQuestion) async throws -> JSONValue {
        started += 1
        if !open {
            await withCheckedContinuation { waiting.append($0) }
        }
        return ["gated": .number(Double(started))]
    }

    func update(_ message: ApprovalMessage, outcome: ApprovalMessageOutcome) {
        updates.append((message.messageRef, outcome))
    }

    /// Lets every held and later post return.
    func release() {
        open = true
        for continuation in waiting {
            continuation.resume()
        }
        waiting = []
    }
}

@Suite("Approvals final QA (ADR 0040)", .timeLimit(.minutes(1)))
struct ApprovalFinalQATests {
    @Test("a Flow turned off while its question is being posted ends the run flow_disabled, not waiting forever")
    func disabledDuringPost() async throws {
        let gate = GatedApprovalChannel()
        let clock = ManualClock(now: ApprovalHarness.t0)
        let secrets = InMemorySecretStore()
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(
                databaseURL: ApprovalHarness.temporaryDatabase(),
                webhook: WebhookServerConfiguration(port: 0),
                approvals: ApprovalServerConfiguration(port: 0),
                approvalsLog: { _ in }
            ),
            backends: [],
            clock: clock,
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in secrets },
            approvalChannels: [gate]
        )
        await runtime.start()
        let repository = try #require(await runtime.flowRepository)
        let flow = try await repository.save(ApprovalHarness.flow(), at: clock.now)
        await runtime.apply(flow: flow)
        let id = try await runtime.runFlow(flowID: flow.id)
        try await poll("the post started") { await gate.started == 1 }

        let approvals = try ApprovalRepository(database: #require(await runtime.database))
        let disabling = Task { try await runtime.setEnabled(flowID: flow.id, enabled: false) }
        try await poll("the question withdrawn") {
            try await approvals.approvals(runID: id).first?.state == .cancelled
        }
        await gate.release()
        try await disabling.value

        let runs = try #require(await runtime.runRepository)
        try await poll("the run ended") {
            let status = try await runs.run(id: id)?.status
            return status != nil && status != .running && status != .waiting
        }
        let run = try #require(try await runs.run(id: id))
        #expect(run.status == .aborted)
        #expect(run.error?.code == "flow_disabled")
        // The message that appeared after the withdrawal is withdrawn too ("Cancelled in Sereno").
        let updates = await gate.updates
        #expect(updates.contains { $0.reference == ["gated": 1] && $0.outcome == .cancelled(.cancelled) })
        await runtime.stop()
    }
}
