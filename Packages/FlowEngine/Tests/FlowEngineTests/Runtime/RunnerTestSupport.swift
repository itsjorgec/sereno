// RunnerTestSupport — fixtures, fakes and a harness for the runner suites (ADR 0023; ADR 0024 clocks).

@testable import FlowEngine
import Foundation
import Testing

/// Loads `Fixtures/runner/*.flow.json` without FlowFormat (which depends on FlowEngine): the `flow` header,
/// `actions` decoded as `[Action]` and `edges` as `[Edge]`.
enum RunnerFixture {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent() // Runtime
        .deletingLastPathComponent() // FlowEngineTests
        .deletingLastPathComponent() // Tests
        .deletingLastPathComponent() // FlowEngine
        .deletingLastPathComponent() // Packages
        .deletingLastPathComponent() // repository root
        .appendingPathComponent("Fixtures/runner")

    static func load(_ name: String) throws -> Flow {
        let data = try Data(contentsOf: directory.appendingPathComponent("\(name).flow.json"))
        let document = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let header = try #require(document["flow"] as? [String: Any])
        let decoder = JSONDecoder()
        let actions = try decoder.decode(
            [Action].self,
            from: JSONSerialization.data(withJSONObject: document["actions"] ?? [])
        )
        let edges = try decoder.decode(
            [Edge].self,
            from: JSONSerialization.data(withJSONObject: document["edges"] ?? [])
        )
        let slug = try #require(Slug(rawValue: header["slug"] as? String ?? ""))
        return Flow(
            slug: slug,
            name: header["name"] as? String ?? "",
            actions: actions,
            edges: edges,
            returnAction: (header["return_action"] as? String).flatMap(Slug.init(rawValue:))
        )
    }

    static let allNames = [
        "condition-branches", "delay", "error-continue", "error-port", "fan-in", "fan-out", "retry",
        "send-to-flow", "send-to-flow-child", "template-context",
    ]
}

/// A fixed `env` and credential list (ADR 0023 §2).
struct FakeEnvironment: RunEnvironment {
    var credentials = ["openweather_key"]

    func environment(at now: Date) async -> JSONValue {
        ["timezone": "America/Chicago", "sunrise": "2026-09-30T06:52:00-05:00", "sunset": "2026-09-30T18:40:00-05:00"]
    }

    func credentialNames() async -> [String] {
        credentials
    }
}

// MARK: - Fake executors

/// Notify stand-in: emits `{ "body": <rendered body>, "input": <event> }`.
struct EchoExecutor: ActionExecutor {
    func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        let body = try Template.renderValue(input.action.config["body"] ?? .null, context: input.context)
        return ExecutionResult(output: ["body": body, "input": input.event])
    }
}

/// Fails every attempt up to `failures`, then emits `{ "confirmed_value": 60 }`.
struct FlakyExecutor: ActionExecutor {
    var failures: Int

    func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        guard input.attempt > failures else {
            throw ActionError(code: "device_unreachable", message: "attempt \(input.attempt) failed")
        }
        return ExecutionResult(output: ["confirmed_value": 60])
    }
}

/// Throws whatever it is given.
struct ThrowingExecutor: ActionExecutor {
    let error: any Error & Sendable

    func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        throw error
    }
}

struct OpaqueError: Error {}

/// Never returns on its own; honours cancellation (ADR 0023 §3 executor contract).
struct HangingExecutor: ActionExecutor {
    func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        try await Task.sleep(for: .seconds(1_000_000))
        return ExecutionResult(output: .null)
    }
}

/// Sleeps `seconds` on the injected clock, then emits `{ "slept": seconds }`: an action that bounds its own time.
struct ClockSleepingExecutor: ActionExecutor {
    let clock: ManualClock
    let seconds: TimeInterval

    func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        try await clock.sleep(until: input.run.startedAt.addingTimeInterval(seconds))
        return ExecutionResult(output: ["slept": .number(seconds)])
    }
}

/// Records its start in `probe`, then waits for a permit from `gate` keyed by the Flow slug.
struct BlockingExecutor: ActionExecutor {
    let gate: Gate
    let probe: Probe

    func execute(_ input: ExecutionInput) async throws -> ExecutionResult {
        await probe.record(input.flow.slug.rawValue)
        try await gate.pass(input.flow.slug.rawValue)
        await probe.record("done:" + input.flow.slug.rawValue)
        return ExecutionResult(output: ["flow": .string(input.flow.slug.rawValue)])
    }
}

/// Keyed permits: `pass` consumes one or waits for `open`; cancellation throws.
actor Gate {
    private var permits: [String: Int] = [:]
    private var waiting: [String: [(id: Int, continuation: CheckedContinuation<Void, any Error>)]] = [:]
    private var nextID = 0

    func pass(_ key: String) async throws {
        if let count = permits[key], count > 0 {
            permits[key] = count - 1
            return
        }
        let id = nextID
        nextID += 1
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                waiting[key, default: []].append((id, continuation))
            }
        } onCancel: {
            Task { await self.cancel(key, id) }
        }
    }

    func open(_ key: String) {
        if var list = waiting[key], !list.isEmpty {
            list.removeFirst().continuation.resume()
            waiting[key] = list
        } else {
            permits[key, default: 0] += 1
        }
    }

    private func cancel(_ key: String, _ id: Int) {
        guard let index = waiting[key]?.firstIndex(where: { $0.id == id }) else { return }
        waiting[key]?.remove(at: index).continuation.resume(throwing: CancellationError())
    }
}

/// An ordered log of labels with a way to wait for a count (bounded by `testWaitLimit`).
actor Probe {
    private(set) var events: [String] = []

    func record(_ label: String) {
        events.append(label)
    }

    @discardableResult
    func waitFor(count: Int, sourceLocation: SourceLocation = #_sourceLocation) async -> Bool {
        await waitUntil(
            "\(count) probe event(s)",
            sourceLocation: sourceLocation,
            describe: { "events so far: \(self.events)" },
            { self.events.count >= count }
        )
    }

    var started: [String] {
        events.filter { !$0.hasPrefix("done:") }
    }
}

/// A `RunStore` that logs every call, to check start/finish pairing (ADR 0023 §6).
actor RecordingStore: RunStore {
    enum Entry: Equatable {
        case runStarted(RunID, RunStatus)
        case runFinished(RunID, RunStatus)
        case executionStarted(ExecutionID, ExecutionStatus)
        case executionFinished(ExecutionID, ExecutionStatus)
    }

    private(set) var entries: [Entry] = []

    func recordRunStarted(_ run: Run) {
        entries.append(.runStarted(run.id, run.status))
    }

    func recordRunFinished(_ run: Run) {
        entries.append(.runFinished(run.id, run.status))
    }

    func recordExecutionStarted(_ execution: ActionExecution) {
        entries.append(.executionStarted(execution.id, execution.status))
    }

    func recordExecutionFinished(_ execution: ActionExecution) {
        entries.append(.executionFinished(execution.id, execution.status))
    }
}

/// A store whose every call throws: the runner must carry on (ADR 0023 §6 interpretation).
struct FailingStore: RunStore {
    struct Failure: Error {}

    func recordRunStarted(_ run: Run) throws {
        throw Failure()
    }

    func recordRunFinished(_ run: Run) throws {
        throw Failure()
    }

    func recordExecutionStarted(_ execution: ActionExecution) throws {
        throw Failure()
    }

    func recordExecutionFinished(_ execution: ActionExecution) throws {
        throw Failure()
    }
}

// MARK: - Harness

/// A coordinator over `ManualClock`, `InMemoryRunStore` and `InMemoryFlowProvider`, with the pure executors,
/// Notify echoing and Device Action flaky by default (no HTTP Request executor).
struct RunnerHarness {
    static let t0 = Date(timeIntervalSince1970: 1_790_000_000)

    let clock: ManualClock
    let store: InMemoryRunStore
    let flows: InMemoryFlowProvider
    let coordinator: RunCoordinator

    init(
        maxConcurrentRuns: Int = 8,
        store: (any RunStore)? = nil,
        environment: any RunEnvironment = FakeEnvironment(),
        clock: ManualClock = ManualClock(now: RunnerHarness.t0),
        register: (inout ActionExecutors) -> Void = { _ in }
    ) {
        let memory = InMemoryRunStore()
        let flows = InMemoryFlowProvider()
        self.clock = clock
        self.store = memory
        self.flows = flows
        var executors = ActionExecutors.pure(clock: clock)
        executors.register(EchoExecutor(), for: .notify)
        executors.register(FlakyExecutor(failures: 0), for: .deviceAction)
        register(&executors)
        coordinator = RunCoordinator(
            flows: flows,
            executors: executors,
            store: store ?? memory,
            environment: environment,
            clock: clock,
            maxConcurrentRuns: maxConcurrentRuns
        )
    }

    func at(_ seconds: TimeInterval) -> Date {
        Self.t0.addingTimeInterval(seconds)
    }

    /// Runs `flow` from its first trigger with `event` and waits for the outcome.
    func run(_ flow: Flow, event: JSONValue = ["value": 75]) async throws -> RunOutcome {
        try await coordinator.run(flow: flow, trigger: #require(flow.graph.triggers.first), event: event)
    }

    func start(_ flow: Flow, event: JSONValue = ["value": 75]) async throws -> RunID {
        try await coordinator.start(flow: flow, trigger: #require(flow.graph.triggers.first), event: event)
    }

    func executions(_ id: RunID) async -> [ActionExecution] {
        await store.executions(of: id)
    }

    func executions(_ id: RunID, _ slug: Slug) async -> [ActionExecution] {
        await store.executions(of: id).filter { $0.actionSlug == slug }
    }

    func output(_ id: RunID, _ slug: Slug) async -> JSONValue? {
        await executions(id, slug).last?.output
    }
}

// MARK: - Flow builders

enum FlowBuilder {
    static func trigger(_ slug: Slug = "start", enabled: Bool = true) -> Action {
        Action(slug: slug, type: .webhook, name: "Start", config: ["path": "p"], enabled: enabled)
    }

    static func action(
        _ slug: Slug,
        _ type: ActionType,
        _ config: [String: JSONValue] = [:],
        enabled: Bool = true
    ) -> Action {
        Action(slug: slug, type: type, name: slug.rawValue, config: config, enabled: enabled)
    }

    static func transform(_ slug: Slug, _ template: JSONValue, enabled: Bool = true) -> Action {
        action(slug, .transform, ["mode": "build", "template": template], enabled: enabled)
    }

    /// `start → a₁ → a₂ → …` along `default` edges.
    static func chain(_ slug: Slug, _ actions: [Action], returnAction: Slug? = nil) -> Flow {
        let all = [trigger()] + actions
        let edges = zip(all, all.dropFirst()).map { Edge(from: $0.slug, to: $1.slug) }
        return Flow(slug: slug, name: slug.rawValue, actions: all, edges: edges, returnAction: returnAction)
    }

    static func sendToFlow(_ slug: Slug, target: String, mode: String = "wait", timeout: Double? = nil) -> Action {
        var config: [String: JSONValue] = [
            "target_flow": .string(target),
            "mode": .string(mode),
            "payload": ["from": "{{ flow.slug }}"],
        ]
        if let timeout {
            config["timeout_seconds"] = .number(timeout)
        }
        return action(slug, .sendToFlow, config)
    }
}

/// Yields until `condition` holds (bounded, so a broken test fails instead of hanging).
func eventually(_ condition: () async -> Bool) async -> Bool {
    for _ in 0 ..< 10000 {
        if await condition() {
            return true
        }
        await Task.yield()
    }
    return false
}
