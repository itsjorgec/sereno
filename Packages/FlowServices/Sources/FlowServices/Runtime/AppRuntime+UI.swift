// AppRuntime+UI — the runtime API FlowUI drives (slice 6, task 6.6): validation context, manual runs, re-run,
// Test this action, Webhook reconfiguration, retention and settings helpers, Flow list CRUD (ADR 0027 §3,
// DESIGN §8–§10, D-20, D-24).

import DeviceKit
import FlowEngine
import FlowStore
import Foundation

/// Why a UI call could not proceed (in addition to ``AppRuntimeError``).
public enum AppRuntimeUIError: Error, Sendable, Hashable {
    /// The Flow has no enabled trigger to start a run from.
    case noEnabledTrigger(FlowID)
    /// ``AppRuntime/runEnabledFlow(flowID:)`` was asked to run a Flow that is turned off.
    case flowDisabled(FlowID)
    /// `runFlow(flowID:from:)` or `testAction` named an action the Flow does not have.
    case actionNotFound(Slug)
    /// `rerun` named a run the store does not have.
    case runNotFound(RunID)
    /// `rerun` found no trigger event recorded for the run.
    case noTriggerEvent(RunID)
    /// A setting was given a value outside its range; the text says which.
    case invalidValue(String)
    /// `setEnabled` was asked to turn on a Flow whose Webhook path another Flow (any home) uses (ADR 0041 §3).
    case webhookPathTaken(String)
}

/// What ``AppRuntime/testAction(flowID:actionID:input:)`` returns (D-20, D-24). Never stored as an execution.
public struct ActionTestResult: Sendable, Hashable {
    /// Where the input of the test came from (the sheet states it, DESIGN §9).
    public enum InputSource: Sendable, Hashable {
        /// The caller passed the input.
        case provided
        /// The action's last recorded input, from this run.
        case lastRun(RunID)
        /// The action's last recorded input, from a "Run now" run whose trigger event was synthetic (the declared
        /// shape marked `"synthetic": true`); used only when no run with a real trigger event recorded the action.
        case lastRunSynthetic(RunID)
        /// No run recorded the action: a live sample of its trigger (D-45) with `"live_sample": true` — the device's
        /// current value, the schedule's next fire time, an example webhook request.
        case liveSample
        /// No run recorded the action and no live sample could be built: the declared output shape of its predecessor,
        /// `"any"` leaves `null`,
        /// with `"declared_shape": true`.
        case declaredShape

        /// True when the input came from a recorded run (real or synthetic).
        var isRecorded: Bool {
            switch self {
            case .lastRun, .lastRunSynthetic: true
            case .provided, .liveSample, .declaredShape: false
            }
        }
    }

    /// The emitted event; `nil` when the action failed.
    public var output: JSONValue?
    /// The output port (`condition` picks `true` / `false`); `nil` when the action failed.
    public var port: FlowEngine.Port?
    /// The failure, as a run would have recorded it.
    public var error: RunError?
    /// Wall-clock time of the executor call.
    public var durationMilliseconds: Double
    /// The event the action received.
    public var inputUsed: JSONValue
    public var inputSource: InputSource

    /// Creates a result; every field is stated, so a test can build any outcome.
    public init(
        output: JSONValue?,
        port: FlowEngine.Port?,
        error: RunError?,
        durationMilliseconds: Double,
        inputUsed: JSONValue,
        inputSource: InputSource
    ) {
        self.output = output
        self.port = port
        self.error = error
        self.durationMilliseconds = durationMilliseconds
        self.inputUsed = inputUsed
        self.inputSource = inputSource
    }
}

// MARK: - Validation

public extension AppRuntime {
    /// The context `flow.validate(context:)` needs (ADR 0041 §3, §4): whether a location applies to its home (its
    /// own, else Settings › General), the credential names, the slugs of the other Flows in its home, every other
    /// Flow's Webhook paths in any home (`webhook_path_taken`) and each known device's home
    /// (`device_in_other_home`), through `FlowValidationContext.forFlow`. `.unknown` while stopped.
    func validationContext(for flow: Flow) async -> FlowValidationContext {
        guard let system else { return .unknown }
        let hasLocation = await (try? HomeRepository(database: system.database).effectiveLocation(of: flow.homeID))
            .flatMap(\.self) != nil
        let names = await (try? system.secrets.names()) ?? []
        let flows = await (try? system.flows.allFlows()) ?? []
        return await .forFlow(
            flow, among: flows, hasLocation: hasLocation, credentialNames: Set(names),
            deviceHomes: deviceHomes(system)
        )
    }

    /// The pre-homes context, for callers that do not have the Flow yet: whether Settings › General has a location,
    /// the credential names, every stored Flow's slug (all homes) and each device's home. Prefer
    /// ``validationContext(for:)``, which scopes slugs to the Flow's home and checks Webhook paths. `.unknown` while
    /// stopped.
    func validationContext() async -> FlowValidationContext {
        guard let system else { return .unknown }
        let hasLocation = await (try? system.database.location()) != nil
        let names = await (try? system.secrets.names()) ?? []
        let flows = await (try? system.flows.allFlows()) ?? []
        return await FlowValidationContext(
            hasLocation: hasLocation,
            credentialNames: Set(names),
            flowSlugs: Set(flows.map(\.slug)),
            deviceHomes: deviceHomes(system)
        )
    }
}

extension AppRuntime {
    /// Each hub device's home by device id; devices without a home are left out (not judged).
    func deviceHomes(_ system: RuntimeSystem) async -> [String: HomeID] {
        var homes: [String: HomeID] = [:]
        for device in await system.hub.devices() {
            if let home = device.home?.id {
                homes[device.id.rawValue] = home
            }
        }
        return homes
    }
}

// MARK: - Manual runs

public extension AppRuntime {
    /// The toolbar Run (DESIGN §9): starts a run of the stored Flow from its first enabled trigger with a
    /// synthetic event — the trigger type's declared output shape, `"any"` leaves `null`, plus
    /// `"synthetic": true`. The Flow need not be enabled. Returns at once with the queued run's id.
    func runFlow(flowID: FlowID) async throws -> RunID {
        let (system, flow) = try await stored(flowID)
        return try await startSynthetic(flow, in: system)
    }

    /// The status item's "Run Flow ▸" (D-41): the same run as ``runFlow(flowID:)``, but only for a Flow that is
    /// enabled in the store now. The menu lists enabled Flows, refreshed every 2 s, so a stale or forged id for a
    /// Flow turned off since is refused with ``AppRuntimeUIError/flowDisabled(_:)`` and nothing runs.
    func runEnabledFlow(flowID: FlowID) async throws -> RunID {
        let (system, flow) = try await stored(flowID)
        guard flow.enabled else { throw AppRuntimeUIError.flowDisabled(flowID) }
        return try await startSynthetic(flow, in: system)
    }

    private func startSynthetic(_ flow: Flow, in system: RuntimeSystem) async throws -> RunID {
        let trigger = try firstTrigger(of: flow)
        let event = Self.sample(of: trigger, marker: "synthetic")
        return try await system.coordinator.start(flow: flow, trigger: trigger, event: event)
    }

    /// "Run from here" (DESIGN §5 node menu): starts a run that executes `actionSlug` and everything after it.
    ///
    /// The coordinator only starts runs at a trigger, whose execution is synthetic and whose output is the
    /// event. So the run is of a copy of the Flow in which the first enabled trigger feeds `actionSlug`
    /// directly: the event is the action's last recorded input (most recent run that executed it), else the
    /// declared shape of its predecessor with `"synthetic": true`. Caveats, all engine-side: the trigger
    /// execution in the run history shows that event as the trigger's output, `{{ trigger.* }}` and upstream
    /// slugs in templates resolve against it rather than the original path, and other actions' edges from the
    /// trigger are not followed. Choosing a trigger as `actionSlug` is the same as ``runFlow(flowID:)`` from
    /// that trigger.
    func runFlow(flowID: FlowID, from actionSlug: Slug) async throws -> RunID {
        let (system, flow) = try await stored(flowID)
        guard let action = flow.action(actionSlug) else { throw AppRuntimeUIError.actionNotFound(actionSlug) }
        if action.isTrigger {
            return try await system.coordinator.start(
                flow: flow, trigger: action, event: Self.sample(of: action, marker: "synthetic")
            )
        }
        let trigger = try firstTrigger(of: flow)
        let event: JSONValue = if let recorded = await lastRun(of: flow, containing: action.id, in: system),
                                  let execution = recorded.executions.last(where: { $0.actionID == action.id })
        {
            execution.input
        } else {
            declaredInput(for: action, in: flow, marker: "synthetic")
        }
        var detour = flow
        detour.edges = flow.edges.filter { $0.from != trigger.slug } + [Edge(from: trigger.slug, to: action.slug)]
        // Stamped so the runs drawer can label the row "Run from <action>" (the trigger did not really fire).
        var stamped = event
        if case var .object(members) = stamped {
            members["run_from"] = .string(action.slug.rawValue)
            stamped = .object(members)
        }
        return try await system.coordinator.start(flow: detour, trigger: trigger, event: stamped)
    }

    /// "Re-run with this event" (DESIGN §9): a new run of the run's Flow at its current version, from the same
    /// trigger when it still exists and is enabled (else the first enabled trigger), with a clone of the event
    /// the original trigger received.
    func rerun(runID: RunID) async throws -> RunID {
        guard let system else { throw AppRuntimeError.notRunning }
        guard let run = try await system.runs.run(id: runID) else { throw AppRuntimeUIError.runNotFound(runID) }
        let executions = try await system.runs.executions(of: runID)
        let original = executions.first { $0.actionID == run.triggerActionID && $0.parentExecutionID == nil }
            ?? executions.first { $0.actionType.isTrigger && $0.parentExecutionID == nil }
        guard let original else { throw AppRuntimeUIError.noTriggerEvent(runID) }
        let (_, flow) = try await stored(run.flowID)
        let trigger = try flow.actions.first { $0.id == original.actionID && $0.isTrigger && $0.enabled }
            ?? firstTrigger(of: flow)
        return try await system.coordinator.start(flow: flow, trigger: trigger, event: original.input)
    }

    private func stored(_ flowID: FlowID) async throws -> (RuntimeSystem, Flow) {
        guard let system else { throw AppRuntimeError.notRunning }
        guard let flow = try await system.flows.flow(id: flowID) else { throw AppRuntimeError.flowNotFound(flowID) }
        return (system, flow)
    }

    private func firstTrigger(of flow: Flow) throws -> Action {
        guard let trigger = flow.actions.first(where: { $0.isTrigger && $0.enabled }) else {
            throw AppRuntimeUIError.noEnabledTrigger(flow.id)
        }
        return trigger
    }
}

// MARK: - Test this action

public extension AppRuntime {
    /// "Test this action" (D-20, D-24; DESIGN §8): runs the action's one executor once, with a context
    /// assembled as the runner does, and returns the result. **Test is not Run**: nothing is recorded — no
    /// run, no execution, no events.
    ///
    /// Effects are real: Store writes its row, Notify shows its notification, HTTP Request sends its request,
    /// Device Action writes the device, and Send to Flow starts a real child run of the target (in `wait`
    /// mode the test waits for it and emits its return value). The child run is recorded like any run.
    ///
    /// Input: `input` when given; else the action's last recorded input; else the declared shape of its
    /// predecessor. Context: `trigger` and the upstream slugs' outputs come from the most recent run that
    /// executed the action (else the most recent run of the Flow, else declared shapes) — except that an input
    /// that is provided or declared stands in for the predecessor's output, and for `trigger` when the predecessor
    /// is a trigger; `flow`, `now`, `env`
    /// and `credentials` (placeholders) as in a run. The action's `timeout_seconds` applies, except for Delay.
    /// A trigger has no executor: its test output is its input. A runtime that is stopped, or a missing Flow
    /// or action, reports an error result (`not_running`, `flow_not_found`, `action_not_found`).
    func testAction(flowID: FlowID, actionID: ActionID, input: JSONValue? = nil) async -> ActionTestResult {
        guard let system else { return Self.failed("not_running", "The runtime is not running.") }
        guard let flow = try? await system.flows.flow(id: flowID) else {
            return Self.failed("flow_not_found", "The Flow no longer exists.")
        }
        guard let action = flow.actions.first(where: { $0.id == actionID }) else {
            return Self.failed("action_not_found", "The action is not in this Flow.")
        }
        let recorded = await lastRun(of: flow, containing: actionID, in: system)
        let history = if let recorded {
            recorded
        } else {
            await lastRun(of: flow, containing: nil, in: system)
        }
        let (event, source) = await testInput(
            provided: input, recorded: recorded, action: action, in: flow, system: system
        )
        let started = await clock.now
        let run = Run(flowID: flow.id, flowVersion: flow.version, startedAt: started)
        var context = await testContext(
            flow: flow, action: action, run: run, history: history, system: system
        )
        if !source.isRecorded {
            // The event did not come from a recorded run, so it stands for what reaches the action: the
            // predecessor's output, and the trigger's when the predecessor is the trigger.
            for edge in flow.graph.incomingEdges(to: action.slug) {
                guard let predecessor = flow.action(edge.from) else { continue }
                context[predecessor.slug.rawValue] = event
                if predecessor.isTrigger {
                    context["trigger"] = event
                }
            }
        }
        let executionInput = ExecutionInput(
            flow: flow, action: action, event: event, context: context, run: run, attempt: 1
        )
        let wall = ContinuousClock.now
        var result = await execute(action, executionInput, system: system)
        let elapsed = ContinuousClock.now - wall
        result.durationMilliseconds = Double(elapsed.components.seconds) * 1000
            + Double(elapsed.components.attoseconds) / 1e15
        result.inputUsed = event
        result.inputSource = source
        return result
    }
}

private extension AppRuntime {
    struct RecordedRun {
        var run: Run
        var executions: [ActionExecution]

        var isSynthetic: Bool {
            SyntheticRun.isSynthetic(executions)
        }
    }

    /// The event a test uses: the provided one, else the action's last recorded input (a real trigger event
    /// preferred over a "Run now" one, which `lastRun` already orders), else a live sample of the trigger, else the
    /// declared shape.
    func testInput(
        provided: JSONValue?, recorded: RecordedRun?, action: Action, in flow: Flow, system: RuntimeSystem
    ) async -> (JSONValue, ActionTestResult.InputSource) {
        if let provided {
            return (provided, .provided)
        }
        if let recorded, let last = recorded.executions.last(where: { $0.actionID == action.id }) {
            return (last.input, recorded.isSynthetic ? .lastRunSynthetic(recorded.run.id) : .lastRun(recorded.run.id))
        }
        if let live = await liveSampleInput(for: action, in: flow, system: system) {
            return (live, .liveSample)
        }
        return (declaredInput(for: action, in: flow, marker: "declared_shape"), .declaredShape)
    }

    static func failed(_ code: String, _ message: String) -> ActionTestResult {
        ActionTestResult(
            output: nil,
            port: nil,
            error: RunError(code: code, message: message),
            durationMilliseconds: 0,
            inputUsed: .null,
            inputSource: .declaredShape
        )
    }

    /// The newest of the Flow's last 20 runs that executed `actionID` (any execution when `nil`), preferring runs
    /// whose trigger event was real over "Run now" runs (synthetic trigger event); a synthetic one is the fallback.
    func lastRun(of flow: Flow, containing actionID: ActionID?, in system: RuntimeSystem) async -> RecordedRun? {
        let runs = await (try? system.runs.runs(flowID: flow.id, limit: 20)) ?? []
        var synthetic: RecordedRun?
        for run in runs {
            let executions = await (try? system.runs.executions(of: run.id)) ?? []
            guard actionID.map({ id in executions.contains { $0.actionID == id } }) ?? !executions.isEmpty else {
                continue
            }
            let recorded = RecordedRun(run: run, executions: executions)
            if !recorded.isSynthetic {
                return recorded
            }
            synthetic = synthetic ?? recorded
        }
        return synthetic
    }

    /// The declared output shape of `action` with its config (ADR 0033 §3: a `get` emits readings, a Store with
    /// `each` adds `row_ids`) as a sample event: `"any"` leaves are `null`, other leaves keep their type name, a
    /// reading's `error` is `null` (``readingErrorsNulled(_:)``); an object also gets `marker: true`.
    static func sample(of action: Action, marker: String) -> JSONValue {
        let shape = unknownsNulled(readingErrorsNulled(ActionConfigs.declaredOutputShape(for: action)))
        guard case var .object(members) = shape else { return shape }
        members[marker] = .bool(true)
        return .object(members)
    }

    /// Every `get` reading in `shape` with `error: null`. The declared reading shape keeps `error` as an object so
    /// the autocomplete offers `error.code` and `error.message`, but the shape language has no "object or null",
    /// and a sample stands for a successful reading, whose `error` is `null`: with the object, a Test run on the
    /// declared shape would see every reading as failed (`{{ x.error }}` truthy).
    static func readingErrorsNulled(_ shape: JSONValue) -> JSONValue {
        switch shape {
        case let .object(members) where shape == DeviceActionConfig.readingShape:
            .object(members.merging(["error": .null]) { $1 })
        case let .array(elements): .array(elements.map(readingErrorsNulled))
        case let .object(members): .object(members.mapValues(readingErrorsNulled))
        case .null, .bool, .number, .string: shape
        }
    }

    static func unknownsNulled(_ shape: JSONValue) -> JSONValue {
        switch shape {
        case let .string(text): text == "any" ? .null : shape
        case let .array(elements): .array(elements.map(unknownsNulled))
        case let .object(members): .object(members.mapValues(unknownsNulled))
        case .null, .bool, .number: shape
        }
    }

    /// The sample of what reaches `action`: its first predecessor's declared output, else (for a trigger or an
    /// orphan) the Flow's first trigger's.
    func declaredInput(for action: Action, in flow: Flow, marker: String) -> JSONValue {
        if action.isTrigger {
            return Self.sample(of: action, marker: marker)
        }
        if let edge = flow.graph.incomingEdges(to: action.slug).first, let source = flow.action(edge.from) {
            return Self.sample(of: source, marker: marker)
        }
        if let trigger = flow.actions.first(where: \.isTrigger) {
            return Self.sample(of: trigger, marker: marker)
        }
        return .null
    }

    /// The PRD §6.1 context a run would give `action` (ADR 0023 §2): upstream outputs by slug, then `trigger`,
    /// `flow`, `now`, `env`, `credentials`.
    func testContext(
        flow: Flow,
        action: Action,
        run: Run,
        history: RecordedRun?,
        system: RuntimeSystem
    ) async -> [String: JSONValue] {
        let now = run.startedAt
        let ancestors = Set(flow.graph.ancestors(of: action.slug))
        var context: [String: JSONValue] = [:]
        for slug in ancestors {
            if let upstream = flow.action(slug) {
                context[slug.rawValue] = Self.sample(of: upstream, marker: "declared_shape")
            }
        }
        var trigger = flow.actions.first(where: \.isTrigger).map { Self.sample(of: $0, marker: "declared_shape") }
            ?? .null
        if let history {
            for execution in history.executions where ancestors.contains(execution.actionSlug) {
                if execution.status == .succeeded, let output = execution.output {
                    context[execution.actionSlug.rawValue] = output
                }
            }
            if let recorded = history.executions
                .first(where: { $0.actionType.isTrigger && $0.parentExecutionID == nil })
            {
                trigger = recorded.input
            }
        }
        context["trigger"] = trigger
        let environment = RuntimeEnvironment(
            location: SettingsLocationProvider(database: system.database),
            secrets: system.secrets,
            homes: HomeRepository(database: system.database)
        )
        var homeName: String?
        if let home = flow.homeID {
            homeName = await environment.homeName(of: home)
        }
        context["flow"] = [
            "name": .string(flow.name),
            "slug": .string(flow.slug.rawValue),
            "home": homeName.map(JSONValue.string) ?? .null,
            "home_id": flow.homeID.map { .string($0.rawValue) } ?? .null,
            "run_id": .string(run.id.description),
            "started_at": .string(now.formatted(Date.ISO8601FormatStyle())),
        ]
        context["now"] = .string(now.formatted(Date.ISO8601FormatStyle()))
        context["env"] = await environment.environment(at: now, home: flow.homeID)
        let names = await environment.credentialNames()
        context["credentials"] = .object(Dictionary(
            names.map { ($0, CredentialPlaceholder.placeholder(for: $0)) },
            uniquingKeysWith: { first, _ in first }
        ))
        return context
    }

    /// One executor call under the action's timeout, mapped to a result like the runner maps an attempt. Delay and
    /// Run Command bound their own time (`ActionType.boundsOwnTime`, ADR 0042 §6), so they are not raced.
    func execute(_ action: Action, _ input: ExecutionInput, system: RuntimeSystem) async -> ActionTestResult {
        func outcome(_ result: ExecutionResult?, _ error: RunError?) -> ActionTestResult {
            ActionTestResult(
                output: result?.output,
                port: result?.port,
                error: error,
                durationMilliseconds: 0,
                inputUsed: input.event,
                inputSource: .provided
            )
        }
        if action.isTrigger {
            return outcome(ExecutionResult(output: input.event), nil)
        }
        guard let executor = testExecutors(system)[action.type] else {
            return outcome(nil, RunError(
                code: ActionError.RunnerCode.executorUnavailable,
                message: "No executor is available for \(action.type.label) actions.",
                action: action.slug
            ))
        }
        let seconds = action.timeoutSeconds > 0 ? action.timeoutSeconds : Action.defaultTimeoutSeconds
        let deadline = action.type.boundsOwnTime ? nil : input.run.startedAt.addingTimeInterval(seconds)
        do {
            guard let result = try await Self.race(executor, input, deadline: deadline, clock: clock) else {
                return outcome(nil, RunError(
                    code: ActionError.RunnerCode.timeout,
                    message: "The action did not finish within \(Int(seconds)) s.",
                    action: action.slug
                ))
            }
            return outcome(result, nil)
        } catch {
            return outcome(nil, Self.runError(error, action: action.slug))
        }
    }

    /// The executors a run uses (the runtime's own table, ADR 0023 §5) plus Send to Flow, which the coordinator
    /// normally attaches.
    func testExecutors(_ system: RuntimeSystem) -> ActionExecutors {
        var executors = executors(database: system.database, hub: system.hub, secrets: system.secrets)
        executors.register(SendToFlowExecutor(coordinator: system.coordinator), for: .sendToFlow)
        // Test never sends a question (D-143 "Preview · not sent").
        executors.register(
            ApprovalPreviewExecutor(channels: ApprovalChannelRepository(database: system.database), clock: clock),
            for: .approval
        )
        return executors
    }

    static func race(
        _ executor: any ActionExecutor,
        _ input: ExecutionInput,
        deadline: Date?,
        clock: any SchedulerClock
    ) async throws -> ExecutionResult? {
        guard let deadline else { return try await executor.execute(input) }
        return try await withThrowingTaskGroup(of: ExecutionResult?.self, returning: ExecutionResult?.self) { group in
            group.addTask { try await executor.execute(input) }
            group.addTask {
                try await clock.sleep(until: deadline)
                return nil
            }
            defer { group.cancelAll() }
            guard let first = try await group.next() else { return nil }
            return first
        }
    }

    /// Mirrors the runner's error mapping (`RunExecution.runError`, ADR 0023 §3), which is internal to FlowEngine.
    static func runError(_ error: any Error, action: Slug) -> RunError {
        switch error {
        case let error as ActionError:
            RunError(code: error.code, message: error.message, action: action, details: error.details)
        case let error as TemplateError:
            RunError(
                code: ActionError.RunnerCode.templateError,
                message: "\(error.message) (at \(error.range.start)–\(error.range.end))",
                action: action
            )
        case is CancellationError:
            RunError(code: ActionError.RunnerCode.cancelled, message: "The action was cancelled.", action: action)
        default:
            RunError(
                code: ActionError.RunnerCode.executorFailed,
                message: "The executor failed with \(type(of: error)).",
                action: action
            )
        }
    }
}

/// Which recorded runs started from a synthetic event ("Run now": the declared shape with `"synthetic": true`).
public enum SyntheticRun {
    /// True when the run's trigger execution (the one with no parent) carries `"synthetic": true`.
    public static func isSynthetic(_ executions: [ActionExecution]) -> Bool {
        guard let trigger = executions.first(where: { $0.parentExecutionID == nil }) else { return false }
        return (trigger.output ?? trigger.input)["synthetic"]?.boolValue == true
    }
}
