// AppRuntime+UIData — Settings, retention, Webhook reconfiguration and Flow list CRUD for FlowUI (slice 6, task
// 6.6; DESIGN §10). The run and Test APIs are in AppRuntime+UI.swift.

import DeviceKit
import FlowEngine
import FlowStore
import Foundation

/// What one "Prune now" pass deleted from the run history and from the device log.
public struct RetentionResult: Sendable, Hashable {
    public var runs: PruneResult
    public var deviceLog: DeviceLogPruneResult
    /// User-facing table name → rows deleted, for every user table with a retention (ADR 0032 §3, D-68).
    public var userTables: [String: Int]

    public init(runs: PruneResult, deviceLog: DeviceLogPruneResult, userTables: [String: Int] = [:]) {
        self.runs = runs
        self.deviceLog = deviceLog
        self.userTables = userTables
    }

    /// Rows deleted across every user table.
    public var userTableRowsDeleted: Int {
        userTables.values.reduce(0, +)
    }
}

// MARK: - Settings

public extension AppRuntime {
    /// The stored value for a `settings` key, or `nil` (passthrough to `AppDatabase.setting`).
    func setting(_ key: String) async throws -> JSONValue? {
        try await requireDatabase().setting(key)
    }

    /// Writes a `settings` key (passthrough to `AppDatabase.setSetting`).
    func setSetting(_ key: String, to value: JSONValue) async throws {
        try await requireDatabase().setSetting(key, to: value)
    }

    /// The stored home coordinates (Settings › General), or `nil`.
    func location() async throws -> (latitude: Double, longitude: Double)? {
        try await requireDatabase().location()
    }

    /// Stores the home coordinates and re-registers the Flows that have a solar schedule, so a trigger that
    /// was refused for want of a location starts working and the scheduler recomputes (ADR 0024).
    /// - Throws: ``AppRuntimeUIError/invalidValue(_:)`` outside latitude −90…90, longitude −180…180.
    func setLocation(latitude: Double, longitude: Double) async throws {
        guard latitude.isFinite, (-90 ... 90).contains(latitude) else {
            throw AppRuntimeUIError.invalidValue("Latitude must be between -90 and 90.")
        }
        guard longitude.isFinite, (-180 ... 180).contains(longitude) else {
            throw AppRuntimeUIError.invalidValue("Longitude must be between -180 and 180.")
        }
        try await requireDatabase().setLocation(latitude: latitude, longitude: longitude)
        await locationChanged()
    }

    /// Forgets the home coordinates (both keys become `null`, which `location()` reads as "not set").
    func clearLocation() async throws {
        let database = try requireDatabase()
        try await database.setSetting(SettingsKey.latitude, to: .null)
        try await database.setSetting(SettingsKey.longitude, to: .null)
        await locationChanged()
    }

    /// Runs executing at once (Settings › Advanced). Setting it takes effect at the next launch: the coordinator's
    /// limiter is sized when the runtime starts.
    func maxConcurrentRuns() async throws -> Int {
        try await requireDatabase().maxConcurrentRuns()
    }

    func setMaxConcurrentRuns(_ value: Int) async throws {
        try await setPositive(SettingsKey.maxConcurrentRuns, value, "Concurrent runs")
    }

    /// Run history older than this many days is pruned (Settings › Advanced).
    func retentionDays() async throws -> Int {
        try await requireDatabase().retentionDays()
    }

    func setRetentionDays(_ value: Int) async throws {
        try await setPositive(SettingsKey.retentionDays, value, "Retention days")
    }

    /// Stored payload bytes above which the oldest runs are pruned (Settings › Advanced).
    func retentionMaxBytes() async throws -> Int {
        try await requireDatabase().retentionMaxBytes()
    }

    func setRetentionMaxBytes(_ value: Int) async throws {
        try await setPositive(SettingsKey.retentionMaxBytes, value, "Retention size")
    }

    /// "Prune now": applies run and device-log retention with the stored limits as of the runtime clock and
    /// returns the run result (the shape Settings › Advanced shows); ``pruneAll()`` returns both.
    @discardableResult
    func pruneNow() async throws -> PruneResult {
        try await pruneAll().runs
    }

    /// Run retention, then device-log retention (ADR 0030 §4), as of the runtime clock. The device-log result is
    /// also logged (row count only).
    @discardableResult
    func pruneAll() async throws -> RetentionResult {
        guard let system else { throw AppRuntimeError.notRunning }
        let now = await clock.now
        let runs = try await system.runs.applyRetention(now: now)
        let deviceLog = try await system.deviceLog.applyRetention(now: now)
        let deleted = deviceLog.rowsDeleted
        Self.logger.notice("device log pruned rows=\(deleted, privacy: .public)")
        await system.recorder.didPrune(rows: deleted)
        let userTables = try await UserTables(database: system.database).applyRetention(now: now)
        let tableCount = userTables.count
        let tableRows = userTables.values.reduce(0, +)
        Self.logger.notice(
            "user tables pruned tables=\(tableCount, privacy: .public) rows=\(tableRows, privacy: .public)"
        )
        return RetentionResult(runs: runs, deviceLog: deviceLog, userTables: userTables)
    }

    /// Bytes of stored run payloads, for the size readout (Settings › Advanced).
    func payloadBytes() async throws -> Int {
        guard let system else { throw AppRuntimeError.notRunning }
        return try await system.runs.payloadBytes()
    }

    private func requireDatabase() throws -> AppDatabase {
        guard let system else { throw AppRuntimeError.notRunning }
        return system.database
    }

    private func setPositive(_ key: String, _ value: Int, _ label: String) async throws {
        guard value >= 1 else { throw AppRuntimeUIError.invalidValue("\(label) must be at least 1.") }
        try await requireDatabase().setSetting(key, to: .number(Double(value)))
    }

    func locationChanged() async {
        guard let system else { return }
        for flow in await (try? system.flows.allFlows()) ?? [] where flow.actions.contains(where: Self.isSolar) {
            await apply(flow: flow)
        }
        await system.scheduler.wake()
    }

    private static func isSolar(_ action: Action) -> Bool {
        guard action.type == .schedule, let mode = action.config["mode"]?.stringValue else { return false }
        return mode == "sunrise" || mode == "sunset"
    }
}

// MARK: - Device log

public extension AppRuntime {
    /// The device event log and `devices_cache`, for the Data tab's built-in table (ADR 0030 §5); `nil` while
    /// stopped.
    var deviceLog: DeviceLogRepository? {
        system?.deviceLog
    }

    /// Row count, size and span of the device log (Settings › Advanced, the Data tab overview).
    func deviceLogStats() async throws -> DeviceLogStats {
        guard let system else { throw AppRuntimeError.notRunning }
        return try await system.deviceLog.stats()
    }

    /// One value per device-log flush that wrote rows and per prune that deleted some (newest only for a reader
    /// that falls behind), so the Data tab reloads the built-in table on writes instead of polling. Any number of
    /// subscribers; a stopped runtime yields nothing, and the stream keeps working across `stop()`/`start()`.
    nonisolated func deviceLogFlushes() -> AsyncStream<DeviceLogFlush> {
        deviceLogBus.flushes()
    }

    /// The recorder's buffered, written and dropped row counts since launch; `nil` while stopped.
    func recorderStats() async -> DeviceEventRecorderStats? {
        await system?.recorder.stats()
    }

    /// Makes the recorder re-read `device_log.enabled` and `device_log.excluded_capabilities` after Settings
    /// stored them; a stopped runtime ignores the call.
    func deviceLogSettingsChanged() async {
        await system?.recorder.reloadSettings()
    }

    /// What the recorder records right now (log on, capabilities left out); `nil` while stopped.
    func deviceLogRecording() async -> DeviceLogRecording? {
        await system?.recorder.recording()
    }

    /// Whether the device event log is on; `false` while stopped.
    func isDeviceLogEnabled() async -> Bool {
        await deviceLogRecording()?.enabled ?? false
    }

    /// Whether `capability` is left out of the device event log (on every device); `false` while stopped.
    func isCapabilityExcluded(_ capability: Capability) async -> Bool {
        await deviceLogRecording()?.isExcluded(capability) ?? false
    }

    /// "Leave out of the device event log" (D-85) and its undo: adds `capability` to, or removes it from,
    /// `device_log.excluded_capabilities`, which applies to that capability on every device (ADR 0030 §4), and
    /// makes the recorder apply it at once. Rows already logged stay until retention removes them.
    /// - Throws: ``AppRuntimeError/notRunning`` while stopped; a store error if the setting cannot be written.
    func setCapabilityExcluded(_ capability: Capability, excluded: Bool) async throws {
        guard let system else { throw AppRuntimeError.notRunning }
        try await system.database.setDeviceLogCapability(capability.stringValue, excluded: excluded)
        await system.recorder.reloadSettings()
    }

    /// The newest logged change of each capability of `device` ("Changed … ago", D-85), or `nil` while the log
    /// is off or the runtime is stopped, so the UI omits the line. Capabilities the log leaves out read
    /// ``CapabilityLastChange/notRecorded``. One indexed read.
    func lastChanges(for device: DeviceID) async throws -> DeviceLastChanges? {
        try await lastChanges(for: [device])?[device]
    }

    /// ``lastChanges(for:)-(DeviceID)`` for several devices in one read (the inspector's "Any device" and
    /// multi-device spread, D-90); every requested device has an entry. `nil` while the log is off or stopped.
    func lastChanges(for devices: [DeviceID]) async throws -> [DeviceID: DeviceLastChanges]? {
        guard let system else { return nil }
        let recording = await system.recorder.recording()
        guard recording.enabled else { return nil }
        let rows = try await system.deviceLog.lastChanges(deviceIDs: devices.map(\.rawValue))
        var result: [DeviceID: DeviceLastChanges] = [:]
        for device in devices {
            result[device] = DeviceLastChanges(
                deviceID: device, changedAt: rows[device.rawValue] ?? [:], excluded: recording.excluded
            )
        }
        return result
    }

    /// The last name the device cache saw for `device` (D-94: a device no longer in this Home keeps its name in
    /// the Flow's inspector). The recorder keeps `devices_cache` even while the log is off. `nil` while stopped,
    /// when the cache never saw the device, or when the read fails (the field then reads without a name).
    func lastKnownDeviceName(_ device: DeviceID) async -> String? {
        guard let system else { return nil }
        return try? await system.deviceLog.lastKnownName(of: device.rawValue)
    }
}

// MARK: - Webhook server

/// The raw `settings` keys of the Webhook server (DESIGN §10); `SettingsKey` in FlowStore should gain them.
enum WebhookSettingsKey {
    static let port = "webhook.port"
    static let bindLAN = "webhook.bind_lan"
    static let alwaysOn = "webhook.always_on"
}

public extension AppRuntime {
    /// The configuration Settings last stored (`webhook.port`, `webhook.bind_lan`, `webhook.always_on`) over the
    /// launch configuration's values and limits; the launch configuration itself when nothing is stored or the
    /// runtime is stopped. Until `start()` folds this in, the App calls
    /// `reconfigureWebhook(loadWebhookConfiguration())`
    /// after `start()`.
    func loadWebhookConfiguration() async -> WebhookServerConfiguration {
        guard let database = system?.database else { return configuration.webhook }
        return await Self.webhookConfiguration(from: database, defaults: configuration.webhook)
    }

    /// `defaults` overridden by the stored `webhook.*` settings; `start()` builds the listener from this.
    static func webhookConfiguration(
        from database: AppDatabase,
        defaults: WebhookServerConfiguration
    ) async -> WebhookServerConfiguration {
        var result = defaults
        if let port = await (try? database.setting(WebhookSettingsKey.port))?.intValue,
           let valid = UInt16(exactly: port)
        {
            result.port = valid
        }
        if let bind = await (try? database.setting(WebhookSettingsKey.bindLAN))?.boolValue {
            result.bindLAN = bind
        }
        if let always = await (try? database.setting(WebhookSettingsKey.alwaysOn))?.boolValue {
            result.alwaysOn = always
        }
        return result
    }

    /// Settings › Webhook server: stores port, LAN and always-on, then restarts the listener on the new
    /// configuration with every registration kept (see `WebhookServer.reconfigure(_:)`). A stopped runtime
    /// ignores the call. A store failure is logged; the listener is reconfigured regardless.
    func reconfigureWebhook(_ configuration: WebhookServerConfiguration) async {
        guard let system else { return }
        do {
            try await system.database.setSetting(WebhookSettingsKey.port, to: .number(Double(configuration.port)))
            try await system.database.setSetting(WebhookSettingsKey.bindLAN, to: .bool(configuration.bindLAN))
            try await system.database.setSetting(WebhookSettingsKey.alwaysOn, to: .bool(configuration.alwaysOn))
        } catch {
            Self.logger.error("webhook settings not stored: \(String(describing: error), privacy: .public)")
        }
        await system.webhook.reconfigure(configuration)
        await system.webhookListener.reconcile()
    }
}

// MARK: - Flow list

public extension AppRuntime {
    /// A new, empty, disabled Flow named `name` (blank becomes "Untitled Flow") in the selected home (ADR 0041 §3;
    /// none while no home is known) with a slug derived from it and made unique among that home's Flows; saved and
    /// known to the runtime.
    @discardableResult
    func createFlow(name: String) async throws -> Flow {
        guard let system else { throw AppRuntimeError.notRunning }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = trimmed.isEmpty ? "Untitled Flow" : trimmed
        let home = await homeForNewFlow()
        try await ensureHomeStored(home, in: system)
        let taken = try await system.flows.flows(in: home).map(\.slug)
        var flow = Flow(slug: Slug.derive(from: title).uniqued(against: taken), name: title, enabled: false)
        flow.homeID = home
        let saved = try await system.flows.save(flow, at: clock.now)
        await apply(flow: saved)
        return saved
    }

    /// Deletes the Flow with its actions, edges, versions and runs, and unregisters its triggers. Its open approval
    /// questions are withdrawn and its waiting runs end `flow_deleted` first (ADR 0040 §3).
    func deleteFlow(id: FlowID) async throws {
        guard let system else { throw AppRuntimeError.notRunning }
        await system.approvals.cancel(flowID: id, reason: .flowDeleted)
        guard try await system.flows.delete(id: id) else { throw AppRuntimeError.flowNotFound(id) }
        await forget(flowID: id)
    }

    /// A disabled copy named "Copy of …" in the same home, with a fresh Flow id, fresh action ids, a slug unique in
    /// that home and version 1.
    /// A copied Webhook trigger keeps its `path`, so enabling the copy reports `duplicate_path` until one of
    /// them is changed.
    @discardableResult
    func duplicateFlow(id: FlowID) async throws -> Flow {
        guard let system else { throw AppRuntimeError.notRunning }
        guard var copy = try await system.flows.flow(id: id) else { throw AppRuntimeError.flowNotFound(id) }
        let taken = try await system.flows.flows(in: copy.homeID).map(\.slug)
        copy.id = FlowID()
        copy.name = "Copy of " + copy.name
        copy.slug = Slug.derive(from: copy.name).uniqued(against: taken)
        copy.enabled = false
        copy.version = 1
        copy.createdAt = nil
        copy.updatedAt = nil
        copy.actions = copy.actions.map { action in
            var fresh = action
            fresh.id = ActionID()
            return fresh
        }
        let saved = try await system.flows.save(copy, at: clock.now)
        await apply(flow: saved)
        return saved
    }

    /// Changes the display name only; the slug stays, so `send_to_flow` targets and webhook credential names keep
    /// working. A blank name is refused.
    @discardableResult
    func renameFlow(id: FlowID, name: String) async throws -> Flow {
        guard let system else { throw AppRuntimeError.notRunning }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw AppRuntimeUIError.invalidValue("A Flow needs a name.") }
        guard var flow = try await system.flows.flow(id: id) else { throw AppRuntimeError.flowNotFound(id) }
        flow.name = trimmed
        let saved = try await system.flows.save(flow, at: clock.now)
        await apply(flow: saved)
        return saved
    }
}
