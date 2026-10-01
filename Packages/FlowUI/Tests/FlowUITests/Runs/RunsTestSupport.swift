// RunsTestSupport — `Fixtures/runner/*.flow.json` loading and a run/execution builder for the runs drawer suites.

import FlowEngine
@testable import FlowUI
import Foundation
import Testing

/// Loads a runner fixture as a `Flow` (the `flow` header, `actions`, `edges`), like FlowEngine's runner suites.
enum RunsFixture {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Runs
        .deletingLastPathComponent() // FlowUITests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // FlowUI
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent() // repository root
        .appendingPathComponent("Fixtures/runner")

    static func load(_ name: String) throws -> Flow {
        let data = try Data(contentsOf: directory.appendingPathComponent("\(name).flow.json"))
        let document = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let header = try #require(document["flow"] as? [String: Any])
        let decoder = JSONDecoder()
        let actions = try decoder.decode(
            [Action].self, from: JSONSerialization.data(withJSONObject: document["actions"] ?? [])
        )
        let edges = try decoder.decode(
            [Edge].self, from: JSONSerialization.data(withJSONObject: document["edges"] ?? [])
        )
        let slug = try #require(Slug(rawValue: header["slug"] as? String ?? ""))
        return Flow(slug: slug, name: header["name"] as? String ?? "", actions: actions, edges: edges)
    }
}

/// Builds a run's executions the way the runner records them (ADR 0023 §1, §6): ids, parents, ports, a clock
/// that advances 10 ms per execution.
struct RunBuilder {
    let flow: Flow
    var run: Run
    private(set) var executions: [ActionExecution] = []
    private var clock: Date

    init(flow: Flow, status: RunStatus = .succeeded, startedAt: Date = UITest.t0) {
        self.flow = flow
        run = Run(
            flowID: flow.id, flowVersion: flow.version,
            triggerActionID: flow.actions.first(where: \.isTrigger)?.id,
            status: status, startedAt: startedAt,
            finishedAt: status == .running ? nil : startedAt.addingTimeInterval(1)
        )
        clock = startedAt
    }

    /// Records one execution of `slug` and returns its id.
    @discardableResult
    mutating func add(
        _ slug: Slug,
        after parent: ExecutionID? = nil,
        port: FlowEngine.Port = .default,
        status: ExecutionStatus = .succeeded,
        attempt: Int = 1,
        input: JSONValue = ["value": 75],
        output: JSONValue? = nil,
        error: RunError? = nil
    ) -> ExecutionID {
        let action = flow.action(slug)
        let started = clock
        clock = clock.addingTimeInterval(0.01)
        var defaultOutput: JSONValue?
        if status == .succeeded {
            defaultOutput = ["ok": true]
        }
        let execution = ActionExecution(
            runID: run.id,
            actionID: action?.id ?? ActionID(),
            actionSlug: slug,
            actionType: action?.type ?? .transform,
            parentExecutionID: parent,
            port: parent == nil ? nil : port,
            status: status,
            input: input,
            output: output ?? defaultOutput,
            error: error ?? (status == .failed ? RunError(code: "boom", message: "It broke.", action: slug) : nil),
            startedAt: started,
            finishedAt: status == .running ? nil : started.addingTimeInterval(0.005),
            attempt: attempt
        )
        executions.append(execution)
        return execution.id
    }
}

extension Calendar {
    /// Gregorian in a fixed zone, so formatting tests do not depend on the machine.
    static func fixed(_ identifier: String = "America/Chicago") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: identifier) ?? .gmt
        return calendar
    }
}
