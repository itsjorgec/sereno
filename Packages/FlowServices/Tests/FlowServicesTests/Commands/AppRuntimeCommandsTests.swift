// AppRuntimeCommandsTests — the runtime's CommandsService, a Flow running a command end to end, diagnostics counts
// and the MCP `list_commands` tool (ADR 0042 §3, §6, §7, §10).

import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Testing

/// An `AppRuntime` with no device backend, a fake scripts folder and in-memory approvals.
struct CommandRuntimeHarness {
    let runtime: AppRuntime
    let host: FakeCommandHost
    let store: InMemoryCommandApprovalStore
    let keys: InMemoryCommandApprovalKeyStore
    let clock = ManualClock(now: RuntimeHarness.t0)

    init(
        _ files: [ScriptFile] = [FakeCommandHost.hello, FakeCommandHost.speedtest],
        response: @escaping FakeCommandHost.Response = FakeCommandHost.succeed(),
        realStore: Bool = true
    ) {
        let host = FakeCommandHost(files, response: response)
        let store = InMemoryCommandApprovalStore()
        let keys = InMemoryCommandApprovalKeyStore()
        self.host = host
        self.store = store
        self.keys = keys
        let tokens = InMemoryMCPTokenStore()
        let approvals: @Sendable (AppDatabase) -> any CommandApprovalStore = if realStore {
            { _ in store }
        } else {
            { _ in UnavailableCommandApprovalStore() }
        }
        runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(
                webhook: WebhookServerConfiguration(port: 0), mcp: .init(port: 0), mcpTokens: { _ in tokens }
            ),
            backends: [],
            clock: clock,
            notificationChannels: [],
            secrets: { _ in InMemorySecretStore() },
            commandHost: host,
            commandApprovals: approvals,
            commandApprovalKeys: keys
        )
    }

    func call(_ tool: String, _ arguments: JSONValue = [:]) async -> JSONValue {
        let mcp = MCPProtocol(tools: MCPTools.all(runtime: runtime), serverVersion: "test")
        let result = await mcp.handle(method: "tools/call", params: ["name": .string(tool), "arguments": arguments])
        guard case let .success(value) = result else {
            Issue.record("tools/call \(tool) failed: \(result)")
            return .null
        }
        return value
    }
}

@Suite("AppRuntime commands (ADR 0042 §3, §7, §10)", .timeLimit(.minutes(1)))
struct AppRuntimeCommandsTests {
    @Test("catalog, approve (posts commandsChanged), test run, revoke, content")
    func serviceRoundTrip() async throws {
        let harness = CommandRuntimeHarness()
        await harness.runtime.start()
        let events = harness.runtime.events()
        let catalog = await harness.runtime.commandCatalog()
        #expect(catalog.available)
        #expect(catalog.commands.map(\.slug) == ["hello", "ookla_speedtest"])
        #expect(catalog.status(of: "hello") == .needsApproval)

        let refused = await harness.runtime.testRunCommand(slug: "hello", params: [:])
        #expect(refused.error?.code == "command_not_approved")

        let sha = try #require(FakeCommandHost.hello.sha256)
        let outcome = try await harness.runtime.approveCommand(slug: "hello", sha256: sha)
        guard case let .approved(row) = outcome else {
            Issue.record("expected approved, got \(outcome)")
            return
        }
        #expect(row.status == .ready)
        var iterator = events.makeAsyncIterator()
        var sawChange = false
        while let event = await iterator.next() {
            if case .commandsChanged = event {
                sawChange = true
                break
            }
        }
        #expect(sawChange)

        let run = await harness.runtime.testRunCommand(slug: "hello", params: ["unused": "x"])
        #expect(run.error == nil)
        #expect(run.event?["output"] == ["ok": true])
        #expect(run.arguments.isEmpty)
        #expect(await harness.runtime.approvedCommandContent(slug: "hello") == FakeCommandHost.hello.contents)

        let speed = try await harness.runtime.approveCommand(
            slug: "ookla_speedtest", sha256: #require(FakeCommandHost.speedtest.sha256)
        )
        guard case .approved = speed else {
            Issue.record("expected approved")
            return
        }
        let withParam = await harness.runtime.testRunCommand(slug: "ookla_speedtest", params: ["server_id": 7])
        #expect(withParam.arguments == ["--server-id=7"])

        try await harness.runtime.revokeCommandApproval(slug: "hello")
        #expect(await harness.runtime.commandCatalog().status(of: "hello") == .needsApproval)
        #expect(await harness.runtime.approvedCommandContent(slug: "hello") == nil)

        await harness.runtime.revealCommand(slug: "hello")
        #expect(await harness.host.revealed == ["hello"])
        await harness.runtime.stop()
        // Stopped: the store is detached, so nothing reads approved.
        #expect(await harness.runtime.commandCatalog().status(of: "ookla_speedtest") == .needsApproval)
    }

    @Test("without the host's store the runtime fails closed: nothing approves, nothing runs")
    func failsClosedByDefault() async throws {
        let harness = CommandRuntimeHarness(realStore: false)
        await harness.runtime.start()
        await #expect(throws: CommandApprovalStoreError.unavailable) {
            _ = try await harness.runtime.approveCommand(
                slug: "hello", sha256: #require(FakeCommandHost.hello.sha256)
            )
        }
        #expect(await harness.keys.approvalKey() == nil)
        #expect(await harness.runtime.testRunCommand(slug: "hello", params: [:]).error?.code == "command_not_approved")
        #expect(await harness.host.requests.isEmpty)
        await harness.runtime.stop()
    }

    @Test("a Flow's Run Command step runs through the runtime's executor and records the event")
    func flowRun() async throws {
        let harness = CommandRuntimeHarness()
        await harness.runtime.start()
        _ = try await harness.runtime.approveCommand(slug: "hello", sha256: #require(FakeCommandHost.hello.sha256))
        let flow = Flow(slug: "hello_flow", name: "Hello", enabled: false, actions: [
            Action(
                slug: "every_hour",
                type: .schedule,
                name: "Every hour",
                config: ["mode": "cron", "expression": "0 * * * *"]
            ),
            Action(slug: "say", type: .runCommand, name: "Say", config: ["command": "hello"]),
        ], edges: [Edge(from: "every_hour", to: "say")])
        let repository = try #require(await harness.runtime.flowRepository)
        let saved = try await repository.save(flow, at: RuntimeHarness.t0)
        await harness.runtime.apply(flow: saved)
        let runID = try await harness.runtime.runFlow(flowID: saved.id)
        let runs = try #require(await harness.runtime.runRepository)
        await eventually("the run finishes") {
            await ((try? runs.run(id: runID))??.status).map { $0 != .running } ?? false
        }
        let executions = try await runs.executions(of: runID)
        let step = try #require(executions.first { $0.actionSlug == "say" })
        #expect(step.error == nil)
        #expect(step.output?["command"] == "hello")
        #expect(step.output?["output"] == ["ok": true])
        await harness.runtime.stop()
    }

    @Test("diagnostics carry counts only: never a slug, a header or a hash")
    func diagnosticsCounts() async throws {
        let harness = CommandRuntimeHarness()
        await harness.runtime.start()
        _ = try await harness.runtime.approveCommand(slug: "hello", sha256: #require(FakeCommandHost.hello.sha256))
        _ = await harness.runtime.testRunCommand(slug: "hello", params: [:])
        // Refused before running (not approved): not counted as a run.
        _ = await harness.runtime.testRunCommand(slug: "ookla_speedtest", params: [:])
        let commands = await harness.runtime.commandsSection()
        #expect(commands == DiagnosticsReport.CommandsSummary(
            available: true, commands: 2, ready: 1, needingApproval: 1, runs24h: 1, failures24h: 0
        ))
        let section = try #require(String(bytes: JSONEncoder().encode(commands), encoding: .utf8))
        #expect(!section.contains("hello"))
        #expect(!section.contains("ookla"))
        await harness.runtime.stop()
    }

    // MARK: MCP

    @Test("list_commands: names, titles, params and status; never content, hash or path")
    func listCommands() async throws {
        let invalid = FakeCommandHost.script("broken", "#!/bin/zsh\n# sereno: name = Broken\n# sereno: timout = 5\n")
        let other = ScriptFile(name: "speedtest.sh", kind: .regular, ownerExecutable: true, size: 10)
        let harness = CommandRuntimeHarness([FakeCommandHost.hello, FakeCommandHost.speedtest, invalid, other])
        await harness.runtime.start()
        _ = try await harness.runtime.approveCommand(slug: "hello", sha256: #require(FakeCommandHost.hello.sha256))
        let answer = await harness.call("list_commands")
        #expect(answer["isError"] == false)
        let structured = try #require(answer["structuredContent"])
        #expect(structured["available"] == true)
        let commands = try #require(structured["commands"]?.arrayValue)
        #expect(commands.compactMap { $0["name"]?.stringValue } == ["broken", "hello", "ookla_speedtest"])
        #expect(commands[0]["status"] == "invalid")
        #expect(commands[0]["issue_line"] == 3)
        #expect(commands[0]["title"] == .null)
        #expect(commands[1] == [
            "name": "hello", "title": "Hello", "description": "Prints the time as JSON", "output": "json",
            "timeout_seconds": 120, "params": [], "status": "ready", "issue_line": .null,
        ])
        #expect(commands[2]["status"] == "needs_approval")
        #expect(commands[2]["params"] == [[
            "id": "server_id", "type": "integer", "required": false, "default": .null, "min": 1, "max": .null,
            "pattern": .null, "enum": .null, "flag": "--server-id=", "help": "An Ookla server number.",
        ]])
        let text = answer.description
        #expect(!text.contains(FakeCommandHost.hello.sha256 ?? "-"))
        #expect(!text.contains("/bin/date"))
        #expect(!text.contains("Application Scripts"))
        await harness.runtime.stop()
    }

    @Test("validate_flow and create_or_update_flow check Run Command steps against the live catalog (warnings)")
    func mcpValidatesAgainstCatalog() async throws {
        let harness = CommandRuntimeHarness()
        await harness.runtime.start()
        let document: JSONValue = [
            "format": "sereno.flow",
            "format_version": 1,
            "flow": ["slug": "nightly", "name": "Nightly"],
            "actions": [
                [
                    "slug": "start", "type": "webhook", "name": "Start", "config": ["path": "nightly"],
                    "position": ["x": 0, "y": 0],
                ],
                [
                    "slug": "greet", "type": "run_command", "name": "Greet", "config": ["command": "hello"],
                    "position": ["x": 240, "y": 0],
                ],
                [
                    "slug": "backup", "type": "run_command", "name": "Backup", "config": ["command": "backup_nas"],
                    "position": ["x": 480, "y": 0],
                ],
            ],
            "edges": [["from": "start", "to": "greet"], ["from": "greet", "to": "backup"]],
        ]
        let checked = try #require(await harness.call("validate_flow", ["document": document])["structuredContent"])
        #expect(checked["ok"] == true)
        let messages = (checked["issues"]?.arrayValue ?? []).compactMap { issue -> String? in
            issue["severity"] == "warning" ? issue["message"]?.stringValue : nil
        }
        #expect(messages.contains { $0.hasPrefix(FlowCommands.notReadyCode + ": Action \"greet\"") })
        #expect(messages.contains { $0.hasPrefix(FlowCommands.unknownCode + ": Action \"backup\"") })

        let saved = await harness.call("create_or_update_flow", ["document": document, "device_map": [:]])
        #expect(saved["isError"] == false)
        let warnings = (saved["structuredContent"]?["warnings"]?.arrayValue ?? []).compactMap(\.stringValue)
        #expect(warnings.contains { $0.hasPrefix(FlowCommands.unknownCode + ": ") })
        #expect(saved["structuredContent"]?["enabled"] == false)
        await harness.runtime.stop()
    }

    @Test("no MCP tool source reaches a command call that changes state or runs a script")
    func mcpNeverApproves() throws {
        let folder = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/FlowServices/MCP")
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        #expect(files.count > 5)
        for file in files where file.pathExtension == "swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            for forbidden in [
                "approveCommand", "revokeCommandApproval", "testRunCommand", "revealCommand", "openScriptsFolder",
                "approvedCommandContent", ".invoke(", "commandHost",
            ] {
                #expect(!source.contains(forbidden), "\(file.lastPathComponent) mentions \(forbidden)")
            }
        }
    }

    @Test("Test this action: a Run Command step is not raced against 30 s; the host gets the header's 120 s")
    func actionRunsPastThirtySeconds() async throws {
        let gate = Gate()
        let harness = CommandRuntimeHarness { request in
            await gate.wait()
            return await FakeCommandHost.succeed()(request)
        }
        await harness.runtime.start()
        let sha = try #require(FakeCommandHost.hello.sha256)
        _ = try await harness.runtime.approveCommand(slug: "hello", sha256: sha)
        let flow = Flow(
            slug: "speed",
            name: "Speed",
            enabled: false,
            actions: [
                Action(slug: "start", type: .webhook, name: "Start", config: ["path": "speed"]),
                Action(slug: "speed_test", type: .runCommand, name: "Speed test", config: ["command": "hello"]),
            ],
            edges: [Edge(from: "start", to: "speed_test")]
        )
        let repository = try #require(await harness.runtime.flowRepository)
        let saved = try await repository.save(flow, at: RuntimeHarness.t0)
        let actionID = try #require(saved.action("speed_test")).id
        let runtime = harness.runtime
        let pending = Task { await runtime.testAction(flowID: saved.id, actionID: actionID, input: ["x": 1]) }
        let deadline = ContinuousClock.now + testWaitLimit
        while await harness.host.requests.isEmpty, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let request = try #require(await harness.host.requests.first)
        // No timeout_seconds on the step: the header's default (120 s) applies, not the runner's 30 s.
        #expect(request.timeoutSeconds > 119 && request.timeoutSeconds <= 120)
        await harness.clock.advance(by: 31)
        await gate.open()
        let result = await pending.value
        #expect(result.error == nil)
        #expect(result.output?["output"] == ["ok": true])
        await harness.runtime.stop()
    }
}
