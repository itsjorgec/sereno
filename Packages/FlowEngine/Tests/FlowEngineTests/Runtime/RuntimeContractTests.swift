// RuntimeContractTests — the run-record and executor contracts of ADR 0023 (slice 3 task 3.0).

import FlowEngine
import Foundation
import Testing

@Suite("Runtime contracts (ADR 0023)")
struct RuntimeContractTests {
    @Test("Run and ActionExecution round-trip through Codable with UUID-string ids")
    func recordsRoundTrip() throws {
        let started = Date(timeIntervalSince1970: 1_800_000_000)
        let run = Run(flowID: FlowID(), flowVersion: 3, triggerActionID: ActionID(), startedAt: started, depth: 1)
        let execution = ActionExecution(
            runID: run.id,
            actionID: ActionID(),
            actionSlug: "lamp_on",
            actionType: .deviceAction,
            port: .true,
            status: .failed,
            input: ["value": 72],
            error: RunError(code: "timeout", message: "took too long", action: "lamp_on"),
            startedAt: started,
            finishedAt: started.addingTimeInterval(0.212),
            attempt: 2
        )
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        #expect(try decoder.decode(Run.self, from: encoder.encode(run)) == run)
        #expect(try decoder.decode(ActionExecution.self, from: encoder.encode(execution)) == execution)
        #expect(try decoder.decode(ActionExecution.self, from: encoder.encode(execution)).actionType == .deviceAction)
        #expect(try String(bytes: encoder.encode(run.id), encoding: .utf8) == "\"\(run.id.uuid.uuidString)\"")
        #expect(execution.durationMilliseconds.map { abs($0 - 212) < 0.001 } == true)
        #expect(throws: DecodingError.self) { try decoder.decode(RunID.self, from: Data("\"nope\"".utf8)) }
        #expect(throws: DecodingError.self) { try decoder.decode(ExecutionID.self, from: Data("\"nope\"".utf8)) }
    }

    @Test("RunError renders the PRD §7 error event")
    func errorEvent() {
        let error = RunError(code: "device_unreachable", message: "no response", action: "lamp_on")
        #expect(error.event == ["error": ["code": "device_unreachable", "message": "no response", "action": "lamp_on"]])
        #expect(RunError(code: "app_restart", message: "restarted").event == ["error": [
            "code": "app_restart",
            "message": "restarted",
        ]])
        #expect(Run.maxDepth == 8)
    }

    @Test("InMemoryRunStore keeps runs and executions in arrival order and updates in place")
    func inMemoryStore() async throws {
        let store = InMemoryRunStore()
        var run = Run(flowID: FlowID(), flowVersion: 1, startedAt: Date())
        try await store.recordRunStarted(run)
        var execution = ActionExecution(
            runID: run.id,
            actionID: ActionID(),
            actionSlug: "a",
            actionType: .transform,
            input: .null,
            startedAt: Date()
        )
        try await store.recordExecutionStarted(execution)
        execution.status = .succeeded
        execution.output = ["ok": true]
        try await store.recordExecutionFinished(execution)
        run.status = .succeeded
        try await store.recordRunFinished(run)
        let other = Run(flowID: FlowID(), flowVersion: 1, status: .failed, startedAt: Date())
        try await store.recordRunFinished(other)
        let orphan = ActionExecution(
            runID: other.id,
            actionID: ActionID(),
            actionSlug: "b",
            actionType: .notify,
            input: .null,
            startedAt: Date()
        )
        try await store.recordExecutionFinished(orphan)

        #expect(await store.runs.map(\.id) == [run.id, other.id])
        #expect(await store.run(run.id)?.status == .succeeded)
        #expect(await store.executions(of: run.id) == [execution])
        #expect(await store.executions(of: other.id) == [orphan])
    }

    @Test("Executor registry and credential placeholders")
    func registryAndPlaceholders() {
        struct Echo: ActionExecutor {
            func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
                ExecutionResult(output: input.event)
            }
        }
        var executors = ActionExecutors()
        #expect(executors[.transform] == nil)
        executors.register(Echo(), for: .transform)
        #expect(executors.registeredTypes == [.transform])
        #expect(executors[.transform] != nil)

        let placeholder = CredentialPlaceholder.placeholder(for: "openweather_key")
        #expect(placeholder == "$credential:openweather_key")
        #expect(CredentialPlaceholder.name(in: placeholder) == "openweather_key")
        #expect(CredentialPlaceholder.name(in: "sk-live-123") == nil)
        #expect(CredentialPlaceholder.name(in: 42) == nil)
        #expect(ExecutionResult(output: true).port == .default)
        #expect(ActionError.RunnerCode.templateError == "template_error")
    }
}
