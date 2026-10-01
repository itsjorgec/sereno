// InspectorData — what the inspector loads from the runtime (ADR 0027 §3): the last run's recorded events as
// template samples (PRD §6.1, §11.6 "last input event from the last run"), credential names (never values, ADR
// 0019) and the device list for the pickers. The mapping from a run to samples is pure and tested.

import DeviceKit
import FlowEngine
import FlowServices
import Foundation
import Observation

/// Samples and picker data for the open Flow.
@MainActor
@Observable
final class InspectorData {
    /// Last-run outputs by slug, plus `flow` and `now` (the `TemplateContext.make` samples).
    private(set) var samples: [String: JSONValue] = [:]
    /// The input each action received in that run, by slug.
    private(set) var inputs: [String: JSONValue] = [:]
    /// The run the samples come from; `nil` before any run.
    private(set) var run: SampleRunInfo?
    private(set) var credentialNames: [String] = []
    private(set) var devices: [Device] = []

    /// Reloads everything for `flow` from `runtime` (`nil` in previews leaves the data as is).
    func load(runtime: AppRuntime?, flow: Flow) async {
        guard let runtime else { return }
        if let store = await runtime.secretStore {
            credentialNames = await ((try? store.names()) ?? []).sorted()
        }
        if let hub = await runtime.deviceHub {
            devices = await hub.devices()
        }
        guard let repository = await runtime.runRepository,
              let recent = try? await repository.runs(flowID: flow.id, limit: 20), !recent.isEmpty
        else {
            apply(InspectorSamples(samples: [:], inputs: [:], run: nil))
            return
        }
        var loaded: [(run: Run, executions: [ActionExecution])] = []
        for run in recent {
            if let executions = try? await repository.executions(of: run.id) {
                loaded.append((run, executions))
            }
        }
        let chosen = InspectorSamples.preferredRun(in: loaded)
        guard let chosen else {
            apply(InspectorSamples(samples: [:], inputs: [:], run: nil))
            return
        }
        apply(InspectorSamples.make(run: chosen.run, executions: chosen.executions, flow: flow))
    }

    /// Sets the data directly (previews and tests).
    func apply(_ loaded: InspectorSamples, credentialNames names: [String]? = nil, devices list: [Device]? = nil) {
        samples = loaded.samples
        inputs = loaded.inputs
        run = loaded.run
        if let names {
            credentialNames = names
        }
        if let list {
            devices = list
        }
    }
}

/// One run's recorded events as template samples (PRD §6.1). UIKit-free.
struct InspectorSamples: Sendable, Hashable {
    var samples: [String: JSONValue]
    var inputs: [String: JSONValue]
    var run: SampleRunInfo?

    /// Each execution's output under its slug (the newest attempt wins), its input under `inputs`, and the
    /// `flow` / `now` built-ins as the run saw them.
    static func make(run: Run, executions: [ActionExecution], flow: Flow) -> InspectorSamples {
        var samples: [String: JSONValue] = [:]
        var inputs: [String: JSONValue] = [:]
        for execution in executions.sorted(by: { $0.startedAt < $1.startedAt }) {
            let slug = execution.actionSlug.rawValue
            if let output = execution.output {
                samples[slug] = output
            }
            inputs[slug] = execution.input
        }
        let started = run.startedAt.formatted(.iso8601)
        samples["flow"] = [
            "name": .string(flow.name), "slug": .string(flow.slug.rawValue),
            "run_id": .string(run.id.description), "started_at": .string(started),
        ]
        samples["now"] = .string(started)
        let trigger = executions.first { $0.actionType.isTrigger }
        let triggerName = trigger.flatMap { execution in
            flow.actions.first { $0.id == execution.actionID }?.name ?? execution.actionSlug.rawValue
        }
        return InspectorSamples(
            samples: samples,
            inputs: inputs,
            run: SampleRunInfo(
                runID: run.id, startedAt: run.startedAt, triggerName: triggerName,
                isSynthetic: SyntheticRun.isSynthetic(executions)
            )
        )
    }

    /// The run the samples come from: the newest (`runs` are newest first) with a real trigger event — what
    /// "Test this action" uses too — else the newest synthetic "Run now" one.
    static func preferredRun(
        in runs: [(run: Run, executions: [ActionExecution])]
    ) -> (run: Run, executions: [ActionExecution])? {
        runs.first { !SyntheticRun.isSynthetic($0.executions) } ?? runs.first
    }

    /// The SAMPLE EVENT tree of an action: its context roots that have a sample, in autocomplete order
    /// (`trigger`, upstream nearest first, `flow`, `now`, `env`), credentials only as `•••` placeholders.
    static func sampleEvent(of context: TemplateContext) -> JSONValue {
        var members: [String: JSONValue] = [:]
        for root in context.rootOrder where root != "credentials" && context.hasSample(root) {
            members[root] = context.samples[root]
        }
        if !members.isEmpty, let credentials = context.samples["credentials"],
           credentials.objectValue?.isEmpty == false
        {
            members["credentials"] = credentials
        }
        return .object(members)
    }
}
