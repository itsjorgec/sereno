// DevicesModel+Log — the device page's side of the device event log (D-85, ADR 0030): "Changed … ago" in the
// Changed column, "Leave out of the device event log…" / "Record <Capability> in the device event log" and when
// "View history in Data" applies. The page reads the log when it opens, when previous / next changes its device, when
// the exclusion changes and after every flush of the log while a page is open (a catch-up row written after launch
// emits no hub event); a state event of the open device moves that capability's time locally instead of querying
// again. A read never blocks the page; a failure shows nothing and logs no device names or ids.

import DeviceKit
import FlowServices
import Foundation

/// The device event log as the Devices section reads and changes it. The runtime's in the app; tests pass fakes.
struct DeviceLogAccess: Sendable {
    /// What the log records now; `nil` while the runtime is stopped.
    var recording: @Sendable () async -> DeviceLogRecording?
    /// The newest change per capability of a device; `nil` while the log is off.
    var lastChanges: @Sendable (DeviceID) async throws -> DeviceLastChanges?
    /// The capability slugs the log holds `state` rows of for a device, whatever the settings (for "View history"
    /// while the log is off).
    var loggedCapabilities: @Sendable (DeviceID) async throws -> Set<String>
    /// Leaves a capability out of the log on every device, or records it again.
    var setExcluded: @Sendable (Capability, Bool) async throws -> Void
    /// One value per flush of the log that wrote rows (a new stream per call); `nil` when there is no log to follow.
    var flushes: @Sendable () -> AsyncStream<DeviceLogFlush>? = { nil }

    /// No log: no line, no log items (previews, tests that do not care).
    static let off = DeviceLogAccess(
        recording: { nil }, lastChanges: { _ in nil }, loggedCapabilities: { _ in [] }, setExcluded: { _, _ in }
    )

    static func runtime(_ runtime: AppRuntime) -> DeviceLogAccess {
        DeviceLogAccess(
            recording: { await runtime.deviceLogRecording() },
            lastChanges: { try await runtime.lastChanges(for: $0) },
            loggedCapabilities: { id in
                guard let log = await runtime.deviceLog else { return [] }
                return try await Set(log.lastChanges(deviceID: id.rawValue).keys)
            },
            setExcluded: { try await runtime.setCapabilityExcluded($0, excluded: $1) },
            flushes: { runtime.deviceLogFlushes() }
        )
    }
}

/// The capabilities the log holds rows of for one device.
struct LoggedCapabilities: Hashable, Sendable {
    let deviceID: DeviceID
    let slugs: Set<String>
}

extension DevicesModel {
    /// What the Changed cell shows for `capability` of `id` (D-85): `nil` while the log is off, leaves the capability
    /// out, or has not been read for this device (the cell is then empty, no placeholder).
    func lastChange(of capability: Capability, on id: DeviceID) -> CapabilityLastChange? {
        guard let recording = logRecording, recording.records(capability),
              let changes = pageChanges, changes.deviceID == id
        else { return nil }
        return changes.lastChange(of: capability)
    }

    /// "Changed 2 min ago" (the Devices table's relative time and tick), "No change recorded", or `nil` for an
    /// empty cell. A write's Writing… / Verifying… / outcome takes its place in the row.
    func changedText(of capability: Capability, on id: DeviceID) -> String? {
        switch lastChange(of: capability, on: id) {
        case nil, .notRecorded: nil
        case .noChangeRecorded: "No change recorded"
        case let .changed(at): "Changed " + DeviceValueFormatter.relative(at, now: now)
        }
    }

    /// What the row menu's log items depend on.
    func logMenuState(of capability: Capability, on id: DeviceID) -> DeviceLogMenuState {
        let slug = capability.stringValue
        let changed = pageChanges?.deviceID == id && pageChanges?.changedAt[slug] != nil
        let logged = pageLogged?.deviceID == id && pageLogged?.slugs.contains(slug) == true
        return DeviceLogMenuState(
            logEnabled: logRecording?.enabled ?? false,
            isExcluded: logRecording?.isExcluded(capability) ?? false,
            hasHistory: changed || logged
        )
    }

    /// Re-reads the log for the open page in the background; a newer request replaces an older one.
    func refreshPageLog() {
        logTask?.cancel()
        logGeneration += 1
        let generation = logGeneration
        guard let id = openedID else {
            pageChanges = nil
            pageLogged = nil
            logTask = nil
            return
        }
        logTask = Task { [weak self] in
            await self?.loadPageLog(id, generation: generation)
        }
    }

    /// A task that follows the log's flushes until cancelled (`stop()`); `nil` without a log to follow.
    func followLogFlushes() -> Task<Void, Never>? {
        guard let flushes = deviceLog.flushes() else { return nil }
        return Task { [weak self] in
            for await _ in flushes {
                self?.deviceLogFlushed()
            }
        }
    }

    /// The log wrote rows: re-reads it for the open page (a newer row may be a change made while Sereno was not
    /// running); nothing while the table is showing. `merged(_:keeping:)` keeps a time from moving backwards.
    func deviceLogFlushed() {
        logFlushesSeen += 1
        guard openedID != nil else { return }
        refreshPageLog()
    }

    /// Waits for a "Record again" in flight and the read in flight, if any (tests).
    func pageLogLoaded() async {
        await exclusionTask?.value
        await logTask?.value
    }

    private func loadPageLog(_ id: DeviceID, generation: Int) async {
        let access = deviceLog
        let recording = await access.recording()
        var changes: DeviceLastChanges?
        var logged: LoggedCapabilities?
        var failed = false
        do {
            if recording?.enabled == true {
                changes = try await access.lastChanges(id)
            } else if recording != nil {
                logged = try await LoggedCapabilities(deviceID: id, slugs: access.loggedCapabilities(id))
            }
        } catch {
            failed = true
            Self.logger.error(
                "could not read the device event log: \(String(describing: type(of: error)), privacy: .public)"
            )
        }
        guard !Task.isCancelled, generation == logGeneration, openedID == id else { return }
        logRecording = recording
        pageChanges = failed ? nil : merged(changes, keeping: pageChanges)
        pageLogged = logged
    }

    /// A read that started before a state event was logged must not move that capability's time back.
    private func merged(_ loaded: DeviceLastChanges?, keeping local: DeviceLastChanges?) -> DeviceLastChanges? {
        guard let loaded, let local, local.deviceID == loaded.deviceID else { return loaded }
        let times = loaded.changedAt.merging(local.changedAt) { max($0, $1) }
        return DeviceLastChanges(deviceID: loaded.deviceID, changedAt: times, excluded: loaded.excluded)
    }

    /// A state event of the open device: the recorder logs it as a change, so its time moves here at once (the
    /// row is buffered, so a re-read now could miss it).
    func noteLoggedChange(of capability: Capability, on id: DeviceID, at date: Date) {
        guard id == openedID, logRecording?.records(capability) == true,
              let changes = pageChanges, changes.deviceID == id
        else { return }
        let slug = capability.stringValue
        if let known = changes.changedAt[slug], known >= date {
            return
        }
        var times = changes.changedAt
        times[slug] = date
        pageChanges = DeviceLastChanges(deviceID: id, changedAt: times, excluded: changes.excluded)
    }

    // MARK: Leave out / record again

    /// The row menu's log item: asks first when it leaves the capability out (every device); records it again at
    /// once. The write runs in its own task, as "Leave out" does: a page refresh, previous / next or leaving the
    /// section does not cancel it, and it ends when the setting is written.
    func toggleLogExclusion(_ capability: Capability) {
        if logRecording?.isExcluded(capability) == true {
            exclusionTask = Task { [weak self] in
                await self?.setLogExclusion(capability, excluded: false)
            }
        } else {
            exclusionPrompt = capability
        }
    }

    /// "Leave out" in the confirmation; ↩ and a click run it once.
    func confirmLogExclusion() async {
        guard let capability = exclusionPrompt else { return }
        exclusionPrompt = nil
        await setLogExclusion(capability, excluded: true)
    }

    func cancelLogExclusion() {
        exclusionPrompt = nil
    }

    /// Writes the setting, updates the cell and the menu at once, then re-reads the log for the page if it still
    /// shows the same device and the section is still showing.
    func setLogExclusion(_ capability: Capability, excluded: Bool) async {
        let shown = openedID
        do {
            try await deviceLog.setExcluded(capability, excluded)
        } catch {
            Self.logger.error(
                "could not change the device log exclusion: \(String(describing: type(of: error)), privacy: .public)"
            )
            notice = "Could not change the device event log."
            return
        }
        if var recording = logRecording {
            if excluded {
                recording.excluded.insert(capability.stringValue)
            } else {
                recording.excluded.remove(capability.stringValue)
            }
            logRecording = recording
        }
        guard isStarted, shown != nil, openedID == shown else { return }
        refreshPageLog()
        await logTask?.value
    }
}
