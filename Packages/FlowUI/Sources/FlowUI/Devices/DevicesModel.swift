// DevicesModel — the Devices view's state (DESIGN §10, task 6.9): the hub's devices, kept live from
// `DeviceHub.events()`, search, the Filter chips (D-103, D-104) and the unreachable chip (the derived listing is in
// DevicesModel+Listing.swift), sort, selection, the open device page (D-85; DevicesModel+Page.swift), manual writes
// with the "Verifying…" state machine, and the HomeKit health for the pill and Settings › HomeKit.

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import Observation
import os

@MainActor
@Observable
public final class DevicesModel {
    static let logger = Logger(subsystem: "sereno.ui", category: "devices")
    static let otherAccessoriesKey = "ui.devices.otherAccessoriesExpanded"

    /// Every device as last listed, with live updates applied (every home; the table shows ``homeDevices``).
    public private(set) var devices: [Device] = []
    /// The home the table shows (D-158), set by `AppModel` from the picker; `nil` shows every device. An open page
    /// of a device in another home closes.
    public var homeScope: HomeID? {
        didSet { closePageOutsideHome() }
    }

    public private(set) var loadState: LoadState = .idle
    public var searchText = "" {
        didSet { revealOtherAccessoriesOnMatch() }
    }

    /// The "N unreachable" chip is on: only unreachable devices are listed (D-82). Ignored while none is.
    public var unreachableOnly = false {
        didSet { revealOtherAccessoriesOnMatch() }
    }

    /// The Filter chips (D-103), ANDed with the search and the unreachable chip; Room, Type and Capability filter
    /// here (D-104). A filter never changes the sort. Kept for the window's life with the rest of the table (D-101);
    /// not persisted.
    public var tableFilters: [RowFilter] = [] {
        didSet { revealOtherAccessoriesOnMatch() }
    }

    /// Whether the closing "Other accessories" group is open (D-84): collapsed by default, remembered across launches
    /// (the user's own open or close), and opened by a search or filter that matches one of its devices (not
    /// remembered: that opening follows the search).
    public var otherAccessoriesExpanded = false {
        didSet {
            if !isRevealingOtherAccessories, otherAccessoriesExpanded != oldValue {
                defaults.set(otherAccessoriesExpanded, forKey: Self.otherAccessoriesKey)
            }
        }
    }

    /// The table's measured width; below `Metrics.devicesNarrowWidth` it takes its narrow layout (D-82).
    public var tableWidth: CGFloat = 0
    public var sortColumn: DeviceSortColumn = .name
    public var sortAscending = true
    /// Column widths the user dragged in the table, by column id; kept for the window's life, not persisted.
    public var columnWidths: [String: CGFloat] = [:]
    /// The table's selected device; the device page's device while one is open.
    public var selectedID: DeviceID? {
        didSet {
            if selectedID != oldValue, let oldValue {
                clearVerification(for: oldValue)
            }
        }
    }

    /// The Add device sheet.
    public var showsAddDevice = false
    /// The Create Flow sheet's draft; `nil` when closed.
    public var flowDraft: DeviceFlowDraft?
    /// The device whose page replaces the table (D-85); `nil` shows the table.
    public internal(set) var openedID: DeviceID?
    /// The capability the page scrolls to and highlights (a reading clicked in the table, D-81).
    var pageFocus: DevicePageFocus?
    /// A one-line message for the window's toast ("… is no longer in this Home."); the view hands it on and clears it.
    public var notice: String?
    /// The clock the relative "Last seen" column reads; ticks every 30 s.
    public private(set) var now: Date
    public private(set) var verification: [VerifyKey: VerifyState] = [:]
    /// The value a control asked for and the device has not settled yet (D-96): what the control shows, so it
    /// follows the drag and an echo of an earlier write never moves the thumb backwards.
    public private(set) var pending: [VerifyKey: JSONValue] = [:]
    /// What the device event log records, as last read; `nil` until read or while the runtime is stopped (D-85).
    var logRecording: DeviceLogRecording?
    /// The open page's newest logged change per capability ("Changed … ago"); `nil` while the log is off, before
    /// the read finishes, or after it failed.
    var pageChanges: DeviceLastChanges?
    /// While the log is off: the capabilities the log holds rows of for the open page's device ("View history").
    var pageLogged: LoggedCapabilities?
    /// The capability whose "Leave out of the device event log…" confirmation is up.
    var exclusionPrompt: Capability?

    @ObservationIgnored private let hubProvider: @Sendable () async -> DeviceHub?
    @ObservationIgnored private let isRunning: @Sendable () async -> Bool
    @ObservationIgnored private let wakeRuntime: @Sendable () async -> Void
    @ObservationIgnored private let statusProvider: @MainActor () -> RuntimeStatus
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private let verifyDelay: Duration
    @ObservationIgnored let deviceLog: DeviceLogAccess
    @ObservationIgnored var logTask: Task<Void, Never>?
    /// "Record again" (DevicesModel+Log): not cancelled by a refresh or `stop()`, so the write commits.
    @ObservationIgnored var exclusionTask: Task<Void, Never>?
    @ObservationIgnored var logGeneration = 0
    @ObservationIgnored private var hub: DeviceHub?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    /// Follows the device event log's flushes while the section is showing (`deviceLogFlushed()`).
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    /// Flushes handled since this model was made (tests).
    @ObservationIgnored var logFlushesSeen = 0
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var generations: [VerifyKey: Int] = [:]
    @ObservationIgnored private var earlyValues: [VerifyKey: JSONValue] = [:]
    @ObservationIgnored private let writer: LatestWinsWriter<VerifyKey, JSONValue>
    @ObservationIgnored private var confirmTasks: [VerifyKey: Task<Void, Never>] = [:]
    /// The last write per key whose backend wrote something other than what was asked (snapped, clamped): a release
    /// of that same value is not sent again, and the control shows what was written, not the asked-for value.
    /// The device's value of each key when its current run of writes started (before the first write while no
    /// write or verification was in progress): a read-back equal to it means the device ignored the write (D-114).
    @ObservationIgnored private var previousValues: [VerifyKey: JSONValue] = [:]
    @ObservationIgnored private var lastSubstitution: [VerifyKey: (asked: JSONValue, written: JSONValue)] = [:]
    /// Set while a search or filter opens the group, so that opening is not remembered.
    @ObservationIgnored var isRevealingOtherAccessories = false
    /// The open page's device name, for the notice when it leaves the Home.
    @ObservationIgnored var openedName = ""
    @ObservationIgnored var focusTokens = 0
    /// The table's open header menu (D-106); `DevicesView` hosts it, the header buttons and the chips use it.
    @ObservationIgnored let headerMenus = TableHeaderMenuCenter()

    /// The app's models: the runtime's hub and the observer's status.
    public convenience init(appModel: AppModel, verifyDelay: Duration = .seconds(1)) {
        let runtime = appModel.runtime
        self.init(
            hubProvider: { await runtime.deviceHub },
            isRunning: { await runtime.status.state == .running },
            wake: { await runtime.wake() },
            status: { [observer = appModel.observer] in observer.status },
            defaults: appModel.defaults,
            clock: appModel.now,
            verifyDelay: verifyDelay,
            deviceLog: .runtime(runtime)
        )
    }

    init(
        hubProvider: @escaping @Sendable () async -> DeviceHub?,
        isRunning: @escaping @Sendable () async -> Bool = { true },
        wake: @escaping @Sendable () async -> Void = {},
        status: @escaping @MainActor () -> RuntimeStatus = { RuntimeStatus() },
        defaults: UserDefaults = .standard,
        clock: @escaping @MainActor () -> Date = { Date() },
        pollInterval: Duration = .milliseconds(100),
        verifyDelay: Duration = .seconds(1),
        writeInterval: Duration = DesignTokens.Motion.continuousWriteInterval,
        deviceLog: DeviceLogAccess = .off
    ) {
        self.hubProvider = hubProvider
        self.isRunning = isRunning
        wakeRuntime = wake
        statusProvider = status
        self.defaults = defaults
        self.clock = clock
        self.pollInterval = pollInterval
        self.verifyDelay = verifyDelay
        self.deviceLog = deviceLog
        writer = LatestWinsWriter(interval: writeInterval)
        now = clock()
        otherAccessoriesExpanded = defaults.bool(forKey: Self.otherAccessoriesKey)
        writer.send = { [weak self] key, value, reporting in
            await self?.send(value, for: key, reporting: reporting) ?? .failedUnreported
        }
        writer.drained = { [weak self] key, value in
            self?.drained(key, lastValue: value)
        }
    }

    // MARK: - Lifecycle

    /// Loads the devices once the runtime is running (retrying until it is), then follows the hub's events.
    public func start() {
        guard loadTask == nil else { return }
        loadTask = Task { [weak self] in await self?.load() }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.tick()
            }
        }
    }

    /// The section left (the view disappeared). The model lives for the window (D-101), so its sheets go with the
    /// section: they are drawn over the Devices view only, and one left set would be up again on return, with Back
    /// and Forward blocked under it. The open page and the table's state stay (they are places).
    public func stop() {
        showsAddDevice = false
        flowDraft = nil
        exclusionPrompt = nil
        headerMenus.dismiss()
        loadTask?.cancel()
        eventTask?.cancel()
        flushTask?.cancel()
        tickTask?.cancel()
        logTask?.cancel()
        stopWrites()
        loadTask = nil
        eventTask = nil
        flushTask = nil
        tickTask = nil
    }

    /// The clock moves on: the relative "Last seen" cells read it (every 30 s while the section shows).
    func tick() {
        now = clock()
    }

    /// Between `start()` and `stop()`: the section is showing.
    var isStarted: Bool {
        loadTask != nil
    }

    /// Waits for the initial load (tests).
    public func waitUntilLoaded() async {
        await loadTask?.value
    }

    private func load() async {
        loadState = .waitingForRuntime
        while !Task.isCancelled {
            if await isRunning(), let hub = await hubProvider() {
                self.hub = hub
                break
            }
            try? await Task.sleep(for: pollInterval)
        }
        guard !Task.isCancelled, let hub else { return }
        // Subscribe before listing so no change between the two is lost.
        let stream = await hub.events()
        // `stop()` may have run during that await: a task started now would outlive it and the next `start()`.
        guard !Task.isCancelled else { return }
        eventTask = Task { [weak self] in
            for await event in stream {
                self?.handle(event)
            }
        }
        flushTask = followLogFlushes()
        devices = await hub.devices()
        guard !Task.isCancelled else { return }
        loadState = .loaded
        reconcilePage()
        refreshPageLog()
    }

    /// "Re-sync now" (D-36): the runtime's wake path reconciles by state diff and re-subscribes.
    public func resync() async {
        await wakeRuntime()
        if let hub {
            devices = await hub.devices()
            reconcilePage()
        }
    }

    // MARK: - Live updates

    func handle(_ event: DeviceEvent) {
        switch event {
        case let .stateChanged(id, capability, value, _, at):
            applyState(id, capability, value, at: at)
            noteLoggedChange(of: capability, on: id, at: at)
        case let .reachabilityChanged(id, reachable, at):
            guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
            devices[index].reachable = reachable
            devices[index].lastSeen = at
        case let .deviceAdded(device):
            if let index = devices.firstIndex(where: { $0.id == device.id }) {
                devices[index] = device
            } else {
                devices.append(device)
            }
        case let .deviceRemoved(id):
            devices.removeAll { $0.id == id }
            if selectedID == id {
                selectedID = nil
            }
        case .backendStateChanged:
            break
        }
        if unreachableCount == 0 {
            // The chip leaves at zero (D-82); it comes back off, not still filtering.
            unreachableOnly = false
        }
        reconcilePage()
    }

    private func applyState(_ id: DeviceID, _ capability: Capability, _ value: JSONValue, at date: Date) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[index].state[capability.stringValue] = value
        devices[index].lastSeen = date
        let key = VerifyKey(id, capability)
        guard let state = verification[key] else { return }
        // While a control's value is pending, this may be an echo of an earlier write: it updates the device's value
        // but not what the control shows (D-96).
        if case .writing = state {
            earlyValues[key] = value
        } else {
            verification[key] = VerifyTracker.receive(value, in: state)
        }
    }

    // MARK: - Derived

    public var selectedDevice: Device? {
        selectedID.flatMap { id in devices.first { $0.id == id } }
    }

    public var status: RuntimeStatus {
        statusProvider()
    }

    /// HomeKit's own health numbers (Settings › HomeKit).
    public var health: HomeKitHealth? {
        status.homeKitHealth
    }

    /// The backend state of HomeKit.
    public var backendState: BackendState? {
        status.backendStates[DeviceKit.homeKitBackendID]
    }

    public var healthSummary: HomeKitHealthSummary {
        HomeKitHealthSummary(status: status)
    }

    // MARK: - Writes

    public func state(of capability: Capability, on id: DeviceID) -> VerifyState {
        verification[VerifyKey(id, capability)] ?? .idle
    }

    /// Forgets the device's write statuses (it is no longer selected). A write still in flight finishes, but its
    /// generation moves on so its outcome changes no state, and a verification still waiting is cancelled.
    public func clearVerification(for id: DeviceID) {
        for key in verification.keys where key.device == id {
            verification[key] = nil
        }
        for key in generations.keys where key.device == id {
            generations[key, default: 0] += 1
        }
        for key in confirmTasks.keys where key.device == id {
            confirmTasks.removeValue(forKey: key)?.cancel()
        }
        for key in earlyValues.keys where key.device == id {
            earlyValues[key] = nil
        }
        for key in pending.keys where key.device == id {
            pending[key] = nil
        }
        lastSubstitution = lastSubstitution.filter { $0.key.device != id }
        previousValues = previousValues.filter { $0.key.device != id }
    }

    /// The device's current value of `capability`: the cached state.
    public func value(of capability: Capability, on id: DeviceID) -> JSONValue? {
        devices.first { $0.id == id }?.value(of: capability)
    }

    /// What a control shows (D-96): the value it asked for while that is not settled, else the device's value.
    public func displayedValue(of capability: Capability, on id: DeviceID) -> JSONValue? {
        pending[VerifyKey(id, capability)] ?? value(of: capability, on: id)
    }

    /// A control's new value (D-31, D-96), called on every change of a drag: shown at once, written latest-wins
    /// with at most one write in flight per device and capability. Never waits for the device.
    public func set(_ capability: Capability, _ value: JSONValue, on id: DeviceID) {
        guard let key = accept(capability, value, id) else { return }
        pending[key] = value
        writer.submit(value, for: key)
    }

    /// The value on release (D-96): sent unless this drag already sent exactly that value.
    public func release(_ capability: Capability, _ value: JSONValue, on id: DeviceID) {
        guard let key = accept(capability, value, id) else { return }
        // A skipped release shows its value only while something will still settle it; otherwise `pending` would
        // outlive every write and the control would stop following the device.
        let queued = writer.finish(value, for: key)
        if queued || writer.isActive(key) || confirmTasks[key] != nil {
            let substitution = lastSubstitution[key]
            pending[key] = !queued && substitution?.asked == value ? substitution?.written ?? value : value
        }
    }

    /// A manual write (D-31): `set`, then waits until the write is sent and verified — Verifying… until a
    /// notification carrying the value arrives or a read-back one `verifyDelay` later confirms (PRD §7.2 A2).
    public func write(_ capability: Capability, _ value: JSONValue, to id: DeviceID) async {
        set(capability, value, on: id)
        await settle(capability, on: id)
    }

    /// Waits until every write of `capability` on `id` is sent and its verification has finished.
    func settle(_ capability: Capability, on id: DeviceID) async {
        let key = VerifyKey(id, capability)
        await writer.drain(key)
        await confirmTasks[key]?.value
    }

    /// No write, wait or verification is running and no control shows a value the device has not settled (tests).
    var writesAreIdle: Bool {
        pending.isEmpty && confirmTasks.isEmpty && !writer.hasActivePumps
    }

    /// Validates a control's value, showing the problem as the row's status when there is one.
    private func accept(_ capability: Capability, _ value: JSONValue, _ id: DeviceID) -> VerifyKey? {
        let key = VerifyKey(id, capability)
        guard hub != nil else { return nil }
        if let problem = writeProblem(capability, value, id) {
            verification[key] = .failed(problem)
            return nil
        }
        return key
    }

    /// One write through the hub (the `LatestWinsWriter` calls it, one at a time per key). A reported failure
    /// drops any waiting value and returns the control to the device's reported value (D-96). A failure whose
    /// status was cleared meanwhile (`stop()`, a deselection) shows nothing, and a value asked for since still goes
    /// out. An unreported write (after `stop()`) touches no status at all.
    private func send(
        _ value: JSONValue, for key: VerifyKey, reporting: Bool
    ) async -> LatestWinsWriter<VerifyKey, JSONValue>.Outcome {
        guard let hub else {
            pending[key] = nil
            return .failed
        }
        guard reporting else {
            do {
                let written = try await hub.write(key.device, key.capability, value)
                return applyWritten(written, asked: value, for: key)
            } catch {
                Self.logWriteFailure(error)
                return .failedUnreported
            }
        }
        let generation = (generations[key] ?? 0) + 1
        generations[key] = generation
        earlyValues[key] = nil
        confirmTasks.removeValue(forKey: key)?.cancel()
        if verification[key]?.isBusy != true {
            previousValues[key] = self.value(of: key.capability, on: key.device)
        }
        verification[key] = .writing
        let written: JSONValue
        do {
            written = try await hub.write(key.device, key.capability, value)
        } catch {
            Self.logWriteFailure(error)
            if generations[key] == generation {
                verification[key] = .failed(Self.message(for: error))
                pending[key] = nil
                return .failed
            }
            // The status of this write was cleared while it was in flight: no longer ours to show.
            if !writer.isWaiting(key) {
                pending[key] = nil
            }
            return .failedUnreported
        }
        return applyWritten(written, asked: value, for: key)
    }

    /// Every write of `key` went out and the last succeeded, writing `lastValue` (the value as the backend wrote it,
    /// snapped to the device's step: ADR 0034 §6): only that value is verified. The writer never calls this for a
    /// cancelled pump, so no confirmation starts after `stop()`.
    private func drained(_ key: VerifyKey, lastValue: JSONValue) {
        guard let hub, let generation = generations[key] else {
            pending[key] = nil
            return
        }
        var state = VerifyState.verifying(expected: lastValue)
        if let early = earlyValues.removeValue(forKey: key) {
            state = VerifyTracker.receive(early, in: state)
        }
        verification[key] = state
        guard case .verifying = state else {
            pending[key] = nil
            return
        }
        confirmTasks[key] = Task { [weak self] in
            await self?.confirm(key, generation: generation, hub: hub)
            self?.confirmEnded(key, generation: generation)
        }
    }

    private func confirmEnded(_ key: VerifyKey, generation: Int) {
        if generations[key] == generation {
            confirmTasks[key] = nil
        }
    }

    /// `stop()`: values the user released still go out (D-96), unreported: the writer's pump for that key keeps
    /// running until its last value is sent, then ends; the waiting value of a drag not released yet is dropped.
    /// Verifications are cancelled. Every control shows the device's value again; Writing… / Verifying… rows go
    /// back to no status (the outcome is unknown), finished outcomes stay. Generations move on so a write returning
    /// late changes no state.
    private func stopWrites() {
        writer.stopReporting()
        for task in confirmTasks.values {
            task.cancel()
        }
        confirmTasks = [:]
        pending = [:]
        earlyValues = [:]
        lastSubstitution = [:]
        previousValues = [:]
        for key in generations.keys {
            generations[key, default: 0] += 1
        }
        for (key, state) in verification where state.isBusy {
            verification[key] = nil
        }
    }

    /// Waits `verifyDelay`, then reads the value back unless a notification already settled the state. Either way
    /// the control then shows the device's value again, unless a newer write has started (D-96).
    private func confirm(_ key: VerifyKey, generation: Int, hub: DeviceHub) async {
        try? await Task.sleep(for: verifyDelay)
        guard !Task.isCancelled, generations[key] == generation else { return }
        if case .verifying? = verification[key] {
            let readBack = try? await hub.read(key.device, key.capability)
            guard !Task.isCancelled, generations[key] == generation else { return }
            // A notification may have settled the state while the read was in flight (the adapter publishes one
            // just before the read returns): it stays, with the value it carried; the shown value is released below
            // either way.
            if let current = verification[key], case .verifying = current {
                verification[key] = VerifyTracker.finish(current, readBack: readBack, previous: previousValues[key])
                if let readBack, let index = devices.firstIndex(where: { $0.id == key.device }) {
                    devices[index].state[key.capability.stringValue] = readBack
                }
            }
        }
        if !writer.isActive(key) {
            pending[key] = nil
        }
    }
}

public extension DevicesModel {
    func toggleSort(_ column: DeviceSortColumn) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = true
        }
    }
}

// MARK: - Write helpers

extension DevicesModel {
    private func writeProblem(_ capability: Capability, _ value: JSONValue, _ id: DeviceID) -> String? {
        Self.writeProblem(capability, value, on: devices.first { $0.id == id })
    }

    /// Why a manual write of `value` to `capability` on `device` cannot go out, `nil` when it can: a capability
    /// that is not writable or that this device's HomeKit implementation marks read-only (D-113,
    /// ``Device/canWrite(_:)``), a value the device cannot take (a report-only word such as a lock's Jammed or a
    /// heater-cooler's Off, ``Capability/validateWrite(_:on:)``, ADR 0034 §5), or an unreachable device.
    nonisolated static func writeProblem(_ capability: Capability, _ value: JSONValue, on device: Device?) -> String? {
        if !capability.isWritable {
            return "Not writable."
        }
        if let device, device.capabilities.contains(capability), !device.canWrite(capability) {
            return "Read only on this device."
        }
        if !capability.validateWrite(value, on: device?.type) {
            return "Invalid value."
        }
        if device?.reachable != true {
            return "Device is unreachable."
        }
        return nil
    }

    /// A write went out: `written` is what `DeviceHub.write` says it wrote (`null` when the backend could not say,
    /// then the value asked for stands). The device's cached value becomes it, and while no newer value waits the
    /// control shows it too (the knob moves to the snapped value, D-115). Returns the writer's outcome: `.written`
    /// when it differs from `asked`, so verification expects the written value.
    private func applyWritten(
        _ written: JSONValue, asked: JSONValue, for key: VerifyKey
    ) -> LatestWinsWriter<VerifyKey, JSONValue>.Outcome {
        let value = written.isNull ? asked : written
        if let index = devices.firstIndex(where: { $0.id == key.device }) {
            devices[index].state[key.capability.stringValue] = value
        }
        guard value != asked else {
            lastSubstitution[key] = nil
            return .sent
        }
        lastSubstitution[key] = (asked, value)
        if pending[key] == asked, !writer.isWaiting(key) {
            pending[key] = value
        }
        return .written(value)
    }

    private static func logWriteFailure(_ error: any Error) {
        logger.error("write failed: \(logDescription(of: error), privacy: .public)")
    }

    /// What a public log line may say about a write error: device errors carry device ids and values, so only the
    /// error's code, or its type for any other error.
    static func logDescription(of error: any Error) -> String {
        (error as? DeviceError)?.code ?? String(describing: type(of: error))
    }

    static func message(for error: any Error) -> String {
        if let error = error as? DeviceError {
            switch error {
            case .unreachable: return "Device is unreachable."
            case .notWritable: return "Not writable."
            case .invalidValue: return "Invalid value."
            default: return "Write failed (\(error.code))."
            }
        }
        return error.localizedDescription
    }
}
