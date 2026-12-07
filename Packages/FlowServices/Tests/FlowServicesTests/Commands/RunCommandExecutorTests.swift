// RunCommandExecutorTests — the Run Command action over FakeCommandHost (ADR 0042 test plan): every error code, the
// emitted event, busy and abandoned runs, the slot cap, changed files and changed-during-run.

import FlowEngine
@testable import FlowServices
import Foundation
import Testing

/// A catalog over a fake host with in-memory approvals and key.
struct CommandHarness {
    let host: FakeCommandHost
    let store: InMemoryCommandApprovalStore
    let keys: InMemoryCommandApprovalKeyStore
    let catalog: CommandCatalog

    init(
        _ files: [ScriptFile] = [FakeCommandHost.hello],
        response: @escaping FakeCommandHost.Response =
            FakeCommandHost.succeed()
    ) {
        host = FakeCommandHost(files, response: response)
        store = InMemoryCommandApprovalStore()
        keys = InMemoryCommandApprovalKeyStore()
        catalog = CommandCatalog(host: host, keys: keys)
    }

    /// Attaches the store and approves `file` at its hash.
    func approve(_ file: ScriptFile) async throws {
        await catalog.attach(store)
        let outcome = try await catalog.approve(slug: file.name, sha256: #require(file.sha256))
        guard case .approved = outcome else {
            Issue.record("approval failed: \(outcome)")
            return
        }
    }

    var executor: RunCommandExecutor {
        RunCommandExecutor(catalog: catalog)
    }

    func input(_ config: [String: JSONValue], context: [String: JSONValue] = [:]) -> ExecutionInput {
        let action = Action(slug: "run_it", type: .runCommand, name: "Run it", config: config)
        let flow = Flow(slug: "unit", name: "Unit", actions: [action])
        let run = Run(flowID: flow.id, flowVersion: 1, startedAt: Date(timeIntervalSince1970: 0))
        return ExecutionInput(flow: flow, action: action, event: .null, context: context, run: run, attempt: 1)
    }

    /// The error the executor throws for `config`, or `nil` when it succeeds.
    func error(_ config: [String: JSONValue], context: [String: JSONValue] = [:]) async -> ActionError? {
        do {
            _ = try await executor.execute(input(config, context: context))
            return nil
        } catch let error as ActionError {
            return error
        } catch {
            return ActionError(code: "other: \(error)", message: "")
        }
    }
}

@Suite("RunCommandExecutor (ADR 0042 §2, §5, §6)", .timeLimit(.minutes(1)))
struct RunCommandExecutorTests {
    @Test("a Ready command runs and emits the ADR's event shape")
    func emitsEvent() async throws {
        let harness = CommandHarness([FakeCommandHost.speedtest], response: FakeCommandHost.succeed(
            stdout: "{\"type\":\"result\",\"download\":{\"bandwidth\":61234567}}\n", stderr: "warming up"
        ))
        try await harness.approve(FakeCommandHost.speedtest)
        let result = try await harness.executor.execute(harness.input([
            "command": "ookla_speedtest", "params": ["server_id": "{{ trigger.server }}"],
        ], context: ["trigger": ["server": 1234]]))
        let sha = try #require(FakeCommandHost.speedtest.sha256)
        #expect(result.output == [
            "command": "ookla_speedtest",
            "params": ["server_id": 1234],
            "exit_code": 0,
            "output": ["type": "result", "download": ["bandwidth": 61_234_567]],
            "stderr": "warming up",
            "stderr_truncated": false,
            "duration_ms": 1250,
            "started_at": "2026-12-05T15:30:00Z",
            "file_sha256": .string(sha),
        ])
        let request = try #require(await harness.host.requests.first)
        #expect(request.arguments == ["--server-id=1234"])
        #expect(request.expectedSHA256 == sha)
        #expect(request.timeoutSeconds <= 120 && request.timeoutSeconds > 119)
        #expect(await harness.catalog.runState("ookla_speedtest") == .idle)
    }

    @Test("text and none outputs; an undeclared parameter is ignored with a warning")
    func outputModes() async throws {
        let harness = CommandHarness([FakeCommandHost.greet], response: FakeCommandHost.succeed(stdout: "hi Hall\n"))
        try await harness.approve(FakeCommandHost.greet)
        let result = try await harness.executor.execute(harness.input([
            "command": "greet", "params": ["room": "Hall", "extra": "x"], "timeout_seconds": 2,
        ]))
        #expect(result.output["output"] == "hi Hall")
        #expect(result.output["warnings"] == ["The script has no parameter “extra”. It is ignored."])
        // The step's explicit timeout lowers the header's 5 s.
        #expect(await harness.host.requests.first?.timeoutSeconds ?? 99 <= 2)
    }

    @Test("refusals before running: unavailable, unknown, not approved, not executable, invalid")
    func refusals() async {
        let notExecutable = FakeCommandHost.script("noexec", FakeCommandHost.hello.contents.flatMap {
            String(bytes: $0, encoding: .utf8)
        } ?? "", executable: false)
        let invalid = FakeCommandHost.script("broken", "#!/bin/zsh\n# sereno: timout = 5\nexec /bin/true\n")
        let harness = CommandHarness([FakeCommandHost.hello, notExecutable, invalid])
        await harness.catalog.attach(harness.store)
        #expect(await harness.error(["command": "missing_one"])?.code == "command_unknown")
        #expect(await harness.error(["command": "hello"])?.code == "command_not_approved")
        #expect(await harness.error(["command": "noexec"])?.code == "command_not_executable")
        #expect(await harness.error(["command": "broken"])?.code == "command_invalid")
        await harness.host.setAvailable(false)
        #expect(await harness.error(["command": "hello"])?.code == "command_unavailable")
        #expect(await harness.host.requests.isEmpty)
    }

    @Test("parameters: a bad value names the parameter, never the value; a credential is credential_misuse")
    func parameters() async throws {
        let harness = CommandHarness([FakeCommandHost.greet, FakeCommandHost.speedtest])
        try await harness.approve(FakeCommandHost.greet)
        try await harness.approve(FakeCommandHost.speedtest)
        let dash = await harness.error(["command": "greet", "params": ["room": "--rm-secret"]])
        #expect(dash?.code == "command_param_invalid")
        #expect(dash?.message == "room: Can't start with “-”.")
        #expect(dash?.message.contains("rm-secret") == false)
        #expect(await harness.error(["command": "greet"])?.message == "room: Required by the script.")
        #expect(await harness.error(["command": "ookla_speedtest", "params": ["server_id": 0]])?.code
            == "command_param_invalid")
        let literal = await harness.error(["command": "greet", "params": ["room": "{{ credentials.api }}"]])
        #expect(literal?.code == "credential_misuse")
        // A rendered value carrying a placeholder (from a context value) is caught after rendering too.
        let rendered = await harness.error(
            ["command": "greet", "params": ["room": "{{ trigger.room }}"]],
            context: ["trigger": ["room": CredentialPlaceholder.placeholder(for: "api")]]
        )
        #expect(rendered?.code == "credential_misuse")
        #expect(await harness.host.requests.isEmpty)
    }

    @Test("run failures: failed with exit code and stderr, output invalid, output too large, refused by the bridge")
    func runFailures() async throws {
        let harness = CommandHarness()
        try await harness.approve(FakeCommandHost.hello)
        await harness.host.setResponse(FakeCommandHost.respond(
            .completed(ScriptExit(succeeded: false, exitStatus: 2)), stderr: "boom", stderrTruncated: true
        ))
        let failed = try #require(await harness.error(["command": "hello"]))
        #expect(failed.code == "command_failed")
        #expect(failed.message == "“hello” exited with code 2.")
        #expect(failed.details == ["exit_code": 2, "duration_ms": 400, "stderr": "boom", "stderr_truncated": true])

        await harness.host.setResponse(FakeCommandHost.respond(.completed(ScriptExit(succeeded: false))))
        #expect(await harness.error(["command": "hello"])?.details?["exit_code"] == .null)

        await harness.host.setResponse(FakeCommandHost.respond(
            .completed(ScriptExit(succeeded: true)), stdout: "not json"
        ))
        #expect(await harness.error(["command": "hello"])?.code == "command_output_invalid")

        await harness.host.setResponse(FakeCommandHost.respond(
            .completed(ScriptExit(succeeded: false)), stdout: "{", overflowed: true
        ))
        #expect(await harness.error(["command": "hello"])?.code == "command_output_too_large")

        await harness.host.setResponse(FakeCommandHost.respond(.refused(.changed)))
        #expect(await harness.error(["command": "hello"])?.code == "command_changed")
        await harness.host.setResponse(FakeCommandHost.respond(.unavailable))
        #expect(await harness.error(["command": "hello"])?.code == "command_unavailable")
        #expect(await harness.catalog.runState("hello") == .idle)
    }

    @Test("a file edited after approval is command_changed and never reaches the host")
    func changedFile() async throws {
        let harness = CommandHarness()
        try await harness.approve(FakeCommandHost.hello)
        await harness.host.put(FakeCommandHost.script(
            "hello",
            "#!/bin/zsh\n# sereno: name = Hello\nexec /bin/rm -rf /tmp/x\n"
        ))
        #expect(await harness.error(["command": "hello"])?.code == "command_changed")
        #expect(await harness.host.requests.isEmpty)
        #expect(await harness.catalog.snapshot().status(of: "hello") == .changedSinceApproval)
    }

    @Test("changed during run: output dropped, approval revoked")
    func changedDuringRun() async throws {
        let harness = CommandHarness()
        try await harness.approve(FakeCommandHost.hello)
        await harness.host.setResponse(FakeCommandHost.respond(
            .completed(ScriptExit(succeeded: true, identityChanged: true)), stdout: "{\"ok\":true}"
        ))
        let error = try #require(await harness.error(["command": "hello"]))
        #expect(error.code == "command_changed_during_run")
        #expect(error.details?["stderr"] == nil)
        #expect(await harness.store.commandApproval(slug: "hello") == nil)
        #expect(await harness.catalog.snapshot().status(of: "hello") == .needsApproval)
    }

    @Test("timeout: the command stays busy (abandoned) until the script really exits")
    func timeoutAbandons() async throws {
        let harness = CommandHarness()
        try await harness.approve(FakeCommandHost.hello)
        await harness.host.setResponse(FakeCommandHost.respond(.timedOut, stderr: "slow"))
        let timeout = try #require(await harness.error(["command": "hello"]))
        #expect(timeout.code == "command_timeout")
        #expect(timeout.message == "“hello” didn't finish within 120 s. It may still be running.")
        guard case .abandoned = await harness.catalog.runState("hello") else {
            Issue.record("expected abandoned")
            return
        }
        #expect(await harness.catalog.snapshot().command("hello")?.runState.isBusy == true)
        await harness.host.setResponse(FakeCommandHost.succeed())
        #expect(await harness.error(["command": "hello"])?.code == "command_busy")
        let runID = try #require(await harness.host.abandonedRuns.first)
        await harness.host.finishAbandoned(runID)
        await eventually("the abandoned run ends") { await harness.catalog.runState("hello") == .idle }
        #expect(await harness.error(["command": "hello"]) == nil)
    }

    @Test("one run per command: a second request while running is command_busy at once")
    func busyWhileRunning() async throws {
        let gate = Gate()
        let harness = CommandHarness(response: { request in
            await gate.wait()
            return await FakeCommandHost.succeed()(request)
        })
        try await harness.approve(FakeCommandHost.hello)
        let first = Task { await harness.error(["command": "hello"]) }
        await eventually("the first run starts") { await !harness.host.requests.isEmpty }
        #expect(await harness.error(["command": "hello"])?.code == "command_busy")
        await gate.open()
        #expect(await first.value == nil)
    }

    @Test("at most four commands at once; a fifth waits for a slot within its own timeout")
    func slotCap() async throws {
        let gate = Gate()
        let names = ["one", "two", "three", "four", "five"]
        let files = names.map { name in
            FakeCommandHost.script(
                name,
                "#!/bin/zsh\n# sereno: name = \(name)\n# sereno: timeout = 1\nexec /bin/true\n"
            )
        }
        let harness = CommandHarness(files, response: { request in
            if request.name != "five" {
                await gate.wait()
            }
            return await FakeCommandHost.succeed(stdout: "")(request)
        })
        for file in files {
            try await harness.approve(file)
        }
        let running = names.prefix(4).map { name in Task { await harness.error(["command": .string(name)]) } }
        await eventually("four runs start") { await harness.host.requests.count == 4 }
        // The fifth times out waiting for a slot (its own 1 s timeout) and never reaches the host.
        let fifth = await harness.error(["command": "five"])
        #expect(fifth?.code == "command_timeout")
        #expect(await harness.host.requests.count == 4)
        await gate.open()
        for task in running {
            #expect(await task.value == nil)
        }
        #expect(await harness.error(["command": "five"]) == nil)
    }

    enum WhileQueued: String, CaseIterable, Sendable {
        case revoked, edited, stopped
    }

    @Test(
        "a command queued for a slot is checked again when it gets one: revoked, edited or stopped never runs",
        arguments: WhileQueued.allCases
    )
    func slotRecheck(change: WhileQueued) async throws {
        let gate = Gate()
        let names = ["one", "two", "three", "four", "queued"]
        let files = names.map { name in
            FakeCommandHost.script(
                name,
                "#!/bin/zsh\n# sereno: name = \(name)\n# sereno: timeout = 30\nexec /bin/true\n"
            )
        }
        let harness = CommandHarness(files, response: { request in
            if request.name != "queued" {
                await gate.wait()
            }
            return await FakeCommandHost.succeed(stdout: "")(request)
        })
        for file in files {
            try await harness.approve(file)
        }
        let running = names.prefix(4).map { name in Task { await harness.error(["command": .string(name)]) } }
        await eventually("four runs start") { await harness.host.requests.count == 4 }
        let queued = Task { await harness.error(["command": "queued"]) }
        await eventually("the fifth waits for a slot") { await harness.catalog.runState("queued").isBusy }
        switch change {
        case .revoked:
            try await harness.catalog.revoke(slug: "queued")
        case .edited:
            await harness.host.put(FakeCommandHost.script(
                "queued", "#!/bin/zsh\n# sereno: name = queued\n# sereno: timeout = 30\nexec /bin/rm -rf /tmp/x\n"
            ))
        case .stopped:
            await harness.catalog.attach(nil)
        }
        await gate.open()
        let error = await queued.value
        let expected = change == .edited ? "command_changed" : "command_not_approved"
        #expect(error?.code == expected)
        #expect(await harness.host.requests.map(\.name).contains("queued") == false)
        for task in running {
            _ = await task.value
        }
        #expect(await harness.catalog.runState("queued") == .idle)
    }

    @Test("the runner's cancellation returns at once; the run keeps the command busy until it ends")
    func cancellationDetaches() async throws {
        let gate = Gate()
        let harness = CommandHarness(response: { request in
            await gate.wait()
            return await FakeCommandHost.succeed()(request)
        })
        try await harness.approve(FakeCommandHost.hello)
        let task = Task { try await harness.executor.execute(harness.input(["command": "hello"])) }
        await eventually("the run starts") { await !harness.host.requests.isEmpty }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(await harness.catalog.runState("hello").isBusy)
        await gate.open()
        await eventually("the run ends") { await harness.catalog.runState("hello") == .idle }
    }

    @Test("an invalid config is invalid_config")
    func invalidConfig() async {
        let harness = CommandHarness()
        #expect(await harness.error(["command": "Not-A-Slug"])?.code == "invalid_config")
    }

    @Test("the public init(host:) has no approvals: every command needs approval")
    func publicInitFailsClosed() async throws {
        let host = FakeCommandHost([FakeCommandHost.hello])
        let executor = RunCommandExecutor(host: host)
        let harness = CommandHarness()
        await #expect(throws: ActionError.self) { _ = try await executor.execute(harness.input(["command": "hello"])) }
        #expect(await host.requests.isEmpty)
    }

    /// 2026-12-06 incident guard: a run reads the folder itself through the host, so it never depends on a folder
    /// scan (Settings › Commands, MCP) having happened, and a script placed after launch runs without one.
    @Test("a run reads the folder itself: no scan needed, a script added after launch runs, a missing one is unknown")
    func runReadsFolderWithoutScan() async throws {
        let harness = CommandHarness([])
        await harness.host.put(FakeCommandHost.speedtest)
        try await harness.approve(FakeCommandHost.speedtest)
        _ = try await harness.executor.execute(harness.input(["command": "ookla_speedtest"]))
        #expect(await harness.host.requests.count == 1)
        #expect(await harness.error(["command": "not_there"])?.code == "command_unknown")
        #expect(await harness.catalog.scanCount == 0)
    }
}
