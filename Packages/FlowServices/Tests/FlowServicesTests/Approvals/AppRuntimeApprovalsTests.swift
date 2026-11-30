// AppRuntimeApprovalsTests — the runtime's approvals surface (ADR 0040 §5, §6, §8, §9): the listener runs only while an
// enabled remote channel exists, backups carry channels and never pending rows or the tunnel settings, restore keeps
// ids, readiness words, the status counts and the MCP runtime_status block.

import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("AppRuntime approvals (ADR 0040 §5, §6, §8)", .timeLimit(.minutes(1)))
struct AppRuntimeApprovalsTests {
    @Test("the listener is off with only the Mac channel and on while a Slack channel is enabled")
    func listenerLifecycle() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        #expect(await harness.runtime.status.approvals.listener == .off)
        var channel = try await harness.saveSlackChannel()
        #expect(await harness.runtime.status.approvals.listener.port != nil)
        channel.enabled = false
        try await harness.runtime.saveApprovalChannel(channel)
        #expect(await harness.runtime.status.approvals.listener == .off)
        channel.enabled = true
        try await harness.runtime.saveApprovalChannel(channel)
        #expect(await harness.runtime.status.approvals.listener.port != nil)
        try await harness.runtime.deleteApprovalChannel(id: channel.id)
        #expect(await harness.runtime.status.approvals.listener == .off)
        let kinds = await harness.runtime.status.approvals.channels
        #expect(kinds == [ApprovalsStatus.Channel(kind: "mac", enabled: true)])
        await harness.runtime.stop()
    }

    @Test("Check reachability needs a public URL and a running listener, and never runs by itself")
    func reachabilityPreconditions() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        #expect(await harness.runtime.checkReachability() == .noPublicURL)
        try await harness.runtime.setApprovalsPublicURL("mac.tail0000.ts.net/some/path")
        #expect(await harness.runtime.approvalsPublicURL() == "https://mac.tail0000.ts.net")
        #expect(await harness.runtime.checkReachability() == .listenerOff)
        #expect(AppRuntime.approvalsVendorURL(publicURL: "https://mac.tail0000.ts.net", kind: .slack)
            == "https://mac.tail0000.ts.net/approvals/slack")
        #expect(AppRuntime.approvalsForwardAddress(port: 8645) == "http://127.0.0.1:8645")
        await harness.runtime.stop()
    }

    @Test("the backup carries approval channels (format 4), not pending rows or approvals.* settings")
    func backup() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        try await harness.saveSlackChannel()
        try await harness.runtime.setApprovalsPublicURL("https://mac.tail0000.ts.net")
        let flow = try await harness.save(ApprovalHarness.flow())
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let backup = try await harness.runtime.backupDocument(appVersion: "0.3.0")
        #expect(backup.formatVersion == 4)
        #expect(backup.approvalChannels.map(\.slug) == ["home-alerts", "mac"])
        let slack = try #require(backup.approvalChannels.first)
        #expect(slack.kind == "slack")
        #expect(slack.config["bot_token"] == "slack_approvals")
        #expect(backup.settings[SettingsKey.approvalsPublicURL] == nil)
        let text = try String(bytes: BackupDocument.encode(backup), encoding: .utf8) ?? ""
        #expect(!text.contains("pending_approvals"))
        #expect(!text.contains("tail0000"))
        let token = try await harness.macToken(of: id)
        #expect(!text.contains(token))
        await harness.runtime.stop()
    }

    @Test("restoring a v4 backup replaces the channels and keeps the id of a slug that exists here")
    func restore() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let existing = try await harness.saveSlackChannel()
        let backup = BackupDocument(
            exportedAt: ApprovalHarness.t0, appVersion: "0.3.0",
            approvalChannels: [
                .init(slug: "mac", kind: "mac", name: "This Mac"),
                .init(slug: "home-alerts", kind: "slack", name: "Renamed", config: ["channel_id": "C0OTHER"]),
                .init(slug: "family", kind: "discord", name: "Family", enabled: false),
            ]
        )
        #expect(try await harness.runtime.restoreApprovalChannels(from: backup) == 3)
        let channels = try await harness.runtime.approvalChannels()
        #expect(channels.map(\.slug) == ["mac", "family", "home-alerts"])
        #expect(channels.first { $0.slug == "home-alerts" }?.id == existing.id)
        #expect(channels.first { $0.slug == "home-alerts" }?.name == "Renamed")
        var older = backup
        older.formatVersion = 3
        #expect(try await harness.runtime.restoreApprovalChannels(from: older) == nil)
        await harness.runtime.stop()
    }

    @Test("readiness: off, a missing credential, a missing public URL, ready")
    func readiness() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        var channel = try await harness.saveSlackChannel()
        #expect(await harness.runtime.approvalChannelReadiness(channel) == .needsCredential(field: "bot_token"))
        let secrets = try #require(await harness.runtime.secretStore)
        try await secrets.setSecret("xoxb-invented", named: "slack_approvals")
        try await secrets.setSecret("invented", named: "slack_approvals_signing")
        #expect(await harness.runtime.approvalChannelReadiness(channel) == .needsPublicURL)
        try await harness.runtime.setApprovalsPublicURL("https://mac.tail0000.ts.net")
        #expect(await harness.runtime.approvalChannelReadiness(channel) == .ready)
        channel.enabled = false
        #expect(await harness.runtime.approvalChannelReadiness(channel) == .off)
        await harness.runtime.stop()
    }

    @Test("runtime_status over MCP carries waiting_runs and the approvals counts, numbers and kinds only")
    func mcpStatus() async throws {
        let harness = ApprovalHarness()
        await harness.start()
        let flow = try await harness.save(ApprovalHarness.flow())
        let id = try await harness.run(flow)
        try await harness.wait(for: id, .waiting)
        let report = try #require(await JSONValue.encoding(RuntimeStatusReport(harness.runtime.status)))
        #expect(report["waiting_runs"] == 1)
        #expect(report["approvals"]?["pending"] == 1)
        #expect(report["approvals"]?["listener"] == "off")
        #expect(report["approvals"]?["channels"] == [["kind": "mac", "enabled": true]])
        let lines = await harness.runtime.status.consoleLines
        #expect(lines.contains("approvals pending=1 waiting_runs=1 listener=off"))
        await harness.runtime.stop()
    }
}
