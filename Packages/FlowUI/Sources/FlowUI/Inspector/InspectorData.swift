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

/// The device event log's newest change per capability of each device (`AppRuntime.lastChanges(for:)`, the
/// batch form); `nil` while the log is off or the runtime is stopped (D-90).
typealias DeviceLastChangesSource = @Sendable ([DeviceID]) async -> [DeviceID: DeviceLastChanges]?

/// Samples and picker data for the open Flow.
///
/// The device list follows the hub the way `DevicesModel` does (one subscription, then events), but publishes
/// only what the form shows. `devices` changes on a rename, a room or type change, reachability, an added or
/// removed device, coalesced over ``coalesce``; a state change (a sensor reading) never touches it, so it never
/// rebuilds the inspector. Live readings go to ``feed``, and only while an open picker watches it; the chosen
/// device's chosen capability goes to ``nowFeed`` while the Capability field's "Now" line, the "Set to" mark (D-91)
/// or the "Fires when" sentence (D-92) shows, published only when the value it shows changes.
@MainActor
@Observable
final class InspectorData {
    /// Last-run outputs by slug, plus `flow` and `now` (the `TemplateContext.make` samples); a test request chosen
    /// as the Webhook trigger's sample replaces that trigger's output here, in memory (ADR 0046 §8).
    private(set) var samples: [String: JSONValue] = [:]
    /// The last run's samples before a test request is laid over them.
    @ObservationIgnored private var runSamples: [String: JSONValue] = [:]
    /// The test request SAMPLE EVENT shows for the trigger, if one was chosen (D-180).
    private(set) var testSample: WebhookChosenSample?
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
    /// The Home has answered: HomeKit connected (an empty Home included) or refused access. Until then an empty
    /// ``devices`` means "Loading devices…"; after, a stored device the list lacks is no longer in this Home.
    private(set) var isHomeLoaded = false
    /// Live values for an open device or capability picker (D-88, D-89).
    let feed = InspectorDeviceFeed()
    /// The chosen capability's live value for the "Now" line (D-90).
    let nowFeed = InspectorNowFeed()

    /// The device cache's last name for a device that is no longer in this Home (D-94): one FlowStore read per
    /// missing device id of the open Flow. ``load(runtime:flow:)`` sets it from `AppRuntime.lastKnownDeviceName`
    /// when nothing else has (tests set their own).
    @ObservationIgnored var lastKnownName: LastKnownDeviceName?
    /// The log's last changes for the "Now" line; set from the runtime by ``load(runtime:flow:)`` like
    /// ``lastKnownName``.
    @ObservationIgnored var lastChanges: DeviceLastChangesSource?

    @ObservationIgnored private var live: [DeviceID: Device] = [:]
    /// The open Flow's home (ADR 0041 §4): the pickers offer its devices only. `nil` offers every device.
    @ObservationIgnored var homeScope: HomeID?
    /// Devices the Flow already names, kept whatever their home so a step naming a device of another home shows its
    /// name and the D-161 warning instead of "not in this Home".
    @ObservationIgnored var namedDevices: Set<String> = []
    @ObservationIgnored private var liveHomeLoaded = false
    @ObservationIgnored private var directoryDirty = false
    @ObservationIgnored private var feedDirty = false
    @ObservationIgnored private var nowDirty = false
    /// Changes seen live for a followed (device, capability), so "changed" moves without asking the log again.
    @ObservationIgnored private var liveChangedAt: [NowChangeKey: Date] = [:]
    /// The devices each followed key last asked the log about; the log is asked again when they change.
    @ObservationIgnored private var askedLog: [CapabilityNowKey: Set<DeviceID>] = [:]
    @ObservationIgnored private var logTasks: [CapabilityNowKey: Task<Void, Never>] = [:]
    @ObservationIgnored private var publishTask: Task<Void, Never>?
    @ObservationIgnored private let coalesce: Duration

    /// `coalesce` is how long a burst of device events (HomeKit's first connect, a scene) gathers before one
    /// publish.
    init(coalesce: Duration = .milliseconds(150)) {
        self.coalesce = coalesce
        feed.onWatch = { [weak self] in self?.publishFeed() }
        nowFeed.onWatch = { [weak self] key in self?.startFollowing(key) }
        nowFeed.onUnwatch = { [weak self] key in self?.stopFollowing(key) }
    }

    /// Reloads everything for `flow` from `runtime` (`nil` in previews leaves the data as is), then follows the
    /// hub's device events until the calling task is cancelled (the inspector's `.task`).
    func load(runtime: AppRuntime?, flow: Flow) async {
        guard let runtime else { return }
        homeScope = flow.homeID
        namedDevices = Set(flow.actions.flatMap { InspectorFieldCoding.deviceIDs(in: $0.config) })
        if lastKnownName == nil {
            lastKnownName = { [runtime] id in
                guard let device = DeviceID(rawValue: id) else { return nil }
                return await runtime.lastKnownDeviceName(device)
            }
        }
        if lastChanges == nil {
            lastChanges = { [runtime] devices in try? await runtime.lastChanges(for: devices) }
        }
        if let store = await runtime.secretStore {
            credentialNames = await ((try? store.names()) ?? []).sorted()
        }
        let hub = await runtime.deviceHub
        // Subscribe before listing so no change between the two is lost.
        let stream = await hub?.events()
        if let hub {
            if await HomeAnswer.hasAnswered(hub) {
                liveHomeLoaded = true
            }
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
        var homeName: String?
        if let home = flow.homeID {
            homeName = await runtime.status.homes.first { $0.id == home }?.name
        }
        apply(InspectorSamples.make(run: chosen.run, executions: chosen.executions, flow: flow, homeName: homeName))
    }

    /// Sets the data directly (previews and tests).
    func apply(_ loaded: InspectorSamples, credentialNames names: [String]? = nil, devices list: [Device]? = nil) {
        runSamples = loaded.samples
        publishSamples()
        inputs = loaded.inputs
        run = loaded.run
        if let names {
            credentialNames = names
        }
        if let list {
            replace(list)
        }
    }

    /// Lays a chosen test request over the last run's trigger output, or (`nil`) returns to the last run.
    func setTestSample(_ sample: WebhookChosenSample?) {
        guard sample != testSample else { return }
        testSample = sample
        publishSamples()
    }

    private func publishSamples() {
        var next = runSamples
        if let testSample {
            next[testSample.slug.rawValue] = testSample.event
        }
        if next != samples {
            samples = next
        }
    }

    // MARK: - Following the hub

    /// Handles `stream`'s events until it ends or the calling task is cancelled. The log reads of the "Now" lines
    /// are left running: they belong to the lines (``stopFollowing(_:)`` cancels them), not to the stream, and the
    /// next load asks the log only for a set of devices it has not asked about, so a read cancelled here would
    /// leave "changed … ago" missing until the line is shown again.
    func follow(_ stream: AsyncStream<DeviceEvent>) async {
        for await event in stream {
            guard !Task.isCancelled else { break }
            handle(event)
        }
        publishTask?.cancel()
        publishTask = nil
    }

    /// Whether a backend in `state` has answered for the Home (the shared rule, ``HomeAnswer``).
    nonisolated static func hasAnswered(_ state: BackendState?, failed: Bool) -> Bool {
        HomeAnswer.hasAnswered(state, failed: failed)
    }

    /// Sets the whole list and publishes at once (the first load, previews, tests).
    func replace(_ list: [Device]) {
        live = Dictionary(list.filter(offers).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        directoryDirty = true
        flush()
    }

    /// One hub event. A state change costs a dictionary write and a check against the followed "Now" keys, plus a
    /// coalesced publish while a picker is open or the change is the one a "Now" line shows; everything else
    /// schedules one coalesced publish of `devices`.
    func handle(_ event: DeviceEvent) {
        switch event {
        case let .stateChanged(id, capability, value, _, at):
            guard stateChanged(id, capability, value, at: at) else { return }
        case let .reachabilityChanged(id, reachable, at):
            guard live[id] != nil else { return }
            live[id]?.reachable = reachable
            live[id]?.lastSeen = at
            directoryDirty = true
        case let .deviceAdded(device):
            guard offers(device) else { return }
            live[device.id] = device
            directoryDirty = true
        case let .deviceRemoved(id):
            guard let gone = live.removeValue(forKey: id) else { return }
            knownNames[id.rawValue] = gone.name
            directoryDirty = true
        case let .backendStateChanged(_, state):
            guard !liveHomeLoaded, HomeAnswer.hasAnswered(after: state) else { return }
            liveHomeLoaded = true
            directoryDirty = true
        }
        schedulePublish()
    }

    /// Whether the form lists `device`: in the Flow's home (or without a home), or already named by the Flow.
    func offers(_ device: Device) -> Bool {
        HomeScope.contains(device.home?.id, scope: homeScope) || namedDevices.contains(device.id.rawValue)
    }

    /// Writes one reading into the live list; whether a publish is due (an open picker, or the reading a shown
    /// "Now" line follows).
    private func stateChanged(_ id: DeviceID, _ capability: Capability, _ value: JSONValue, at: Date) -> Bool {
        guard let before = live[id] else { return false }
        live[id]?.state[capability.stringValue] = value
        live[id]?.lastSeen = at
        if nowFeed.follows(id, capability) {
            if before.value(of: capability) != value {
                liveChangedAt[NowChangeKey(device: id, capability: capability)] = at
            }
            nowDirty = true
        }
        if feed.isWatched {
            feedDirty = true
        }
        return feedDirty || nowDirty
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
            if liveHomeLoaded != isHomeLoaded {
                isHomeLoaded = liveHomeLoaded
            }
            // A device that comes back is no longer "left this Home".
            let back = knownNames.keys.filter { key in DeviceID(rawValue: key).map { live[$0] != nil } ?? false }
            for key in back {
                knownNames[key] = nil
            }
            feedDirty = true
            nowDirty = true
        }
        if feedDirty {
            feedDirty = false
            if feed.isWatched {
                feed.publish(list)
            }
        }
        if nowDirty {
            nowDirty = false
            for key in nowFeed.followed {
                nowFeed.publish(snapshot(for: key, in: list), for: key)
                askLogIfNeeded(key)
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

    // MARK: - The "Now" line (D-90)

    private func snapshot(for key: CapabilityNowKey, in list: [Device]) -> CapabilityNowSnapshot {
        var changed: [DeviceID: Date] = [:]
        for (change, date) in liveChangedAt where change.capability == key.capability {
            changed[change.device] = date
        }
        // `liveHomeLoaded`, not `isHomeLoaded`: the published flag lags until the next flush, the live one is the
        // same `HomeAnswer` rule the device picker and the canvas use.
        return CapabilityNowSnapshot.make(
            key: key, devices: list, liveChangedAt: changed, homeAnswered: liveHomeLoaded
        )
    }

    /// A "Now" line started showing `key`: its snapshot at once, then the log's answer.
    private func startFollowing(_ key: CapabilityNowKey) {
        nowFeed.publish(snapshot(for: key, in: sortedLive), for: key)
        askLogIfNeeded(key)
    }

    private func stopFollowing(_ key: CapabilityNowKey) {
        logTasks.removeValue(forKey: key)?.cancel()
        askedLog[key] = nil
        let followed = nowFeed.followed
        liveChangedAt = liveChangedAt.filter { change, _ in
            followed.contains { $0.capability == change.capability }
        }
    }

    /// Asks the log once per set of covered devices (the Home loading, a device added to "Any device").
    private func askLogIfNeeded(_ key: CapabilityNowKey) {
        let devices = Set(nowFeed.snapshots[key]?.entries.map(\.device) ?? [])
        guard askedLog[key] != devices else { return }
        askedLog[key] = devices
        guard let lastChanges, !devices.isEmpty else {
            nowFeed.setLog(lastChanges == nil ? .off : .pending, for: key)
            return
        }
        if nowFeed.logs[key] == nil {
            nowFeed.setLog(.pending, for: key)
        }
        logTasks[key]?.cancel()
        let ids = devices.sorted { $0.rawValue < $1.rawValue }
        logTasks[key] = Task { [weak self] in
            let answer = await lastChanges(ids)
            guard !Task.isCancelled, let self else { return }
            nowFeed.setLog(answer.map(CapabilityNowLog.loaded) ?? .off, for: key)
            logTasks[key] = nil
        }
    }

    private var sortedLive: [Device] {
        live.values.sorted { $0.id.rawValue < $1.id.rawValue }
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

/// A followed (device, capability) whose change was seen live.
private struct NowChangeKey: Hashable {
    var device: DeviceID
    var capability: Capability
}

/// The live values behind the Capability field's "Now" line (D-90), coalesced by `InspectorData`. A line watches
/// its key while it shows (so while the inspector shows the field); a snapshot is published only when it differs
/// from the last one, and only the line reads it, so a sensor reading never rebuilds the form.
@MainActor
@Observable
final class InspectorNowFeed {
    private(set) var snapshots: [CapabilityNowKey: CapabilityNowSnapshot] = [:]
    private(set) var logs: [CapabilityNowKey: CapabilityNowLog] = [:]
    @ObservationIgnored private var watchers: [CapabilityNowKey: Int] = [:]
    @ObservationIgnored var onWatch: (@MainActor (CapabilityNowKey) -> Void)?
    @ObservationIgnored var onUnwatch: (@MainActor (CapabilityNowKey) -> Void)?

    /// The keys some line shows now.
    var followed: [CapabilityNowKey] {
        Array(watchers.keys)
    }

    /// Whether a state change of `capability` on `device` moves a shown line: one comparison per shown key.
    func follows(_ device: DeviceID, _ capability: Capability) -> Bool {
        watchers.keys.contains { $0.follows(device, capability) }
    }

    func watch(_ key: CapabilityNowKey) {
        watchers[key, default: 0] += 1
        if watchers[key] == 1 {
            onWatch?(key)
        }
    }

    func unwatch(_ key: CapabilityNowKey) {
        guard let count = watchers[key] else { return }
        if count > 1 {
            watchers[key] = count - 1
            return
        }
        watchers[key] = nil
        snapshots[key] = nil
        logs[key] = nil
        onUnwatch?(key)
    }

    /// Publishes `snapshot` for `key` when it differs from the shown one.
    func publish(_ snapshot: CapabilityNowSnapshot, for key: CapabilityNowKey) {
        guard watchers[key] != nil, snapshots[key] != snapshot else { return }
        snapshots[key] = snapshot
    }

    func setLog(_ log: CapabilityNowLog, for key: CapabilityNowKey) {
        guard watchers[key] != nil, logs[key] != log else { return }
        logs[key] = log
    }

    /// The line for `key` now, `nil` before its first snapshot.
    func line(for key: CapabilityNowKey, now: Date) -> CapabilityNowLine? {
        guard let snapshot = snapshots[key] else { return nil }
        return CapabilityNowLine.make(key: key, snapshot: snapshot, log: logs[key] ?? .pending, now: now)
    }

    /// The key the "Set to" mark and the "Fires when" sentence follow: one device and the chosen capability, the
    /// same key the "Now" line of that step watches, so the three share one watcher.
    static func key(device: Device?, capability: Capability?) -> CapabilityNowKey? {
        guard let device, let capability else { return nil }
        return CapabilityNowKey(selection: [device.id.rawValue], capability: capability)
    }

    /// `device` with `capability`'s reading and reachability as the followed snapshot has them; `device` as loaded
    /// before the first snapshot or while nothing follows that key.
    func reading(_ capability: Capability?, on device: Device?) -> Device? {
        guard var device, let key = Self.key(device: device, capability: capability),
              let entry = snapshots[key]?.entries.first(where: { $0.device == device.id })
        else { return device }
        device.state[key.capability.stringValue] = entry.value
        device.reachable = entry.reachable
        return device
    }
}

/// What one on-screen reader of the "Now" feed watches: it remembers the key it actually watched, so hiding it or
/// moving it to another key releases exactly that one, even when the key it would compute now is different or
/// gone (the "Set to" mark and the "Fires when" sentence, ``NowFeedWatchModifier``).
@MainActor
struct NowFeedWatch {
    private(set) var watched: CapabilityNowKey?

    /// Watches `key` (`nil`: nothing) on `feed`, releasing the key watched before when it differs.
    mutating func show(_ key: CapabilityNowKey?, on feed: InspectorNowFeed?) {
        guard key != watched else { return }
        hide(on: feed)
        if let key, let feed {
            feed.watch(key)
            watched = key
        }
    }

    /// Releases the key watched, if any.
    mutating func hide(on feed: InspectorNowFeed?) {
        if let watched {
            feed?.unwatch(watched)
        }
        watched = nil
    }
}

/// One run's recorded events as template samples (PRD §6.1). UIKit-free.
struct InspectorSamples: Sendable, Hashable {
    var samples: [String: JSONValue]
    var inputs: [String: JSONValue]
    var run: SampleRunInfo?

    /// Each execution's output under its slug (the newest attempt wins), its input under `inputs`, and the
    /// `flow` / `now` built-ins as the run saw them.
    static func make(run: Run, executions: [ActionExecution], flow: Flow, homeName: String? = nil)
        -> InspectorSamples
    {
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
            "home": homeName.map(JSONValue.string) ?? .null,
            "home_id": flow.homeID.map { .string($0.rawValue) } ?? .null,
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
