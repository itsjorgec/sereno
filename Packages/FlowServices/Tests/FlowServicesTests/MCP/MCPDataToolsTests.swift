// MCPDataToolsTests — `list_runs`, `get_run`, `query_table`, `runtime_status` and `list_credentials` (ADR 0039 §4
// tools 6 to 10): redaction and caps on run payloads, the Data tab's query guard, credentials by name only.

import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("MCP tools: runs, query, status, credentials (ADR 0039 §4)", .timeLimit(.minutes(1)))
struct MCPDataToolsTests {
    static let secretValue = "sk-live-value-1234567890"

    private func started() async throws -> MCPRuntimeHarness {
        let harness = try MCPRuntimeHarness(secrets: ["api": Self.secretValue])
        try await harness.start()
        return harness
    }

    /// A Flow whose Transform outputs secret-shaped values and a large blob, then an HTTP Request carrying
    /// `{{ credentials.api }}` in a header (the scripted transport has no answer, so that step fails).
    private static func leakyFlow(blobBytes: Int = 10) -> Flow {
        Flow(slug: "leaky", name: "Leaky", enabled: false, actions: [
            Action(slug: "tick", type: .schedule, name: "Tick", config: ["mode": "cron", "expression": "0 7 * * *"]),
            Action(slug: "build", type: .transform, name: "Build", config: ["template": [
                "password": "hunter2-hunter2",
                "auth": "Bearer abcdefABCDEF0123456789abcdefXYZ",
                "blob": .string(String(repeating: "b", count: blobBytes)),
            ]]),
            Action(slug: "call", type: .httpRequest, name: "Call", config: [
                "method": "GET", "url": "https://example.com/x",
                "headers": ["Authorization": "Bearer {{ credentials.api }}"],
            ]),
        ], edges: [Edge(from: "tick", to: "build"), Edge(from: "build", to: "call")])
    }

    // MARK: list_runs

    @Test("list_runs: newest first with the view's columns; flow_slug and status filter; has_more pages")
    func listRuns() async throws {
        let harness = try await started()
        let flow = try await harness.save(Self.leakyFlow())
        let first = try await harness.runOnce(flow)
        await harness.clock.advance(by: 60)
        let second = try await harness.runOnce(flow)
        let answer = try await harness.call("list_runs", ["flow_slug": "leaky"])
        let runs = try #require(answer.structured["runs"]?.arrayValue)
        #expect(runs.map { $0["id"] } == [.string(second.id.description), .string(first.id.description)])
        #expect(answer.structured["has_more"] == false)
        let run = try #require(runs.first)
        #expect(run["flow_slug"] == "leaky")
        #expect(run["flow_name"] == "Leaky")
        #expect(run["trigger_slug"] == "tick")
        #expect(run["trigger_type"] == "schedule")
        #expect(run["status"] == .string(second.status.rawValue))
        #expect(run["steps"]?.intValue ?? 0 >= 2)
        for key in [
            "flow_id",
            "started_at",
            "finished_at",
            "duration_ms",
            "error_code",
            "error_message",
            "error_action",
            "retries",
            "failed_step",
        ] {
            #expect(run[key] != nil, "\(key)")
        }
        let page = try await harness.call("list_runs", ["limit": 1])
        #expect(page.structured["runs"]?.arrayValue?.count == 1)
        #expect(page.structured["has_more"] == true)
        let before = try #require(runs.first?["started_at"])
        let older = try await harness.call("list_runs", ["before": before])
        #expect(older.structured["runs"]?.arrayValue?.map { $0["id"] } == [.string(first.id.description)])
        let none = try await harness.call("list_runs", ["status": "aborted"])
        #expect(none.structured["runs"] == [])
        #expect(try await harness.call("list_runs", ["flow_slug": "other"]).structured["runs"] == [])
    }

    @Test("list_runs: an unknown status, a bad before or a fractional limit is isError; limit is clamped")
    func listRunsArguments() async throws {
        let harness = try await started()
        #expect(try await harness.call("list_runs", ["status": "done"]).isError)
        #expect(try await harness.call("list_runs", ["before": "yesterday"]).isError)
        #expect(try await harness.call("list_runs", ["limit": 2.5]).isError)
        #expect(try await !harness.call("list_runs", ["limit": 5000]).isError)
        #expect(try await !harness.call("list_runs", ["limit": 0]).isError)
    }

    // MARK: get_run

    @Test("get_run: the run and its executions in order, every payload redacted")
    func getRunRedacted() async throws {
        let harness = try await started()
        let flow = try await harness.save(Self.leakyFlow())
        let run = try await harness.runOnce(flow)
        let answer = try await harness.call("get_run", ["run_id": .string(run.id.description)])
        #expect(!answer.isError, "\(answer.text)")
        #expect(answer.structured["run"]?["id"] == .string(run.id.description))
        #expect(answer.structured["run"]?["flow_id"] == .string(flow.id.description))
        #expect(answer.structured["run"]?["depth"] == 0)
        let executions = try #require(answer.structured["executions"]?.arrayValue)
        #expect(executions.map { $0["action_slug"] }.prefix(3) == ["tick", "build", "call"])
        let build = try #require(executions.first { $0["action_slug"] == "build" })
        #expect(build["output"]?["password"] == .string(SecretRedactor.mask))
        #expect(build["output"]?["auth"] == "Bearer •••")
        for key in [
            "id",
            "action_id",
            "action_type",
            "parent_execution_id",
            "port",
            "status",
            "attempt",
            "started_at",
            "finished_at",
            "input",
            "output",
            "error",
        ] {
            #expect(build[key] != nil, "\(key)")
        }
        let text = answer.text
        #expect(!text.contains("hunter2"))
        #expect(!text.contains("abcdefABCDEF0123456789"))
        #expect(!text.contains(Self.secretValue))
        #expect(answer.structured["truncated"] == false)
    }

    @Test("get_run: a payload over 64 KB becomes { truncated, bytes }")
    func getRunPayloadCap() async throws {
        let harness = try await started()
        let flow = try await harness.save(Self.leakyFlow(blobBytes: 70000))
        let run = try await harness.runOnce(flow)
        let answer = try await harness.call("get_run", ["run_id": .string(run.id.description)])
        let build = try #require(answer.structured["executions"]?.arrayValue?.first { $0["action_slug"] == "build" })
        #expect(build["output"]?["truncated"] == true)
        #expect((build["output"]?["bytes"]?.intValue ?? 0) > MCPTools.payloadLimitBytes)
        #expect(answer.structured["truncated"] == true)
    }

    @Test("get_run: an unknown or malformed id is isError")
    func getRunUnknown() async throws {
        let harness = try await started()
        #expect(try await harness.call("get_run", ["run_id": .string(UUID().uuidString)]).isError)
        #expect(try await harness.call("get_run", ["run_id": "nope"]).isError)
        #expect(try await harness.call("get_run").isError)
    }

    private static func executions(of run: Run, count: Int, payload: JSONValue) throws -> [ActionExecution] {
        var executions: [ActionExecution] = []
        for index in 0 ..< count {
            try executions.append(ActionExecution(
                runID: run.id, actionID: ActionID(), actionSlug: #require(Slug(rawValue: "step_\(index)")),
                actionType: .transform, status: .succeeded, input: payload, output: payload,
                startedAt: MCPTest.epoch.addingTimeInterval(Double(index))
            ))
        }
        return executions
    }

    @Test("the 1 MB cap drops payloads from the last execution backwards before anything is redacted")
    func runResultCap() throws {
        let run = Run(flowID: FlowID(), flowVersion: 1, status: .succeeded, startedAt: MCPTest.epoch)
        let payload: JSONValue = ["text": .string(String(repeating: "a", count: 60000))]
        let executions = try Self.executions(of: run, count: 20, payload: payload)
        let start = ContinuousClock.now
        let result = MCPTools.runResult(run, executions: executions, redactor: SecretRedactor())
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(result.byteCount <= MCPTools.runResultLimitBytes)
        #expect(result["truncated"] == true)
        let entries = try #require(result["executions"]?.arrayValue)
        // Kept, then redacted: a 60 000-character run is masked whole.
        #expect(entries.first?["input"] == ["text": .string(SecretRedactor.mask)])
        #expect(entries.last?["output"]?["truncated"] == true)
        #expect(entries.last?["input"]?["truncated"] == true)
        #expect(entries.last?["output"]?["bytes"] == .number(Double(payload.byteCount)))
    }

    @Test("the result cap keeps the earliest payloads readable and marks only the dropped ones")
    func runResultCapSmallLimit() throws {
        let run = Run(flowID: FlowID(), flowVersion: 1, status: .succeeded, startedAt: MCPTest.epoch)
        let payload: JSONValue = ["text": .string(String(repeating: "word ", count: 60))]
        let executions = try Self.executions(of: run, count: 6, payload: payload)
        let full = MCPTools.runResult(run, executions: executions, redactor: SecretRedactor())
        #expect(full["truncated"] == false)
        let limit = full.byteCount - 200
        let capped = MCPTools.runResult(run, executions: executions, redactor: SecretRedactor(), limit: limit)
        #expect(capped.byteCount <= limit)
        #expect(capped["truncated"] == true)
        let entries = try #require(capped["executions"]?.arrayValue)
        #expect(entries.first?["input"] == payload)
        #expect(entries.last?["input"]?["truncated"] == true)
        #expect(entries[entries.count - 2]["input"] == payload)
    }

    @Test("long identifier runs are masked before redaction; short text is left to the redactor")
    func longRunsMasked() {
        #expect(MCPTools.maskingLongRuns("short words stay") == "short words stay")
        let blob = String(repeating: "x", count: 49)
        #expect(MCPTools.maskingLongRuns("a \(blob) b") == "a \(SecretRedactor.mask) b")
        #expect(MCPTools.maskingLongRuns(String(repeating: "y", count: 48)) == String(repeating: "y", count: 48))
    }

    // MARK: query_table

    @Test("query_table: a SELECT over a user table answers columns, rows, is_truncated and duration_ms")
    func querySelect() async throws {
        let harness = try await started()
        let tables = try #require(await harness.runtime.userTables)
        try await tables.createTable("readings", columns: [DeclaredColumn(name: "temp", type: .number)])
        try await tables.insert(["temp": 21.5], into: "readings")
        try await tables.insert(["temp": 19], into: "readings")
        let answer = try await harness.call("query_table", ["sql": "SELECT temp FROM user_readings ORDER BY temp"])
        #expect(!answer.isError, "\(answer.text)")
        #expect(answer.structured["columns"] == [["name": "temp", "type": "number"]])
        #expect(answer.structured["rows"] == [[19], [21.5]])
        #expect(answer.structured["is_truncated"] == false)
        #expect(answer.structured["duration_ms"]?.doubleValue != nil)
        let limited = try await harness.call("query_table", ["sql": "SELECT temp FROM user_readings", "limit": 1])
        #expect(limited.structured["rows"]?.arrayValue?.count == 1)
        #expect(limited.structured["is_truncated"] == true)
    }

    @Test("query_table: writes, a second statement, engine tables and pragma functions are refused as isError")
    func queryRefusals() async throws {
        let harness = try await started()
        let tables = try #require(await harness.runtime.userTables)
        try await tables.createTable("readings", columns: [DeclaredColumn(name: "temp", type: .number)])
        for sql in [
            "UPDATE user_readings SET temp = 0",
            "DELETE FROM user_readings",
            "SELECT 1; SELECT 2",
            "SELECT * FROM runs",
            "SELECT * FROM credentials",
            "SELECT * FROM sqlite_master",
            "SELECT * FROM pragma_table_info('flows')",
        ] {
            let answer = try await harness.call("query_table", ["sql": .string(sql)])
            #expect(answer.isError, "\(sql)")
        }
        #expect(try await harness.call("query_table").isError)
    }

    @Test("query_table: the built-in views are readable, and a limit above 1000 is capped at 1000")
    func queryViewsAndCap() async throws {
        let harness = try await started()
        let flows = try await harness.call("query_table", ["sql": "SELECT slug FROM builtin_flows"])
        #expect(!flows.isError, "\(flows.text)")
        let many = try await harness.call("query_table", [
            "sql": "WITH RECURSIVE n(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM n WHERE x < 1500) SELECT x FROM n",
            "limit": 5000,
        ])
        #expect(!many.isError, "\(many.text)")
        #expect(many.structured["rows"]?.arrayValue?.count == 1000)
        #expect(many.structured["is_truncated"] == true)
    }

    // MARK: runtime_status

    @Test("runtime_status: the RuntimeStatusReport fields plus mcp counters")
    func runtimeStatus() async throws {
        let harness = try await started()
        let answer = try await harness.call("runtime_status")
        #expect(!answer.isError)
        let status = answer.structured
        #expect(status["state"] == "running")
        #expect(status["device_count"] == 19)
        for key in [
            "backend_states",
            "flow_count",
            "enabled_flow_count",
            "registered_triggers",
            "running_runs",
            "store_write_failures",
            "webhook",
            "trigger_issues",
        ] {
            #expect(status[key] != nil, "\(key)")
        }
        #expect(status["mcp"] == ["calls": 0, "last_tool": .null, "last_call_at": .null])
    }

    // MARK: list_credentials

    @Test("list_credentials: names and kinds, sorted; never a value, a note or a time")
    func listCredentials() async throws {
        let harness = try MCPRuntimeHarness(secrets: ["zeta": "value-zeta-secret", "api": Self.secretValue])
        try await harness.start()
        let repository = try #require(await harness.runtime.credentialRepository)
        try await repository.upsert(CredentialRecord(name: "api", kind: .bearer, note: "private note"))
        let answer = try await harness.call("list_credentials")
        #expect(answer.structured == ["credentials": [
            ["name": "api", "kind": "bearer"],
            ["name": "zeta", "kind": "custom"],
        ]])
        #expect(!answer.text.contains(Self.secretValue))
        #expect(!answer.text.contains("private note"))
    }
}
