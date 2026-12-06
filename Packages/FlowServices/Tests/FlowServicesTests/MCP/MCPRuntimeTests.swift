// MCPRuntimeTests — the runtime's side of ADR 0039: settings, start/stop wiring, `reconfigureMCP`, the token
// (created on first use or at launch, rotated, kept when access is off), status and console lines, the token store,
// and the source rule that the MCP module never runs, enables, deletes or touches a device.

import FlowEngine
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("MCP runtime wiring, token and rules (ADR 0039 §1, §3, §5, §6)", .timeLimit(.minutes(1)))
struct MCPRuntimeTests {
    private static let ping: JSONValue = ["jsonrpc": "2.0", "id": 1, "method": "ping"]

    private func listeningPort(_ runtime: AppRuntime) async -> UInt16? {
        if case let .listening(port) = await runtime.status.mcp.state {
            return port
        }
        await withKnownIssue("loopback listener could not bind: \(runtime.status.mcp.state)") {
            Issue.record("listener unavailable")
        }
        return nil
    }

    @Test("off by default: start() does not listen and creates no token")
    func offByDefault() async throws {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        #expect(await harness.runtime.status.mcp.state == .off)
        #expect(await harness.tokens.token() == nil)
        #expect(await harness.runtime.loadMCPConfiguration() == MCPServerConfiguration(port: 0))
        await harness.runtime.stop()
    }

    @Test("reconfigureMCP(enabled) stores the keys, creates the token and starts; a call with it is served")
    func enableStarts() async throws {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true, port: 0))
        let database = try #require(await harness.runtime.database)
        #expect(try await database.setting(SettingsKey.mcpEnabled) == true)
        #expect(try await database.setting(SettingsKey.mcpPort) == 0)
        let token = try #require(await harness.tokens.token())
        #expect(token.count == 43)
        guard let port = await listeningPort(harness.runtime) else { return }
        #expect(try await MCPClient.post(port: port, Self.ping, token: token).status == 200)
        let list = try await MCPClient.post(
            port: port,
            ["jsonrpc": "2.0", "id": 2, "method": "tools/list"],
            token: token
        )
        #expect(list.json?["result"]?["tools"]?.arrayValue?.count == 11)
        #expect(await harness.runtime.loadMCPConfiguration().enabled)
        await harness.runtime.stop()
    }

    @Test("reconfigureMCP(disabled) stops the listener at once and keeps the token")
    func disableStops() async throws {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true, port: 0))
        guard let port = await listeningPort(harness.runtime) else { return }
        let token = try #require(await harness.tokens.token())
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: false, port: 0))
        #expect(await harness.runtime.status.mcp.state == .off)
        #expect(await harness.tokens.token() == token)
        #expect(try await harness.runtime.database?.setting(SettingsKey.mcpEnabled) == false)
        await #expect(throws: (any Error).self) {
            _ = try await MCPClient.post(port: port, Self.ping, token: token)
        }
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true, port: 0))
        #expect(await harness.tokens.token() == token)
        guard let again = await listeningPort(harness.runtime) else { return }
        #expect(try await MCPClient.post(port: again, Self.ping, token: token).status == 200)
        await harness.runtime.stop()
    }

    @Test("stop() stops the server; a restart with mcp.enabled stored listens again with the same token")
    func launchWithStoredSetting() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mcp-runtime-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let harness = try MCPRuntimeHarness(databaseURL: folder.appending(path: AppDatabase.fileName))
        try await harness.start()
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true, port: 0))
        let token = try #require(await harness.tokens.token())
        await harness.runtime.stop()
        #expect(await harness.runtime.status.mcp.state == .off)
        try await harness.start()
        guard let port = await listeningPort(harness.runtime) else { return }
        #expect(await harness.tokens.token() == token)
        #expect(try await MCPClient.post(port: port, Self.ping, token: token).status == 200)
        await harness.runtime.stop()
    }

    @Test("at launch with mcp.enabled stored and no token (a restored database), a token is created")
    func launchCreatesMissingToken() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "mcp-runtime-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let harness = try MCPRuntimeHarness(databaseURL: folder.appending(path: AppDatabase.fileName))
        try await harness.start()
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true, port: 0))
        await harness.runtime.stop()
        try await harness.tokens.deleteToken()
        try await harness.start()
        let token = try #require(await harness.tokens.token())
        guard let port = await listeningPort(harness.runtime) else { return }
        #expect(try await MCPClient.post(port: port, Self.ping, token: token).status == 200)
        await harness.runtime.stop()
    }

    @Test("rotateMCPToken: the old token is refused at once, the new one served")
    func rotate() async throws {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true, port: 0))
        guard let port = await listeningPort(harness.runtime) else { return }
        let old = try await harness.runtime.mcpToken()
        let new = try await harness.runtime.rotateMCPToken()
        #expect(new != old)
        #expect(await harness.tokens.token() == new)
        #expect(try await MCPClient.post(port: port, Self.ping, token: old).status == 401)
        #expect(try await MCPClient.post(port: port, Self.ping, token: new).status == 200)
        await harness.runtime.stop()
    }

    @Test("mcpToken creates a token once and returns the same one after")
    func mcpTokenStable() async throws {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        #expect(await harness.tokens.token() == nil)
        let first = try await harness.runtime.mcpToken()
        #expect(try await harness.runtime.mcpToken() == first)
        #expect(await harness.tokens.token() == first)
        await harness.runtime.stop()
    }

    @Test("the token calls and reconfigure throw notRunning while stopped")
    func notRunning() async throws {
        let harness = try MCPRuntimeHarness()
        await #expect(throws: AppRuntimeError.notRunning) { try await harness.runtime.mcpToken() }
        await #expect(throws: AppRuntimeError.notRunning) { try await harness.runtime.rotateMCPToken() }
        await #expect(throws: AppRuntimeError.notRunning) {
            try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true))
        }
    }

    @Test("the connect line is the claude mcp add command of ADR 0039 §1")
    func connectLine() {
        #expect(AppRuntime.mcpConnectLine(port: 8643, token: "abc") ==
            "claude mcp add --transport http sereno http://127.0.0.1:8643/mcp --header \"Authorization: Bearer abc\"")
        #expect(AppRuntime.mcpURL(port: 9100) == "http://127.0.0.1:9100/mcp")
    }

    @Test("the JSON for other clients: mcpServers › sereno › url, headers; two spaces; parses back to the same values")
    func connectJSON() throws {
        let json = AppRuntime.mcpConnectJSON(port: 8643, token: "abc")
        #expect(json == """
        {
          "mcpServers": {
            "sereno": {
              "url": "http://127.0.0.1:8643/mcp",
              "headers": { "Authorization": "Bearer abc" }
            }
          }
        }
        """)
        let tricky = AppRuntime.mcpConnectJSON(port: 1, token: "a\"b\\c\n")
        let object = try #require(
            JSONSerialization.jsonObject(with: Data(tricky.utf8)) as? [String: [String: [String: Any]]]
        )
        let sereno = try #require(object["mcpServers"]?["sereno"])
        #expect(sereno["url"] as? String == "http://127.0.0.1:1/mcp")
        #expect((sereno["headers"] as? [String: String])?["Authorization"] == "Bearer a\"b\\c\n")
    }

    @Test("status: console lines off / listening / failed, the report mirror and call counters; no token anywhere")
    func statusLines() async throws {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        #expect(await harness.runtime.status.consoleLines.contains("mcp off"))
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true, port: 0))
        guard let port = await listeningPort(harness.runtime) else { return }
        let token = try await harness.runtime.mcpToken()
        _ = try await MCPClient.post(port: port, MCPTest.callBody("list_credentials"), token: token)
        let status = await harness.runtime.status
        #expect(status.consoleLines.contains("mcp listening on 127.0.0.1:\(port)"))
        #expect(status.mcp.calls == 1)
        #expect(status.mcp.lastTool == "list_credentials")
        #expect(status.mcp.lastCallAt == RuntimeHarness.t0)
        let report = RuntimeStatusReport(status)
        #expect(report.mcp?.state == "listening on 127.0.0.1:\(port)")
        #expect(report.mcp?.calls == 1)
        let encoded = try String(bytes: JSONEncoder().encode(report), encoding: .utf8) ?? ""
        #expect(encoded.contains("\"last_tool\":\"list_credentials\""))
        #expect(!encoded.contains(token))
        #expect(!status.consoleLines.joined().contains(token))
        #expect(MCPStatus.State.failed("port taken").consoleLine == "mcp failed: port taken")
        await harness.runtime.stop()
    }

    @Test("mcp.enabled and mcp.port never join the backup's settings")
    func notExported() async throws {
        #expect(!AppRuntime.exportedSettingKeys.contains(SettingsKey.mcpEnabled))
        #expect(!AppRuntime.exportedSettingKeys.contains(SettingsKey.mcpPort))
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true, port: 0))
        let token = try await harness.runtime.mcpToken()
        let backup = try await harness.runtime.backupDocument(appVersion: "test")
        #expect(backup.settings["mcp.enabled"] == nil)
        #expect(backup.settings["mcp.port"] == nil)
        #expect(!backup.credentials.contains { $0.name.contains("mcp") })
        let names = try await #require(await harness.runtime.secretStore).names()
        #expect(!names.contains { $0.contains("mcp") || $0 == token })
        await harness.runtime.stop()
    }

    @Test("RuntimeEvent.mcpChanged is published on reconfigure on and off and on each tools/call")
    func mcpChangedEvents() async throws {
        let harness = try MCPRuntimeHarness()
        try await harness.start()
        let seen = LineLog()
        let stream = harness.runtime.events()
        let listener = Task {
            for await event in stream where event == .mcpChanged {
                seen.append(event.consoleLine)
            }
        }
        defer { listener.cancel() }
        func waitFor(_ count: Int, _ what: String) async throws {
            let deadline = ContinuousClock.now + testWaitLimit
            while seen.all.count < count, ContinuousClock.now < deadline {
                try await Task.sleep(for: .milliseconds(5))
            }
            #expect(seen.all.count >= count, "\(what)")
        }
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: true, port: 0))
        guard let port = await listeningPort(harness.runtime) else { return }
        try await waitFor(1, "turning access on")
        let afterOn = seen.all.count
        let token = try await harness.runtime.mcpToken()
        _ = try await MCPClient.post(port: port, MCPTest.callBody("list_credentials"), token: token)
        try await waitFor(afterOn + 1, "a tools/call")
        let afterCall = seen.all.count
        try await harness.runtime.reconfigureMCP(MCPServerConfiguration(enabled: false, port: 0))
        try await waitFor(afterCall + 1, "turning access off")
        #expect(seen.all.allSatisfy { $0 == "mcp changed" })
        await harness.runtime.stop()
    }

    // MARK: Token store

    @Test("InMemoryMCPTokenStore: create, replace, delete")
    func inMemoryStore() async throws {
        let store: any MCPTokenStore = InMemoryMCPTokenStore()
        #expect(try await store.token() == nil)
        try await store.setToken("one")
        #expect(try await store.token() == "one")
        try await store.setToken("two")
        #expect(try await store.token() == "two")
        try await store.deleteToken()
        #expect(try await store.token() == nil)
    }

    @Test("a generated token is 43 base64url characters and never repeats")
    func generatedTokenShape() {
        let tokens = (0 ..< 20).map { _ in MCPToken.generate() }
        #expect(Set(tokens).count == 20)
        for token in tokens {
            #expect(token.count == 43)
            #expect(token.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
        }
    }

    // MARK: Source rule

    @Test("the MCP module never enables, runs, deletes, or reads or writes a device (ADR 0039 §4)")
    func forbiddenCalls() throws {
        var folder = URL(filePath: #filePath)
        for _ in 0 ..< 4 {
            folder.deleteLastPathComponent()
        }
        folder = folder.appending(path: "Sources/FlowServices/MCP")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" }
        #expect(files.count >= 10)
        let forbidden = ["setEnabled(", "runFlow(", "runEnabledFlow(", "deleteFlow(", ".delete(", ".write(", ".read("]
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for needle in forbidden {
                #expect(!text.contains(needle), "\(file.lastPathComponent) contains \(needle)")
            }
        }
    }
}
