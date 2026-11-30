// ApprovalWordingTests — D-148's sentences, the Mac notification's identifiers and userInfo, and reading a response.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Approval wording and the Mac notification (D-148, ADR 0040 §4(a))")
struct ApprovalWordingTests {
    static let wording = ApprovalWording(
        timeZone: TimeZone(identifier: "UTC") ?? .current,
        locale: Locale(identifier: "en_US")
    )
    static let at = Date(timeIntervalSince1970: 1_795_000_000) // 2026-11-17 11:06:40 UTC

    static func question(
        title: String? = "Was that you?",
        body: String? = "The porch light came on.",
        onTimeout: ApprovalConfig.OnTimeout = .denied,
        repost: Bool = false
    ) -> ApprovalQuestion {
        ApprovalQuestion(
            approvalID: UUID(), token: ApprovalToken.generate(), title: title, body: body,
            labels: PendingApproval.Labels(approve: "Approve", deny: "Deny"), flowName: "Porch light",
            channel: ApprovalChannelRecord(slug: "mac", kind: .mac, name: "This Mac"), requestedAt: at,
            expiresAt: at.addingTimeInterval(600), onTimeout: onTimeout, responders: [], isRepost: repost
        )
    }

    @Test("durations: whole words for vendors, short words for the Mac")
    func durations() {
        #expect(ApprovalWording.vendorDuration(600) == "10 minutes")
        #expect(ApprovalWording.vendorDuration(7200) == "2 hours")
        #expect(ApprovalWording.vendorDuration(86400) == "1 day")
        #expect(ApprovalWording.vendorDuration(5400) == "1 hour 30 minutes")
        #expect(ApprovalWording.shortDuration(30) == "30 s")
        #expect(ApprovalWording.shortDuration(5400) == "1 h 30 min")
        #expect(ApprovalWording.shortDuration(7 * 86400) == "7 d")
    }

    @Test("vendor message lines")
    func vendorLines() {
        let ana = ApprovalDecision.Responder(channel: "slack", id: "U0SAMPLE1", name: "Ana")
        #expect(Self.wording.openFooter(flowName: "Porch light", timeout: 600)
            == "Sereno · Porch light · answer within 10 minutes")
        #expect(Self.wording.closedFooter(.approved(by: ana, at: Self.at), timeout: 600)
            .hasPrefix("Approved by Ana at 11:06"))
        #expect(Self.wording.closedFooter(.timedOut(onTimeout: .denied), timeout: 600)
            == "No answer in 10 minutes · treated as denied")
        #expect(Self.wording.closedFooter(.cancelled(.flowDisabled), timeout: 600) == "Cancelled in Sereno")
        #expect(ApprovalWording.notAResponder(allowed: ["U1", "U2"]).text == "Only <@U1> or <@U2> can answer this.")
        #expect(ApprovalWording.notAResponder(allowed: ["1", "2", "3", "4"]).text
            == "Only the people on this question's list can answer it.")
        #expect(Self.wording.alreadyAnswered(nil).text == "This question is no longer open.")
    }

    @Test("the Mac notification: title, subtitle, body with the answer-within line")
    func macText() {
        let question = Self.question()
        #expect(ApprovalWording.macTitle(question) == "Was that you?")
        #expect(ApprovalWording.macSubtitle(question) == "Porch light")
        #expect(ApprovalWording.macBody(question, now: Self.at)
            == "The porch light came on.\nAnswer within 10 min. No answer counts as “Deny”.")
        let untitled = Self.question(title: nil, onTimeout: .approved)
        #expect(ApprovalWording.macTitle(untitled) == "Porch light")
        #expect(ApprovalWording.macSubtitle(untitled) == "")
        #expect(ApprovalWording.macBody(untitled, now: Self.at).hasSuffix("No answer counts as “Approve”."))
        let reposted = Self.question(repost: true)
        #expect(ApprovalWording.macBody(reposted, now: Self.at.addingTimeInterval(120))
            .hasSuffix("Answer within 8 min. No answer counts as “Deny”."))
    }

    @Test("a notification response is read only from an approval category, Approve or Deny, with a token")
    func notificationAnswer() {
        let token = ApprovalToken.generate()
        let info: [AnyHashable: Any] = MacApprovalNotification.userInfo(token: token)
        #expect(MacApprovalNotification.answer(
            categoryIdentifier: "sereno.approval", actionIdentifier: "approve", userInfo: info
        ) == MacApprovalAnswer(token: token, decision: .approved))
        let custom = MacApprovalNotification.categoryIdentifier(for: .init(approve: "Let in", deny: "Keep out"))
        #expect(custom.hasPrefix("sereno.approval.labels."))
        #expect(MacApprovalNotification.answer(categoryIdentifier: custom, actionIdentifier: "deny", userInfo: info)
            == MacApprovalAnswer(token: token, decision: .denied))
        #expect(MacApprovalNotification.answer(
            categoryIdentifier: "sereno.flow", actionIdentifier: "approve", userInfo: info
        ) == nil)
        #expect(MacApprovalNotification.answer(
            categoryIdentifier: "sereno.approval", actionIdentifier: "com.apple.UNNotificationDefaultActionIdentifier",
            userInfo: info
        ) == nil)
        #expect(MacApprovalNotification.answer(
            categoryIdentifier: "sereno.approval", actionIdentifier: "approve", userInfo: ["sereno.approval.token": "x"]
        ) == nil)
        #expect(MacApprovalNotification.categoryIdentifier(for: MacApprovalNotification.defaultLabels)
            == "sereno.approval")
    }
}
