// InspectorData — what the inspector loads from the runtime (ADR 0027 §3): the last run's recorded events as
// template samples (PRD §6.1, §11.6 "last input event from the last run"), credential names (never values, ADR
// 0019) and the device list for the pickers. The mapping from a run to samples is pure and tested.

import DeviceKit
import FlowEngine
import FlowServices
import Foundation
import Observation

/// Looks up the last name a device had before it left the Home (D-94), by its stored id.
typealias LastKnownDeviceName = @Sendable (String) async -> String?

/// Samples and picker data for the open Flow.
///
/// The device list follows the hub the way `DevicesModel` does (one subscription, then events), but publishes
/// only what the form shows. `devices` changes on a rename, a room or type change, reachability, an added or
/// removed device, coalesced over ``coalesce``; a state change (a sensor reading) never touches it, so it never
/// rebuilds the inspector. Live readings go to ``feed``, and only while an open picker watches it.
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
    /// The Home's devices for the form: names, rooms, types, capabilities, reachability. Values are as of the
    /// last structural change; live ones are in ``feed``. Empty until HomeKit has connected.
    private(set) var devices: [Device] = []
    /// The last name of each device that left the Home while it was known, by stored id (D-94).
    private(set) var knownNames: [String: String] = [:]
    /// Live values for an open device picker (D-88).
    let feed = InspectorDeviceFeed()

    /// HOOK(device-log, D-94): the device event log's last name for a device that is no longer in this Home.
    /// `nil` tonight; the device-log data API sets it (one FlowStore read per missing device id of the open Flow).
    @ObservationIgnored var lastKnownName: LastKnownDeviceName?

    @ObservationIgnored private var live: [DeviceID: Device] = [:]
    @ObservationIgnored private var directoryDirty = false
    @ObservationIgnored private var feedDirty = false
    @ObservationIgnored private var publishTask: Task<Void, Never>?
    @ObservationIgnored private let coalesce: Duration

    /// `coalesce` is how long a burst of device events (HomeKit's first connect, a scene) gathers before one
    /// publish.
    init(coalesce: Duration = .milliseconds(150)) {
        self.coalesce = coalesce
        feed.onWatch = { [weak self] in self?.publishFeed() }
    }

    /// Reloads everything for `flow` from `runtime` (`nil` in previews leaves the data as is), then follows the
    /// hub's device events until the calling task is cancelled (the inspector's `.task`).
    func load(runtime: AppRuntime?, flow: Flow) async {
        guard let runtime else { return }
        if let store = await runtime.secretStore {
            credentialNames = await ((try? store.names()) ?? []).sorted()
        }
        let hub = await runtime.deviceHub
        // Subscribe before listing so no change between the two is lost.
        let stream = await hub?.events()
        if let hub {
            await replace(hub.devices())
        }
        await resolveLastKnownNames(for: flow)
        await loadSamples(runtime: runtime, flow: flow)
        if let stream {
            await follow(stream)
        }
    }

    private func loadSamples(runtime: AppRuntime, flow: Flow) async {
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
            replace(list)
        }
    }

    // MARK: - Following the hub

    /// Handles `stream`'s events until it ends or the calling task is cancelled.
    func follow(_ stream: AsyncStream<DeviceEvent>) async {
        for await event in stream {
            guard !Task.isCancelled else { break }
            handle(event)
        }
        publishTask?.cancel()
        publishTask = nil
    }

    /// Sets the whole list and publishes at once (the first load, previews, tests).
    func replace(_ list: [Device]) {
        live = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        directoryDirty = true
        flush()
    }

    /// One hub event. A state change costs a dictionary write, plus a coalesced feed publish while a picker is
    /// open; everything else schedules one coalesced publish of `devices`.
    func handle(_ event: DeviceEvent) {
        switch event {
        case let .stateChanged(id, capability, value, _, at):
            guard live[id] != nil else { return }
            live[id]?.state[capability.stringValue] = value
            live[id]?.lastSeen = at
            guard feed.isWatched else { return }
            feedDirty = true
        case let .reachabilityChanged(id, reachable, at):
            guard live[id] != nil else { return }
            live[id]?.reachable = reachable
            live[id]?.lastSeen = at
            directoryDirty = true
        case let .deviceAdded(device):
            live[device.id] = device
            directoryDirty = true
        case let .deviceRemoved(id):
            guard let gone = live.removeValue(forKey: id) else { return }
            knownNames[id.rawValue] = gone.name
            directoryDirty = true
        case .backendStateChanged:
            return
        }
        schedulePublish()
    }

    /// Publishes whatever is pending now (the end of a coalescing window; tests).
    func flush() {
        publishTask?.cancel()
        publishTask = nil
        let list = live.values.sorted { $0.id.rawValue < $1.id.rawValue }
        if directoryDirty {
            directoryDirty = false
            if list != devices {
                devices = list
            }
            // A device that comes back is no longer "left this Home".
            let back = knownNames.keys.filter { key in DeviceID(rawValue: key).map { live[$0] != nil } ?? false }
            for key in back {
                knownNames[key] = nil
            }
            feedDirty = true
        }
        if feedDirty {
            feedDirty = false
            if feed.isWatched {
                feed.publish(list)
            }
        }
    }

    private func schedulePublish() {
        guard publishTask == nil else { return }
        publishTask = Task { [weak self, coalesce] in
            try? await Task.sleep(for: coalesce)
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// A picker started watching: it gets the live list at once.
    private func publishFeed() {
        feed.publish(live.values.sorted { $0.id.rawValue < $1.id.rawValue })
    }

    /// Asks the hook for the last name of each device the Flow names that the loaded Home does not have.
    func resolveLastKnownNames(for flow: Flow) async {
        guard let lastKnownName, !live.isEmpty else { return }
        let ids = Set(flow.actions.flatMap { InspectorFieldCoding.deviceIDs(in: $0.config) })
        for id in ids.sorted() where knownNames[id] == nil {
            guard let deviceID = DeviceID(rawValue: id), live[deviceID] == nil else { continue }
            if let name = await lastKnownName(id) {
                knownNames[id] = name
            }
        }
    }
}

/// The live device list behind an open device picker (D-88): readings, reachability and names as they change,
/// coalesced by `InspectorData`. It is published only while a picker watches it, and only the picker's list reads
/// it, so a sensor reading never rebuilds the form.
@MainActor
@Observable
final class InspectorDeviceFeed {
    private(set) var devices: [Device] = []
    @ObservationIgnored private var watchers = 0
    @ObservationIgnored var onWatch: (@MainActor () -> Void)?

    var isWatched: Bool {
        watchers > 0
    }

    /// An open picker starts watching (its list appeared).
    func watch() {
        watchers += 1
        if watchers == 1 {
            onWatch?()
        }
    }

    /// The picker closed.
    func unwatch() {
        watchers = max(0, watchers - 1)
    }

    func publish(_ list: [Device]) {
        if list != devices {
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
