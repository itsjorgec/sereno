// ApprovalRunTextTests — the waiting and decided Approval words of the runs drawer and the canvas (D-142, D-145).

import FlowEngine
@testable import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Approval run text")
struct ApprovalRunTextTests {
    static let calendar = Calendar.fixed()
    static let locale = Locale(identifier: "en_US")
    static let now = UITest.t0

    static func summary(
        channel: String? = "This Mac", requested: TimeInterval = -120, expires: TimeInterval = 480,
        state: PendingApproval.State = .pending, decided: TimeInterval? = nil, executionID: ExecutionID = ExecutionID()
    ) -> ApprovalSummary {
        ApprovalSummary(
            approvalID: UUID(), runID: RunID(), executionID: executionID, channelID: UUID(), channelName: channel,
            state: state, requestedAt: now.addingTimeInterval(requested), expiresAt: now.addingTimeInterval(expires),
            onTimeout: .denied, title: "Was that you?", decision: nil, decidedBy: nil,
            decidedAt: decided.map { now.addingTimeInterval($0) }
        )
    }

    static func step(
        status: ExecutionStatus, output: JSONValue? = nil, port: FlowEngine.Port? = nil, error: RunError? = nil
    ) -> ActionExecution {
        ActionExecution(
            runID: RunID(), actionID: ActionID(), actionSlug: "was_that_you", actionType: .approval,
            parentExecutionID: ExecutionID(), port: port, status: status, input: [:], output: output, error: error,
            startedAt: now.addingTimeInterval(-60), finishedAt: status == .waiting ? nil : now
        )
    }

    static func decision(
        _ outcome: String, channel: String = "slack", name: String? = "Ana", waited: Double = 48000
    ) -> JSONValue {
        [
            "decision": .string(outcome),
            "decided_by": outcome == "timed_out" ? .null : [
                "channel": .string(channel), "id": channel == "mac" ? .null : "U0123ABCD",
                "name": name.map(JSONValue.string) ?? .null,
            ],
            "decided_at": .string(now.addingTimeInterval(-30).formatted(Date.ISO8601FormatStyle())),
            "waited_ms": .number(waited), "comment": .null, "channel": "home-alerts",
        ]
    }

    @Test("Time left uses at most two units and minutes at the smallest; after the deadline it is timing out")
    func timeLeft() {
        func left(_ seconds: TimeInterval) -> String? {
            ApprovalRunText.timeLeft(until: Self.now.addingTimeInterval(seconds), now: Self.now)
        }
        #expect(left(30) == "less than 1 min left")
        #expect(left(8 * 60 + 30) == "8 min left")
        #expect(left(70 * 60) == "1 h 10 min left")
        #expect(left(3600) == "1 h left")
        #expect(left(2 * 86400 + 4 * 3600 + 120) == "2 d 4 h left")
        #expect(left(0) == nil)
        #expect(ApprovalRunText.timeLeftText(until: Self.now.addingTimeInterval(-5), now: Self.now) == "Timing out…")
    }

    @Test("Waiting row and asked line name the channel and the times")
    func waitingWords() {
        let line = ApprovalRunText.waitingLine(
            channel: "This Mac", expiresAt: Self.now.addingTimeInterval(480), now: Self.now
        )
        #expect(line == "Waiting for This Mac · 8 min left")
        let asked = ApprovalRunText.askedLine(
            channel: "This Mac", requestedAt: Self.now.addingTimeInterval(-120),
            expiresAt: Self.now.addingTimeInterval(480), now: Self.now, calendar: Self.calendar, locale: Self.locale
        )
        // 12:00 UTC is 7:00 AM in Chicago.
        #expect(asked == "No answer yet. Asked on This Mac at 6:58 AM; waits until 7:08 AM.")
        #expect(ApprovalRunText.channelName(nil) == "its channel")
    }

    @Test("A decided step's summary line: approved, denied, on This Mac, timed out")
    func decisions() {
        func line(_ execution: ActionExecution, _ summary: ApprovalSummary? = nil) -> String? {
            ApprovalRunText.decisionLine(
                execution: execution, summary: summary, now: Self.now, calendar: Self.calendar, locale: Self.locale
            )
        }
        let remote = Self.summary(channel: "Home alerts")
        #expect(line(Self.step(status: .succeeded, output: Self.decision("approved")), remote)
            == "Approved by Ana · Home alerts · 6:59 AM · waited 48 s")
        #expect(line(Self.step(status: .succeeded, output: Self.decision("denied", name: nil)), remote)
            == "Denied by U0123ABCD · Home alerts · 6:59 AM · waited 48 s")
        #expect(line(Self.step(status: .succeeded, output: Self.decision("approved", channel: "mac", waited: 120_000)))
            == "Approved on This Mac · 6:59 AM · waited 2 min")
        let timedOut = Self.step(status: .succeeded, output: Self.decision("timed_out", waited: 600_000), port: .denied)
        #expect(line(timedOut, Self.summary(requested: -600, expires: 0)) == "No answer in 10 min · treated as denied")
        let approvedTimeout = Self.step(
            status: .succeeded, output: Self.decision("timed_out", waited: 600_000), port: .approved
        )
        #expect(line(approvedTimeout) == "No answer in 10 min · treated as approved")
        #expect(line(Self.step(status: .waiting)) == nil)
    }

    @Test("Cancelled steps say who cancelled them")
    func cancellations() {
        func line(_ code: String) -> String? {
            ApprovalRunText.decisionLine(
                execution: Self.step(status: .cancelled, error: RunError(code: code, message: "x")), summary: nil,
                now: Self.now, calendar: Self.calendar, locale: Self.locale
            )
        }
        #expect(line("cancelled") == "Cancelled in Sereno · 7:00 AM")
        #expect(line("flow_disabled") == "Cancelled: the Flow was turned off")
        #expect(line("flow_deleted") == "Cancelled: the Flow was deleted")
        let cancelled = Self.summary(requested: -360, state: .cancelled, decided: 0)
        #expect(ApprovalRunText.cancelledRow(cancelled) == "Cancelled · waited 6 min")
        #expect(ApprovalRunText.cancelledRow(Self.summary()) == nil)
    }

    @Test("Canvas footers while waiting and once decided")
    func canvasFooters() {
        func footer(_ execution: ActionExecution, _ summary: ApprovalSummary? = nil) -> String? {
            ApprovalRunText.canvasFooter(
                execution: execution, summary: summary, now: Self.now, calendar: Self.calendar, locale: Self.locale
            )
        }
        #expect(footer(Self.step(status: .waiting), Self.summary()) == "Waiting for This Mac · 8 min left")
        #expect(footer(Self.step(status: .succeeded, output: Self.decision("approved"))) == "Approved by Ana · 6:59 AM")
        #expect(footer(Self.step(status: .succeeded, output: Self.decision("approved", channel: "mac")))
            == "Approved on This Mac · 6:59 AM")
        #expect(footer(Self.step(status: .succeeded, output: Self.decision("denied"))) == "Denied by Ana · 6:59 AM")
        #expect(footer(
            Self.step(status: .succeeded, output: Self.decision("timed_out", waited: 600_000), port: .denied)
        ) == "No answer in 10 min · denied")
        #expect(footer(Self.step(status: .cancelled, error: RunError(code: "cancelled", message: "x"))) == "Cancelled")
        #expect(footer(Self.step(status: .failed, error: RunError(code: "approval_channel_error", message: "x"))) ==
            nil)
    }

    @Test("The cancel confirm's words")
    func cancelConfirm() {
        #expect(ApprovalRunText.cancelMessage(channel: "Home alerts", flow: "Porch light guard", step: "Was that you?")
            == "The question in Home alerts is withdrawn and “Porch light guard” stops at “Was that you?”. "
            + "Nothing after it runs.")
        #expect(ApprovalRunText.cancelTitle == "Cancel this run?")
        #expect(ApprovalRunText.keepWaiting == "Keep waiting")
        #expect(ApprovalRunText.cancelRun == "Cancel run")
        #expect(ApprovalRunText.cancelMenuTitle == "Cancel run…")
    }

    @Test("The overlay gives Approval nodes their footer and drops a cancel's error")
    func overlayNotes() throws {
        let flow = Flow(
            slug: "guard", name: "Porch light guard",
            actions: [
                Action(slug: "light_on", type: .deviceEvent, name: "Light on"),
                Action(slug: "was_that_you", type: .approval, name: "Was that you?"),
            ],
            edges: [Edge(from: "light_on", to: "was_that_you")]
        )
        var builder = RunBuilder(flow: flow, status: .waiting)
        let trigger = builder.add("light_on")
        let waitingID = builder.add("was_that_you", after: trigger, status: .waiting)
        var overlay = RunPathHighlighter.overlay(run: builder.run, executions: builder.executions, flow: flow)
        RunApprovals.annotate(
            &overlay, executions: builder.executions, flow: flow,
            summary: Self.summary(executionID: waitingID), at: (Self.now, Self.calendar)
        )
        #expect(overlay.nodes["was_that_you"]?.note == "Waiting for This Mac · 8 min left")
        #expect(CanvasRunStyle.node("was_that_you", in: overlay).badge == .waiting)
        #expect(overlay.nodes["light_on"]?.note == nil)

        var cancelled = RunBuilder(flow: flow, status: .aborted)
        let root = cancelled.add("light_on")
        cancelled.add(
            "was_that_you", after: root, status: .cancelled, error: RunError(code: "cancelled", message: "Cancelled.")
        )
        var aborted = RunPathHighlighter.overlay(run: cancelled.run, executions: cancelled.executions, flow: flow)
        RunApprovals.annotate(
            &aborted, executions: cancelled.executions, flow: flow, summary: nil, at: (Self.now, Self.calendar)
        )
        let node = try #require(aborted.nodes["was_that_you"])
        #expect(node.note == "Cancelled" && node.error == nil)
    }
}
