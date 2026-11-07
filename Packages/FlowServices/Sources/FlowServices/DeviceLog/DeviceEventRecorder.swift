// DeviceEventRecorder — every `DeviceHub` event into `device_state_log`, and the hub's device list into
// `devices_cache` (ADR 0030 §2–3; ADR 0017 actor; ADR 0016: the store is reached through FlowStore only).

import DeviceKit
import FlowEngine
import FlowStore
import Foundation
import os
import Synchronization

/// What the recorder has done since `start()`: rows waiting for the next flush, rows written, rows dropped
/// because a flush failed, and post-connect refreshes (``DeviceEventRecorder/refreshDevices()``) finished. Numbers
/// only (ADR 0029).
public struct DeviceEventRecorderStats: Sendable, Hashable {
    public var buffered: Int
    public var written: Int
    public var dropped: Int
    /// Each one ends with a flush of everything buffered so far, so a reader that needs rows to stay buffered (an
    /// exclusion that drops unwritten rows) waits for this before producing them.
    public var devicesRefreshed: Int

    public init(buffered: Int = 0, written: Int = 0, dropped: Int = 0, devicesRefreshed: Int = 0) {
        self.buffered = buffered
        self.written = written
        self.dropped = dropped
        self.devicesRefreshed = devicesRefreshed
    }
}

/// One change to `device_state_log` that a reader may want to reload for: a flush that appended `rows` rows, or a
/// retention pass that deleted `rows` rows, at `at` on the recorder's clock. Numbers only (ADR 0029).
public struct DeviceLogFlush: Sendable, Hashable {
    public var rows: Int
    public var at: Date

    public init(rows: Int, at: Date) {
        self.rows = rows
        self.at = at
    }
}

/// A multi-subscriber broadcast of ``DeviceLogFlush``es, shaped like ``RuntimeEventBus``: a `Mutex` subscriber
/// table and one `AsyncStream` per subscriber. Each stream keeps only the newest value
/// (`.bufferingNewest(1)`), because a flush is a "reload now" signal and a subscriber that falls behind needs one
/// reload, not a backlog; publishing never waits on a subscriber, so a slow or absent reader cannot block the
/// recorder.
public final class DeviceLogFlushBus: Sendable {
    private let subscribers = Mutex<[UUID: AsyncStream<DeviceLogFlush>.Continuation]>([:])

    public init() {}

    public func flushes() -> AsyncStream<DeviceLogFlush> {
        let id = UUID()
        let (stream, continuation) = AsyncStream<DeviceLogFlush>.makeStream(bufferingPolicy: .bufferingNewest(1))
        continuation.onTermination = { [weak self] _ in
            self?.subscribers.withLock { _ = $0.removeValue(forKey: id) }
        }
        subscribers.withLock { $0[id] = continuation }
        return stream
    }

    public func publish(_ flush: DeviceLogFlush) {
        let continuations = subscribers.withLock { Array($0.values) }
        for continuation in continuations {
            continuation.yield(flush)
        }
    }

    public var subscriberCount: Int {
        subscribers.withLock { $0.count }
    }
}

/// Where the recorder reads `device_log.enabled` and `device_log.excluded_capabilities`; the database in the app.
public protocol DeviceLogSettingsSource: Sendable {
    func read() async throws -> (enabled: Bool, excluded: [String])
}

struct DatabaseDeviceLogSettings: DeviceLogSettingsSource {
    let database: AppDatabase

    func read() async throws -> (enabled: Bool, excluded: [String]) {
        try await (database.deviceLogEnabled(), database.deviceLogExcludedCapabilities())
    }
}

/// Records device events into the device log and keeps the device cache (ADR 0030 §2–3).
///
/// - It consumes its own `DeviceHub.events()` subscription in a child task, so it never sits on the trigger
///   path: the hub yields to each subscriber's unbounded stream and `DeviceEventSource` is untouched (ADR 0023).
/// - Rows are buffered and written with one `append` (one transaction) every `flushInterval` seconds of the
///   clock or as soon as `batchSize` rows are buffered, whichever comes first. A failed `append` adds the batch
///   size to `dropped` and is not retried; later batches are written as usual.
/// - `stateChanged` is a `state` row with the event's `previous`; `reachabilityChanged` a `reachability` row
///   (capability `reachable`); `deviceAdded` an `added` row (capability `device`, value the name) only when the
///   device is not already present in the cache, because HomeKit re-announces every device on each connect and
///   on every home reload, and those are not joins; `deviceRemoved` a `removed` row with the cached name, else
///   the id. `backendStateChanged` is not stored. Capabilities in `device_log.excluded_capabilities` are dropped.
/// - `devices_cache` is written on add and remove, on reachability changes (`reachable` and `last_seen`), on
///   `start()`, on ``refreshDevices()`` (the runtime calls it once `connectAll()` returns) and whenever a backend
///   reports `connected` (HomeKit's late first connect).
/// - Only ``refreshDevices()`` marks cached devices that are missing from the hub as removed (a device removed
///   while the app was off), and only for backends that are connected and list at least one device: the
///   start-time and `connected`-event refreshes can see a partial list. That mark writes no `removed` row, since
///   nobody observed the removal; a device that comes back is upserted, which clears the mark, and logs `added`.
/// - With `device_log.enabled` false the recorder still keeps `devices_cache`, because device names must exist
///   before the backend connects and for the history of removed devices; it writes no log rows.
///
/// - Every `append` that wrote at least one row, and every ``didPrune(rows:)`` that deleted some, publishes a
///   ``DeviceLogFlush`` on `flushBus` (``flushes()``), so the Data tab reloads within the flush interval instead
///   of polling. A failed `append` publishes nothing.
///
/// - Once per device and run, the values of a device first seen reachable (the start-time and post-connect
///   device lists, or a `deviceAdded`), which the backend read at enumeration, are compared with the newest
///   logged `state` row of each capability at the next flush; a value that differs gets one `state` row observed
///   now (``DeviceLogCatchUp``), so a change made while Sereno was not running is dated. A device first seen
///   unreachable is not compared: when it comes back its values are the backend's cache. Log rows only: nothing
///   is published to the hub, so no trigger fires and no missed press is replayed.
///
/// - A device cached as type `unknown` that the hub now lists with a type (a Heater-Cooler, Air Purifier, Valve or
///   Security System seen first by a build before capability set v2) gets the v009 rewrite again once its cache row
///   is written (`AppDatabase.rewriteLegacyCapabilities`, ADR 0034 §7): its Flows' legacy `custom(<UUID>)`
///   references and log rows become the capability that characteristic is now. A failed rewrite is logged, not
///   retried; the trigger and executor resolve what it left at run time. The rewrite runs before that flush's
///   launch catch-up, so a moved capability is compared under its new slug. The Flows whose actions it changed
///   are handed to `onFlowsRewritten` (the runtime re-registers them and tells the UI).
///
/// Settings are read at `start()` and by ``reloadSettings()``. Logs carry counts only, never ids, names or values.
public actor DeviceEventRecorder {
    public static let defaultFlushInterval: TimeInterval = 1
    public static let defaultBatchSize = 200

    static let logger = Logger(subsystem: "sereno.services", category: "device-log")

    let hub: DeviceHub
    let sink: any DeviceLogSink
    let database: AppDatabase
    let settings: any DeviceLogSettingsSource
    let clock: any SchedulerClock
    let flushInterval: TimeInterval
    let batchSize: Int
    /// Where flushes are announced; the runtime passes its own so subscriptions outlive a restart.
    public nonisolated let flushBus: DeviceLogFlushBus
    /// Called with the Flows whose stored actions a per-device legacy rewrite changed, sorted, never empty.
    let onFlowsRewritten: (@Sendable ([FlowID]) async -> Void)?

    private var enabled = SettingsDefault.deviceLogEnabled
    private var excluded: Set<String> = []
    /// Reload calls started so far, and the newest one whose read has been applied (see ``reloadSettings()``).
    private var reloadsStarted = 0
    private var reloadApplied = 0
    /// Device id → last known name, from the cache and the hub; the name snapshot of a `removed` row.
    private var names: [String: String] = [:]
    /// Ids the cache holds as present (not removed); a `deviceAdded` for one of these is not a join.
    private var present: Set<String> = []
    /// Device id → the type last written to (or read from) `devices_cache`.
    private var cachedTypes: [String: String] = [:]
    /// Devices whose cached type changes from `unknown` with the next cache write: id → new type (ADR 0034 §7).
    private var pendingRetypes: [String: String] = [:]
    private var buffer: [DeviceLogEntry] = []
    private var pendingDevices: [String: DeviceCacheRow] = [:]
    private var pendingRemovals: [String: Date] = [:]
    private var pendingReachability: [String: (reachable: Bool, at: Date)] = [:]
    private var catchUp = DeviceLogCatchUp()
    private var written = 0
    private var dropped = 0
    private var devicesRefreshed = 0
    private var consumer: Task<Void, Never>?
    private var ticker: Task<Void, Never>?

    /// - Parameters:
    ///   - sink: the store (a ``DeviceLogRepository`` over `database` in the app).
    ///   - database: where the `device_log.*` settings are read.
    ///   - clock: the flush tick and the time of `added`/`removed` rows (state rows keep the event's time).
    ///   - flushBus: where each successful flush is announced (``flushes()``).
    ///   - onFlowsRewritten: the Flows a per-device legacy capability rewrite changed in the store (ADR 0034 §7).
    public init(
        hub: DeviceHub,
        sink: any DeviceLogSink,
        database: AppDatabase,
        clock: any SchedulerClock = SystemClock(),
        flushInterval: TimeInterval = DeviceEventRecorder.defaultFlushInterval,
        batchSize: Int = DeviceEventRecorder.defaultBatchSize,
        flushBus: DeviceLogFlushBus = DeviceLogFlushBus(),
        settings: (any DeviceLogSettingsSource)? = nil,
        onFlowsRewritten: (@Sendable ([FlowID]) async -> Void)? = nil
    ) {
        self.hub = hub
        self.sink = sink
        self.database = database
        self.settings = settings ?? DatabaseDeviceLogSettings(database: database)
        self.clock = clock
        self.flushInterval = flushInterval
        self.batchSize = max(1, batchSize)
        self.flushBus = flushBus
        self.onFlowsRewritten = onFlowsRewritten
    }

    /// The app's recorder: writes through `repository` and reads settings from its database.
    public init(
        hub: DeviceHub,
        repository: DeviceLogRepository,
        clock: any SchedulerClock = SystemClock(),
        flushBus: DeviceLogFlushBus = DeviceLogFlushBus(),
        onFlowsRewritten: (@Sendable ([FlowID]) async -> Void)? = nil
    ) {
        self.init(
            hub: hub, sink: repository, database: repository.database, clock: clock, flushBus: flushBus,
            onFlowsRewritten: onFlowsRewritten
        )
    }

    /// One value per flush that wrote rows and per retention pass that deleted some, from now on. Keeps only the
    /// newest value for a reader that falls behind; never blocks the recorder.
    public nonisolated func flushes() -> AsyncStream<DeviceLogFlush> {
        flushBus.flushes()
    }

    /// A retention pass deleted `rows` rows from the log: readers reload so the counts fall back too.
    public func didPrune(rows: Int) async {
        guard rows > 0 else { return }
        await flushBus.publish(DeviceLogFlush(rows: rows, at: clock.now))
    }

    // MARK: - Lifecycle

    /// Reads the settings and the cached names, subscribes to the hub, starts the flush tick and writes the
    /// hub's current device list to the cache. A no-op while started.
    public func start() async {
        guard consumer == nil else { return }
        await reloadSettings()
        do {
            for row in try await sink.devices(includingRemoved: true) {
                names[row.id] = row.name
                cachedTypes[row.id] = row.type
                if row.removedAt == nil {
                    present.insert(row.id)
                }
            }
        } catch {
            Self.logger.error("device cache not read: \(Self.logSummary(of: error), privacy: .public)")
        }
        let stream = await hub.events()
        consumer = Task { [weak self] in
            for await event in stream {
                await self?.record(event)
            }
        }
        let clock = clock
        let interval = flushInterval
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await clock.sleep(until: clock.now.addingTimeInterval(interval))
                } catch {
                    return
                }
                await self?.flush()
            }
        }
        await refresh(markingMissing: false)
    }

    /// Stops consuming events and the tick, then writes what is buffered.
    public func stop() async {
        let consumer = consumer
        let ticker = ticker
        self.consumer = nil
        self.ticker = nil
        consumer?.cancel()
        ticker?.cancel()
        await consumer?.value
        await ticker?.value
        await flush()
    }

    /// Re-reads `device_log.enabled` and `device_log.excluded_capabilities` (Settings or a device page changed
    /// them). Buffered rows the new settings would not record are dropped, so the change applies from now, not
    /// from the next flush. When the log records more than before (turned on, or a capability included again),
    /// the catch-up compares every device's fresh values again once, since rows were dropped meanwhile.
    ///
    /// Calls may overlap (a device page and Settings, or exclude then undo). Each takes a ticket before it reads;
    /// a read is applied only if no newer ticket has been applied, so the newest call's settings always win
    /// however the reads finish. If the newest read fails, an older successful one still applies.
    public func reloadSettings() async {
        reloadsStarted += 1
        let ticket = reloadsStarted
        let read: (enabled: Bool, excluded: Set<String>)
        do {
            let values = try await settings.read()
            read = (values.enabled, Set(values.excluded))
        } catch {
            Self.logger.error("device log settings not read: \(Self.logSummary(of: error), privacy: .public)")
            return
        }
        guard ticket > reloadApplied else { return }
        reloadApplied = ticket
        let recordsMore = read.enabled && (!enabled || !excluded.subtracting(read.excluded).isEmpty)
        enabled = read.enabled
        excluded = read.excluded
        let unwritten = buffer.filter { !read.enabled || read.excluded.contains($0.capability) }
        buffer.removeAll { !read.enabled || read.excluded.contains($0.capability) }
        catchUp.forget(unwritten)
        if recordsMore {
            catchUp.recompare()
        }
    }

    /// What the recorder records right now: whether the log is on and which capabilities it leaves out.
    public func recording() -> DeviceLogRecording {
        DeviceLogRecording(enabled: enabled, excluded: excluded)
    }

    /// The post-connect refresh: writes the hub's device list to `devices_cache` and marks as removed every
    /// present cached device the hub no longer lists, for each connected backend that lists at least one device.
    /// Call it only once `connectAll()` has returned, when the list is complete. It ends with a flush, and is
    /// counted in ``stats()`` (`devicesRefreshed`) once that flush is done.
    public func refreshDevices() async {
        await refresh(markingMissing: true)
        devicesRefreshed += 1
    }

    /// Writes the hub's device list to `devices_cache` now; with `markingMissing`, also the offline removals.
    private func refresh(markingMissing: Bool) async {
        let devices = await hub.devices()
        guard !devices.isEmpty else { return }
        for device in devices {
            remember(device)
            catchUp.sight(device.id.rawValue, reachable: device.reachable)
        }
        let missing = markingMissing ? await markMissing(listedBackends: Set(devices.map(\.backend))) : 0
        await flush()
        let count = devices.count
        Self.logger
            .info("device cache refreshed devices=\(count, privacy: .public) missing=\(missing, privacy: .public)")
    }

    /// Queues `markRemoved` for present cached devices of `listedBackends` that are connected and that the hub
    /// does not hold now (checked per device after every await, so an add that raced the refresh is kept).
    private func markMissing(listedBackends: Set<String>) async -> Int {
        let cached: [DeviceCacheRow]
        do {
            cached = try await sink.devices(includingRemoved: false)
        } catch {
            Self.logger.error("device cache not read: \(Self.logSummary(of: error), privacy: .public)")
            return 0
        }
        let now = await clock.now
        var connected: [String: Bool] = [:]
        var count = 0
        for row in cached where listedBackends.contains(row.backend) {
            if connected[row.backend] == nil {
                connected[row.backend] = await hub.backendState(row.backend) == .connected
            }
            guard connected[row.backend] == true else { continue }
            if let id = DeviceID(rawValue: row.id), await hub.device(id) != nil {
                continue
            }
            present.remove(row.id)
            pendingDevices[row.id] = nil
            pendingReachability[row.id] = nil
            pendingRemovals[row.id] = now
            count += 1
        }
        return count
    }

    /// The ADR 0034 §7 rewrite for devices whose cached type just changed from `unknown`, one transaction each,
    /// before the batch goes out (so this flush's rows are not touched). When it changed actions, the Flows whose
    /// capabilities differ from before go to `onFlowsRewritten`. Logs counts only.
    private func rewriteLegacyCapabilities(_ retypes: [String: String]) async {
        guard !retypes.isEmpty else { return }
        let database = database
        let flows = FlowRepository(database: database)
        // FlowStore's rewrite returns counts only, so the Flows it may touch are read before and compared after.
        let before = onFlowsRewritten == nil ? [:] : await Self.capabilities(naming: Set(retypes.keys), in: flows)
        var rewritten = 0
        var actions = 0
        for (id, type) in retypes.sorted(by: { $0.key < $1.key }) {
            let result = await Task { try await database.rewriteLegacyCapabilities(deviceID: id, type: type) }.result
            switch result {
            case let .success(counts):
                rewritten += counts.total
                actions += counts.actions
            case let .failure(error):
                Self.logger.error("legacy capabilities not rewritten: \(Self.logSummary(of: error), privacy: .public)")
            }
        }
        let count = retypes.count
        Self.logger.info(
            "legacy capabilities rewritten devices=\(count, privacy: .public) rows=\(rewritten, privacy: .public)"
        )
        guard actions > 0, !before.isEmpty, let onFlowsRewritten else { return }
        let after = await Self.capabilities(of: Array(before.keys), in: flows)
        let changed = before.keys.filter { after[$0] != nil && after[$0] != before[$0] }
            .sorted { $0.description < $1.description }
        guard !changed.isEmpty else { return }
        await onFlowsRewritten(changed)
    }

    /// What a log line says about a failure: the error's type and code only. An error's description can carry
    /// data (`FlowStoreError.invalidStoredValue` prints the stored value, a database error its SQL), and logs carry
    /// no table names, ids or values.
    static func logSummary(of error: any Error) -> String {
        "\(type(of: error)) code=\((error as NSError).code)"
    }

    public func stats() -> DeviceEventRecorderStats {
        DeviceEventRecorderStats(
            buffered: buffer.count, written: written, dropped: dropped, devicesRefreshed: devicesRefreshed
        )
    }

    // MARK: - Recording

    private func record(_ event: DeviceEvent) async {
        switch event {
        case let .stateChanged(device, capability, value, previous, at):
            if catchUp.noteLive(device.rawValue, capability.stringValue, value: value, at: at) {
                log(.state(device, capability, value, previous: previous, at: at))
            }
        case let .reachabilityChanged(device, reachable, at):
            pendingReachability[device.rawValue] = (reachable, at)
            if !reachable {
                catchUp.becameUnreachable(device.rawValue)
            }
            log(.reachability(device, reachable, at: at))
        case let .deviceAdded(device):
            let id = device.id.rawValue
            let joined = !present.contains(id)
            remember(device)
            catchUp.sight(id, reachable: device.reachable)
            if joined {
                await log(.membership(.added, id, name: device.name, at: clock.now))
            }
        case let .deviceRemoved(device):
            let id = device.rawValue
            let now = await clock.now
            present.remove(id)
            pendingDevices[id] = nil
            pendingReachability[id] = nil
            pendingRemovals[id] = now
            catchUp.becameUnreachable(id)
            log(.membership(.removed, id, name: names[id] ?? id, at: now))
        case let .backendStateChanged(_, state):
            if state == .connected {
                await refresh(markingMissing: false)
            }
        }
        if buffer.count >= batchSize {
            await flush()
        }
    }

    private func remember(_ device: Device) {
        let id = device.id.rawValue
        let type = device.type.rawValue
        if cachedTypes[id] == DeviceType.unknown.rawValue, device.type != .unknown {
            pendingRetypes[id] = type
        }
        cachedTypes[id] = type
        names[id] = device.name
        present.insert(id)
        pendingRemovals[id] = nil
        pendingReachability[id] = nil
        pendingDevices[id] = DeviceCacheRow(device)
    }

    private func log(_ entry: DeviceLogEntry) {
        guard enabled, !excluded.contains(entry.capability) else { return }
        buffer.append(entry)
        catchUp.noteLogged(entry)
    }

    /// Compares the queued devices' current values with the log (one batched read) and buffers the catch-up rows
    /// (``DeviceLogCatchUp``). While the log is off the devices stay queued. A device the hub no longer holds is
    /// dropped. A failed read is logged and not retried, so a broken store cannot turn every tick into a failing
    /// read. The hub's values are taken after the store read, so they are the newest the recorder can compare.
    private func catchUpQueued() async {
        guard catchUp.hasPending else { return }
        let queued = catchUp.take()
        guard enabled else {
            catchUp.requeue(queued)
            return
        }
        let sink = sink
        let logged: [String: [String: DeviceLogLatestState]]
        switch await Task(operation: { try await sink.latestStates(deviceIDs: queued) }).result {
        case let .success(states):
            logged = states
        case let .failure(error):
            Self.logger.error("device log catch-up not read: \(Self.logSummary(of: error), privacy: .public)")
            return
        }
        guard enabled else {
            catchUp.requeue(queued)
            return
        }
        var ready: [Device] = []
        for id in queued {
            if let deviceID = DeviceID(rawValue: id), let device = await hub.device(deviceID) {
                ready.append(device)
            }
        }
        let now = await clock.now
        let recording = recording()
        var rows = 0
        for device in ready {
            let entries = catchUp.entries(
                for: device, stored: logged[device.id.rawValue] ?? [:], recording: recording, at: now
            )
            for entry in entries {
                log(entry)
            }
            rows += entries.count
        }
        let count = ready.count
        Self.logger.info("device log catch-up devices=\(count, privacy: .public) rows=\(rows, privacy: .public)")
    }

    /// Writes the pending cache rows, reachability changes and removals, then the buffered log rows (after the
    /// launch catch-up, so its rows go out in the same flush). A device that just retyped from `unknown` has its
    /// cache row and the legacy rewrite written before the catch-up, so the catch-up reads its log rows under their
    /// new slugs. Each write runs in its own unstructured task, so a cancelled caller (the tick during `stop()`)
    /// cannot cancel a write half-way.
    private func flush() async {
        if !pendingRetypes.isEmpty {
            await writePendingDevices()
        }
        await catchUpQueued()
        await writePendingDevices()
        let sink = sink
        let removals = pendingRemovals
        let reachability = pendingReachability
        let batch = buffer
        pendingRemovals = [:]
        pendingReachability = [:]
        buffer = []
        for (id, change) in reachability.sorted(by: { $0.key < $1.key }) {
            let result = await Task { try await sink.setReachable(id, reachable: change.reachable, at: change.at) }
                .result
            if case let .failure(error) = result {
                Self.logger.error("device reachability not cached: \(Self.logSummary(of: error), privacy: .public)")
            }
        }
        for (id, date) in removals.sorted(by: { $0.key < $1.key }) {
            let result = await Task { try await sink.markRemoved(id, at: date) }.result
            if case let .failure(error) = result {
                Self.logger.error("device removal not cached: \(Self.logSummary(of: error), privacy: .public)")
            }
        }
        guard !batch.isEmpty else { return }
        switch await Task(operation: { try await sink.append(batch) }).result {
        case .success:
            written += batch.count
            await flushBus.publish(DeviceLogFlush(rows: batch.count, at: clock.now))
        case let .failure(error):
            dropped += batch.count
            let count = batch.count
            let reason = Self.logSummary(of: error)
            Self.logger.error("device log rows dropped=\(count, privacy: .public): \(reason, privacy: .public)")
        }
    }

    /// Upserts the pending cache rows, then runs the legacy rewrite for the devices among them that retyped.
    private func writePendingDevices() async {
        let sink = sink
        let devices = pendingDevices.values.sorted { $0.id < $1.id }
        let retypes = pendingRetypes
        pendingDevices = [:]
        pendingRetypes = [:]
        if !devices.isEmpty {
            let result = await Task { try await sink.upsertDevices(devices) }.result
            if case let .failure(error) = result {
                Self.logger.error("device cache not written: \(Self.logSummary(of: error), privacy: .public)")
            }
        }
        await rewriteLegacyCapabilities(retypes)
    }
}
