// RunnerRecordsTests — what the runner writes through RunStore (ADR 0023 §6).

@testable import FlowEngine
import Foundation
import Testing

@Suite("Runner records (ADR 0023 §6)")
struct RunnerRecordsTests {
    @Test("Every run and execution is recorded started, then finished with its final status")
    func startFinishPairs() async throws {
        let recorder = RecordingStore()
        let harness = RunnerHarness(store: recorder)
        let outcome = try await harness.run(RunnerFixture.load("error-continue"))
        let entries = await recorder.entries
        #expect(entries.first == .runStarted(outcome.run.id, .running))
        #expect(entries.last == .runFinished(outcome.run.id, .succeeded))
        let started = entries.compactMap { entry -> ExecutionID? in
            guard case let .executionStarted(id, status) = entry, status == .running else { return nil }
            return id
        }
        let finished = entries.compactMap { entry -> ExecutionID? in
            guard case let .executionFinished(id, _) = entry else { return nil }
            return id
        }
        #expect(started.count == 4)
        #expect(started == finished)
        #expect(entries.contains { $0 == .executionFinished(started[1], .failed) })
        for id in started {
            let start = try #require(entries.firstIndex(of: .executionStarted(id, .running)))
            let end = try #require(entries.firstIndex { entry in
                if case let .executionFinished(other, _) = entry {
                    return other == id
                }
                return false
            })
            #expect(start < end)
        }
    }

    @Test("The in-memory store holds the tree: parents, ports, statuses, types, run fields")
    func treeLinks() async throws {
        let harness = RunnerHarness()
        let flow = try RunnerFixture.load("error-port")
        let outcome = try await harness.run(flow)
        let run = try #require(await harness.store.run(outcome.run.id))
        #expect(run == outcome.run)
        #expect(run.flowID == flow.id)
        #expect(run.flowVersion == flow.version)
        #expect(run.triggerActionID == flow.action("sensor_reading")?.id)
        #expect(run.startedAt == RunnerHarness.t0)
        #expect(run.finishedAt == RunnerHarness.t0)
        #expect(run.depth == 0)
        #expect(run.parentRunID == nil)
        let executions = await harness.executions(run.id)
        #expect(executions.map(\.actionType) == [.deviceEvent, .httpRequest, .notify])
        #expect(executions.map(\.status) == [.succeeded, .failed, .succeeded])
        #expect(executions.map(\.port) == [nil, .default, .error])
        #expect(executions.map(\.parentExecutionID) == [nil, executions[0].id, executions[1].id])
        #expect(executions.allSatisfy { $0.finishedAt != nil && $0.attempt == 1 && $0.runID == run.id })
    }

    @Test("A store that throws does not stop the run")
    func failingStore() async throws {
        let harness = RunnerHarness(store: FailingStore())
        let outcome = try await harness.run(RunnerFixture.load("fan-out"))
        #expect(outcome.run.status == .succeeded)
        #expect(outcome.returnValue == ["label": "c", "value": 75])
    }
}
