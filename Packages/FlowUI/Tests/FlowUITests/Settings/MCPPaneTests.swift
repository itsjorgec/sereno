// MCPPaneTests — Settings › MCP (D-139, ADR 0039 §6): the Access form, the status and activity lines, the four
// Touch ID gates (ADR 0038 note 2026-11-17), the URL and JSON copies, and the pane's place in Settings. The runtime
// runs on an in-memory
// database and an in-memory token store, so nothing reaches the Keychain.

import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

struct MCPFormTests {
    @Test func defaultsToOffOn8643() {
        let form = MCPForm()
        #expect(!form.enabled)
        #expect(form.portText == "8643")
        #expect(form.port == 8643)
        #expect(form.portMessage == nil)
        #expect(form.isValid)
    }

    @Test(arguments: ["", " ", "abc", "0", "-1", "65536", "86 43"])
    func invalidPorts(_ text: String) {
        var form = MCPForm()
        form.portText = text
        #expect(form.port == nil)
        #expect(form.portMessage == "Port must be a whole number from 1 to 65535.")
        #expect(!form.isValid)
        #expect(form.configuration(over: MCPServerConfiguration()) == nil)
    }

    @Test(arguments: [("1", UInt16(1)), ("8643", 8643), (" 9000 ", 9000), ("65535", 65535)])
    func validPorts(_ text: String, _ port: UInt16) {
        var form = MCPForm()
        form.portText = text
        #expect(form.port == port)
        #expect(form.portMessage == nil)
    }

    @Test("configuration(over:) sets enabled and port only, keeping the request limits")
    func configurationKeepsLimits() throws {
        var base = MCPServerConfiguration()
        base.maxConnections = 3
        var form = MCPForm(base)
        form.enabled = true
        form.portText = "9100"
        let result = try #require(form.configuration(over: base))
        #expect(result.enabled)
        #expect(result.port == 9100)
        #expect(result.maxConnections == 3)
    }

    @Test func statusLines() {
        #expect(MCPForm.statusText(.off) == "Off")
        #expect(MCPForm.statusText(.listening(port: 8643)) == "Listening on 127.0.0.1:8643")
        #expect(MCPForm.statusText(.failed("the port is in use")) == "Failed: the port is in use")
    }

    @Test func activityLines() throws {
        #expect(MCPForm.activityText(MCPStatus()) == "No calls yet")
        let utc = try #require(TimeZone(identifier: "UTC"))
        let locale = Locale(identifier: "en_US_POSIX")
        let one = MCPStatus(state: .off, calls: 1, lastTool: "list_devices", lastCallAt: UITest.t0)
        let line = MCPForm.activityText(one, timeZone: utc, locale: locale)
        #expect(line.hasPrefix("1 call since launch · last list_devices at "))
        #expect(line.contains("12:00"))
        let many = MCPStatus(state: .listening(port: 8643), calls: 12, lastTool: "get_flow", lastCallAt: UITest.t0)
        #expect(MCPForm.activityText(many, timeZone: utc, locale: locale)
            .hasPrefix("12 calls since launch · last get_flow at "))
    }
}

struct MCPPaneLinkTests {
    @Test func deepLinks() {
        #expect(SettingsPane(deepLink: "mcp") == .mcp)
        #expect(SettingsPane(deepLink: "MCP") == .mcp)
        #expect(SettingsPane(deepLink: "mcp-server") == .mcp)
        #expect(SettingsPane(deepLink: "claude") == .mcp, "kept as an alias")
        #expect(SettingsPane(deepLink: "Claude") == .mcp)
        #expect(SettingsPane(deepLink: "claude-access") == .mcp)
        #expect(SettingsPane.resolve(link: "mcp", current: .general) == .mcp)
    }

    /// D-146 puts Approval channels between Webhook server and MCP; D-163 puts Commands before MCP.
    @Test func comesAfterWebhookApprovalChannelsAndCommands() throws {
        let all = SettingsPane.allCases
        let webhook = try #require(all.firstIndex(of: .webhook))
        #expect(all[webhook + 1] == .approvals)
        #expect(all[webhook + 2] == .commands)
        #expect(all[webhook + 3] == .mcp)
        #expect(SettingsPane.mcp.title == "MCP")
        #expect(SettingsPane.mcp.symbol == "sparkles")
    }

    @Test("no sentence of the pane names a client as the thing being allowed")
    func clientGenericWords() {
        #expect(MCPPane.firstRunText == "Once you allow it, an assistant on this Mac (Claude Code, Cursor, or any MCP "
            + "client) can read your devices, Flows, runs and data and add Flows that start disabled; what it does "
            + "with what it reads is your choice.")
        #expect(MCPPane.connectNote
            == "Your MCP client stores this token in its own config file. Rotate it to revoke access.")
        #expect(MCPPane.rotateText
            == "Your MCP client stops connecting until you give it the new token. This cannot be undone.")
    }
}

@Suite("Settings › MCP gates")
@MainActor
struct MCPPaneGateTests {
    /// Records what the model writes to the pasteboard.
    final class Pasteboard {
        var strings: [String] = []
    }

    struct Harness {
        let runtime: AppRuntime
        let host: StubHostServices
        let pasteboard: Pasteboard
        let settings: SettingsModel
    }

    /// A started runtime with an in-memory token store; the form gets a high port so turning access on never takes
    /// 8643 (a port that cannot be bound shows as `.failed`, which these tests do not depend on).
    func make() async -> Harness {
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(
                webhook: WebhookServerConfiguration(port: 0),
                mcp: MCPServerConfiguration(port: 0),
                mcpTokens: { _ in InMemoryMCPTokenStore() }
            ),
            backends: [SimulatedBackend(id: "homekit", devices: [])],
            clock: ManualClock(now: UITest.t0),
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
        await runtime.start()
        let host = StubHostServices()
        let pasteboard = Pasteboard()
        let settings = SettingsModel(
            runtime: runtime,
            confirmSensitive: { await host.confirmSensitiveAction(reason: $0) },
            pasteboard: { pasteboard.strings.append($0) }
        )
        await settings.loadMCP()
        settings.mcp.portText = String(UInt16.random(in: 50000 ... 60000))
        return Harness(runtime: runtime, host: host, pasteboard: pasteboard, settings: settings)
    }

    @Test("turning access on asks once with mcpEnable; a refusal reconfigures nothing and puts the switch back")
    func enableAsks() async {
        let made = await make()
        made.host.answer = false
        made.settings.mcp.enabled = true
        await made.settings.applyMCP()
        #expect(made.host.reasons == [SensitiveReason.mcpEnable])
        #expect(!made.settings.mcp.enabled)
        #expect(!made.settings.mcpBase.enabled)
        #expect(made.settings.mcpNote == nil)
        #expect(await !made.runtime.loadMCPConfiguration().enabled, "nothing was stored")

        made.host.answer = true
        made.settings.mcp.enabled = true
        await made.settings.applyMCP()
        #expect(made.host.reasons.count == 2)
        #expect(made.settings.mcpBase.enabled)
        #expect(made.settings.mcpNote == "Applied.")
        #expect(await made.runtime.loadMCPConfiguration().enabled)

        made.settings.mcp.portText = String(UInt16.random(in: 60001 ... 61000))
        await made.settings.applyMCP()
        #expect(made.host.reasons.count == 2, "a port change while on does not ask again")
        await made.runtime.stop()
    }

    @Test("turning access off never asks, also with an invalid port")
    func disableNeverAsks() async {
        let made = await make()
        made.host.answer = true
        made.settings.mcp.enabled = true
        await made.settings.applyMCP()
        #expect(made.host.reasons.count == 1)

        made.host.answer = false
        made.settings.mcp.enabled = false
        made.settings.mcp.portText = "nope"
        await made.settings.applyMCP()
        #expect(made.host.reasons.count == 1)
        #expect(!made.settings.mcpBase.enabled)
        #expect(await !made.runtime.loadMCPConfiguration().enabled)
        #expect(await made.runtime.status.mcp.state == .off)
        await made.runtime.stop()
    }

    @Test("Reveal asks with mcpReveal; a refusal keeps it masked; the token clears when the pane disappears")
    func revealAsks() async throws {
        let made = await make()
        made.host.answer = false
        await made.settings.revealMCPToken()
        #expect(made.host.reasons == [SensitiveReason.mcpReveal])
        #expect(made.settings.mcpRevealedToken == nil)

        made.host.answer = true
        await made.settings.revealMCPToken()
        let token = try await made.runtime.mcpToken()
        #expect(made.settings.mcpRevealedToken == token)
        #expect(made.host.reasons == [SensitiveReason.mcpReveal, SensitiveReason.mcpReveal])

        made.settings.hideMCPToken()
        #expect(made.settings.mcpRevealedToken == nil)
        await made.settings.revealMCPToken()
        made.settings.mcpPaneDisappeared()
        #expect(made.settings.mcpRevealedToken == nil)
        await made.runtime.stop()
    }

    @Test("Copy for Claude Code asks with mcpCopy; a refusal leaves the pasteboard alone; the line is mcpConnectLine")
    func copyAsks() async throws {
        let made = await make()
        made.host.answer = false
        await made.settings.copyMCPConnectLine()
        #expect(made.host.reasons == [SensitiveReason.mcpCopy])
        #expect(made.pasteboard.strings.isEmpty)
        #expect(!made.settings.mcpCopyConfirmation.isCopied)

        made.host.answer = true
        await made.settings.copyMCPConnectLine()
        let token = try await made.runtime.mcpToken()
        let expected = AppRuntime.mcpConnectLine(port: made.settings.mcpBase.port, token: token)
        #expect(made.pasteboard.strings == [expected])
        #expect(expected.hasPrefix("claude mcp add --transport http sereno http://127.0.0.1:"))
        #expect(made.settings.mcpCopyConfirmation.isCopied)
        #expect(made.settings.mcpRevealedToken == nil, "copying does not reveal")
        #expect(!made.settings.mcpJSONCopyConfirmation.isCopied)
        await made.runtime.stop()
    }

    @Test("Copy JSON for other clients asks with mcpCopy; a refusal copies nothing; the text is mcpConnectJSON")
    func copyJSONAsks() async throws {
        let made = await make()
        made.host.answer = false
        await made.settings.copyMCPConnectJSON()
        #expect(made.host.reasons == [SensitiveReason.mcpCopy])
        #expect(made.pasteboard.strings.isEmpty)
        #expect(!made.settings.mcpJSONCopyConfirmation.isCopied)

        made.host.answer = true
        await made.settings.copyMCPConnectJSON()
        let token = try await made.runtime.mcpToken()
        let expected = AppRuntime.mcpConnectJSON(port: made.settings.mcpBase.port, token: token)
        #expect(made.pasteboard.strings == [expected])
        #expect(expected.contains("\"mcpServers\""))
        #expect(made.settings.mcpJSONCopyConfirmation.isCopied)
        #expect(!made.settings.mcpCopyConfirmation.isCopied, "each button confirms itself")
        #expect(made.settings.mcpRevealedToken == nil, "copying does not reveal")
        await made.runtime.stop()
    }

    @Test("Copy beside the URL never asks and copies the applied port's endpoint, no token")
    func copyURLNeverAsks() async {
        let made = await make()
        made.host.answer = false
        made.settings.copyMCPURL()
        #expect(made.host.reasons.isEmpty)
        let expected = "http://127.0.0.1:\(made.settings.mcpBase.port)/mcp"
        #expect(made.settings.mcpURL == expected)
        #expect(made.pasteboard.strings == [expected])
        await made.runtime.stop()
    }

    @Test("Rotate shows the red confirm before Touch ID; a refusal keeps the token; success shows the new one")
    func rotateAsksAfterConfirm() async throws {
        let made = await make()
        let before = try await made.runtime.mcpToken()

        await made.settings.rotateMCPToken()
        #expect(made.host.reasons.isEmpty, "no rotation without the confirm")

        made.settings.requestMCPRotate()
        #expect(made.settings.mcpRotatePending)
        #expect(made.host.reasons.isEmpty, "the confirm comes first")
        made.settings.cancelMCPRotate()
        await made.settings.rotateMCPToken()
        #expect(made.host.reasons.isEmpty, "Cancel rotates nothing")

        made.host.answer = false
        made.settings.requestMCPRotate()
        await made.settings.rotateMCPToken()
        #expect(made.host.reasons == [SensitiveReason.mcpRotate])
        #expect(!made.settings.mcpRotatePending)
        #expect(made.settings.mcpRevealedToken == nil)
        #expect(try await made.runtime.mcpToken() == before)

        made.host.answer = true
        made.settings.requestMCPRotate()
        await made.settings.rotateMCPToken()
        let after = try await made.runtime.mcpToken()
        #expect(after != before)
        #expect(made.settings.mcpRevealedToken == after, "the new token shows revealed")
        #expect(made.host.reasons == [SensitiveReason.mcpRotate, SensitiveReason.mcpRotate])
        await made.runtime.stop()
    }

    @Test func reasonsAreTheADRWords() {
        #expect(SensitiveReason.mcpEnable == "allow MCP clients on this Mac")
        #expect(SensitiveReason.mcpReveal == "show the MCP token")
        #expect(SensitiveReason.mcpCopy == "copy the MCP token into a connect line")
        #expect(SensitiveReason.mcpRotate == "rotate the MCP token")
    }
}
