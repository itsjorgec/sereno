// ApprovalConfigTests — the Approval action's config, rules and emitted event (ADR 0040 §2).

@testable import FlowEngine
import Foundation
import Testing

@Suite("ApprovalConfig (ADR 0040 §2)")
struct ApprovalConfigTests {
    @Test("Defaults: mac channel, 10 minutes, denied on timeout, no responders, Approve / Deny")
    func defaults() throws {
        let config = try #require(ApprovalConfig(config: ["title": "Was that you?"]))
        #expect(config.channel == "mac")
        #expect(config.timeout == .literal(DurationLiteral.approvalDefault))
        #expect(try config.timeoutSeconds(context: [:]) == 600)
        #expect(config.onTimeout == .denied)
        #expect(config.responders.isEmpty)
        #expect(config.labels == ApprovalConfig.defaultLabels)
        #expect(ObjectIdentifier(ActionType.approval.configType) == ObjectIdentifier(ApprovalConfig.self))
    }

    @Test("Every field reads as written")
    func fields() throws {
        let config = try #require(ApprovalConfig(config: [
            "channel": "slack-home", "body": "{{ trigger.device.name }} came on", "timeout": "1h",
            "on_timeout": "approved", "responders": ["U0123ABCD"],
            "labels": ["approve": "Yes, me", "deny": "{{ flow.name }}"],
        ]))
        #expect(config.channel == "slack-home")
        #expect(config.title == nil && config.body?.isTemplate == true)
        #expect(try config.timeoutSeconds(context: [:]) == 3600)
        #expect(config.onTimeout == .approved && config.onTimeout.port == .approved)
        #expect(config.responders == ["U0123ABCD"])
        #expect(config.labels.approve.raw == "Yes, me" && config.labels.deny.isTemplate)
    }

    @Test("title or body is required")
    func textRequired() {
        #expect(ApprovalConfig.issues(in: [:]).map(\.field) == ["title"])
        #expect(ApprovalConfig.issues(in: ["title": "  ", "body": ""]).map(\.field) == ["title"])
        #expect(ApprovalConfig.issues(in: ["body": "Allow?"]).isEmpty)
    }

    @Test("timeout is 30 s to 7 days", arguments: [
        ("30s", true), ("29s", false), ("7d", true), ("8d", false), ("604801", false), ("10m", true), ("soon", false),
    ])
    func timeoutRange(_ text: String, valid: Bool) {
        let issues = ApprovalConfig.issues(in: ["title": "t", "timeout": .string(text)])
        #expect(issues.isEmpty == valid, "\(text)")
        if !valid {
            #expect(issues.map(\.field) == ["timeout"])
        }
    }

    @Test("A timeout template renders at run time and is checked against the range")
    func timeoutTemplate() throws {
        let config = try #require(ApprovalConfig(config: ["title": "t", "timeout": "{{ trigger.wait }}"]))
        #expect(try config.timeoutSeconds(context: ["trigger": ["wait": "2m"]]) == 120)
        for bad: JSONValue in ["5s", "nope", "30d"] {
            #expect(throws: ActionError.self) { try config.timeoutSeconds(context: ["trigger": ["wait": bad]]) }
        }
    }

    @Test("on_timeout, responders and labels are checked")
    func otherRules() {
        #expect(ApprovalConfig.issues(in: ["title": "t", "on_timeout": "maybe"]).map(\.field) == ["on_timeout"])
        #expect(ApprovalConfig.issues(in: ["title": "t", "responders": ["U1", 7]]).map(\.field) == ["responders[1]"])
        #expect(ApprovalConfig.issues(in: ["title": "t", "responders": "U1"]).map(\.field) == ["responders"])
        let long = String(repeating: "x", count: 25)
        #expect(ApprovalConfig.issues(in: ["title": "t", "labels": ["approve": .string(long)]]).map(\.field)
            == ["labels.approve"])
        #expect(ApprovalConfig.issues(in: ["title": "t", "labels": ["deny": .string(String(long.dropLast()))]])
            .isEmpty)
        #expect(ApprovalConfig.issues(in: ["title": "t", "labels": "Yes"]).map(\.field) == ["labels"])
        #expect(ApprovalConfig.issues(in: ["title": "t", "channel": 3]).map(\.field) == ["channel"])
    }

    @Test("A missing label falls back to its default")
    func labelFallback() throws {
        let config = try #require(ApprovalConfig(config: ["title": "t", "labels": ["approve": "Allow"]]))
        #expect(config.labels.approve.raw == "Allow" && config.labels.deny.raw == "Deny")
    }

    @Test("The lenient on_timeout reader defaults to denied")
    func lenientOnTimeout() {
        #expect(ApprovalConfig.onTimeout(in: ["on_timeout": "approved"]) == .approved)
        #expect(ApprovalConfig.onTimeout(in: ["on_timeout": 1]) == .denied)
        #expect(ApprovalConfig.onTimeout(in: [:]) == .denied)
    }

    @Test("The decision event has the declared shape and picks its port")
    func decisionEvent() {
        let at = Date(timeIntervalSince1970: 1_795_880_527)
        let decision = ApprovalDecision(
            outcome: .approved,
            decidedBy: ApprovalDecision.Responder(channel: "slack", id: "U0123ABCD", name: "Ana"),
            decidedAt: at,
            waitedMilliseconds: 48210.4,
            channel: "slack-home"
        )
        #expect(decision.event == [
            "decision": "approved",
            "decided_by": ["channel": "slack", "id": "U0123ABCD", "name": "Ana"],
            "decided_at": "2026-11-28T15:42:07Z",
            "waited_ms": 48210,
            "comment": .null,
            "channel": "slack-home",
        ])
        #expect(decision.event.objectValue?.keys.sorted()
            == ApprovalConfig.declaredOutputShape.objectValue?.keys.sorted())
        #expect(decision.port(onTimeout: .approved) == .approved)

        let timedOut = ApprovalDecision(
            outcome: .timedOut, decidedBy: .mac, decidedAt: at, waitedMilliseconds: 600_000, channel: "mac"
        )
        #expect(timedOut.decidedBy == nil)
        #expect(timedOut.event["decided_by"] == .null && timedOut.event["decision"] == "timed_out")
        #expect(timedOut.port(onTimeout: .denied) == .denied)
        #expect(timedOut.port(onTimeout: .approved) == .approved)
        #expect(ApprovalDecision(
            outcome: .denied,
            decidedBy: .mac,
            decidedAt: at,
            waitedMilliseconds: -1,
            channel: "mac"
        )
        .port(onTimeout: .approved) == .denied)
        #expect(ApprovalDecision.Responder.mac == .init(channel: "mac", id: nil, name: "This Mac"))
    }

    @Test("Bounds are 32 per Flow and 256 per Mac")
    func bounds() {
        #expect(Approvals.maxPendingPerFlow == 32)
        #expect(Approvals.maxPendingPerMac == 256)
        #expect(ExecutionResult(output: 1).suspension == nil)
        let handle = ApprovalHandle(approvalID: UUID(), expiresAt: .distantFuture)
        #expect(ExecutionResult.suspended(handle).suspension == handle)
        #expect(ExecutionResult.suspended(handle).output == .null && ExecutionResult.suspended(handle).port == .default)
    }
}
