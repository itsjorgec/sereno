// DevicesModel — the Devices view's state (DESIGN §10, task 6.9): the hub's devices, kept live from
// `DeviceHub.events()`, search / Room / Type filters, sort, selection, the detail panel's width, manual writes with
// the "Verifying…" state machine, and the HomeKit health for the pill and Settings › HomeKit.

import DeviceKit
import FlowEngine
import FlowServices
import Foundation
import Observation
import os

@MainActor
@Observable
public final class DevicesModel {
    static let logger = Logger(subsystem: "sereno.ui", category: "devices")
    static let detailWidthKey = "ui.deviceDetail.width"
    static let detailRange = DesignTokens.Metrics.PaneLimits.detailPanel

    /// Every device as last listed, with live updates applied.
    public private(set) var devices: [Device] = []
    public private(set) var loadState: LoadState = .idle
    public var searchText = "" {
        didSet { revealOtherAccessoriesOnMatch() }
    }

    public var roomFilter: String? {
        didSet { revealOtherAccessoriesOnMatch() }
    }

    public var typeFilter: DeviceType? {
        didSet { revealOtherAccessoriesOnMatch() }
    }

    /// The "N unreachable" chip is on: only unreachable devices are listed (D-82). Ignored while none is.
    public var unreachableOnly = false {
        didSet { revealOtherAccessoriesOnMatch() }
    }

    /// Whether the closing "Other accessories" group is open (D-84): collapsed by default, kept for as long as this
    /// model lives (not persisted), and opened by a search or filter that matches one of its devices.
    public var otherAccessoriesExpanded = false
    /// The table's measured width; below `Metrics.devicesNarrowWidth` it takes its narrow layout (D-82).
    public var tableWidth: CGFloat = 0
    public var sortColumn: DeviceSortColumn = .name
    public var sortAscending = true
    /// The device whose detail panel is open.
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
    /// The clock the relative "Last seen" column reads; ticks every 30 s.
    public private(set) var now: Date
    public private(set) var verification: [VerifyKey: VerifyState] = [:]
    public var detailWidth: CGFloat {
        didSet {
            let clamped = PaneLayout.clamp(detailWidth, to: Self.detailRange)
            if clamped != detailWidth {
                detailWidth = clamped
            }
            defaults.set(Double(detailWidth), forKey: Self.detailWidthKey)
        }
    }

    @ObservationIgnored private let hubProvider: @Sendable () async -> DeviceHub?
    @ObservationIgnored private let isRunning: @Sendable () async -> Bool
    @ObservationIgnored private let wakeRuntime: @Sendable () async -> Void
    @ObservationIgnored private let statusProvider: @MainActor () -> RuntimeStatus
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clock: @MainActor () -> Date
    @ObservationIgnored private let pollInterval: Duration
    @ObservationIgnored private let verifyDelay: Duration
    @ObservationIgnored private var hub: DeviceHub?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var eventTask: Task<Void, Never>?
    @ObservationIgnored private var tickTask: Task<Void, Never>?
    @ObservationIgnored private var generations: [VerifyKey: Int] = [:]
    @ObservationIgnored private var earlyValues: [VerifyKey: JSONValue] = [:]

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
            verifyDelay: verifyDelay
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
        verifyDelay: Duration = .seconds(1)
    ) {
        self.hubProvider = hubProvider
        self.isRunning = isRunning
        wakeRuntime = wake
        statusProvider = status
        self.defaults = defaults
        self.clock = clock
        self.pollInterval = pollInterval
        self.verifyDelay = verifyDelay
        now = clock()
        let stored = defaults.object(forKey: Self.detailWidthKey) as? Double
        detailWidth = PaneLayout.clamp(
            stored.map { CGFloat($0) } ?? DesignTokens.Metrics.detailPanelWidth, to: Self.detailRange
        )
    }

    // MARK: - Lifecycle

    /// Loads the devices once the runtime is running (retrying until it is), then follows the hub's events.
    public func start() {
        guard loadTask == nil else { return }
        loadTask = Task { [weak self] in await self?.load() }
        tickTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.now = self?.clock() ?? Date()
            }
        }
    }

    public func stop() {
        loadTask?.cancel()
        eventTask?.cancel()
        tickTask?.cancel()
        loadTask = nil
        eventTask = nil
        tickTask = nil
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
        eventTask = Task { [weak self] in
            for await event in stream {
                self?.handle(event)
            }
        }
        devices = await hub.devices()
        loadState = .loaded
    }

    /// "Re-sync now" (D-36): the runtime's wake path reconciles by state diff and re-subscribes.
    public func resync() async {
        await wakeRuntime()
        if let hub {
            devices = await hub.devices()
        }
    }

    // MARK: - Live updates

    func handle(_ event: DeviceEvent) {
        switch event {
        case let .stateChanged(id, capability, value, _, at):
            applyState(id, capability, value, at: at)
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
    }

    private func applyState(_ id: DeviceID, _ capability: Capability, _ value: JSONValue, at date: Date) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[index].state[capability.stringValue] = value
        devices[index].lastSeen = date
        let key = VerifyKey(id, capability)
        guard let state = verification[key] else { return }
        if case .writing = state {
            earlyValues[key] = value
        } else {
            verification[key] = VerifyTracker.receive(value, in: state)
        }
    }

    // MARK: - Derived

    public var visibleDevices: [Device] {
        DeviceTableListing.visible(devices, query: DeviceQuery(
            search: searchText, room: roomFilter, type: typeFilter, unreachableOnly: showsOnlyUnreachable,
            sortColumn: sortColumn, ascending: sortAscending
        ))
    }

    /// The visible devices outside the "Other accessories" group, and the group's (D-84).
    public var visibleGroups: (main: [Device], other: [Device]) {
        DeviceTableListing.split(visibleDevices)
    }

    /// Search and filters include the "Other accessories" group and open it on a match (D-84).
    private func revealOtherAccessoriesOnMatch() {
        if isNarrowed, !otherAccessoriesExpanded, !visibleGroups.other.isEmpty {
            otherAccessoriesExpanded = true
        }
    }

    /// How many devices are unreachable; the header shows its chip only above zero (D-82).
    public var unreachableCount: Int {
        DeviceTableListing.unreachableCount(in: devices)
    }

    /// Whether the unreachable chip narrows the list: on, and something to show.
    public var showsOnlyUnreachable: Bool {
        unreachableOnly && unreachableCount > 0
    }

    /// Whether a search or a filter narrows the list (the count reads "M of N").
    public var isNarrowed: Bool {
        SectionCount.isSearching(searchText) || roomFilter != nil || typeFilter != nil || showsOnlyUnreachable
    }

    /// The table's narrow layout (D-82).
    public var isNarrow: Bool {
        DeviceTableListing.isNarrow(tableWidth: tableWidth)
    }

    public var rooms: [String] {
        DeviceTableListing.rooms(in: devices)
    }

    public var types: [DeviceType] {
        DeviceTableListing.types(in: devices)
    }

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

    public func toggleSort(_ column: DeviceSortColumn) {
        if sortColumn == column {
            sortAscending.toggle()
        } else {
            sortColumn = column
            sortAscending = true
        }
    }

    // MARK: - Writes

    public func state(of capability: Capability, on id: DeviceID) -> VerifyState {
        verification[VerifyKey(id, capability)] ?? .idle
    }

    public func clearVerification(for id: DeviceID) {
        for key in verification.keys where key.device == id {
            verification[key] = nil
            generations[key] = nil
        }
    }

    /// The device's current value of `capability`: the cached state.
    public func value(of capability: Capability, on id: DeviceID) -> JSONValue? {
        devices.first { $0.id == id }?.value(of: capability)
    }

    /// A manual write (D-31): validates, writes through the hub, then shows Verifying… until a notification
    /// carrying the value arrives or a read-back one `verifyDelay` later confirms (PRD §7.2 A2). Returns after the
    /// outcome is known.
    public func write(_ capability: Capability, _ value: JSONValue, to id: DeviceID) async {
        let key = VerifyKey(id, capability)
        guard let hub else { return }
        if let problem = writeProblem(capability, value, id) {
            verification[key] = .failed(problem)
            return
        }
        let generation = (generations[key] ?? 0) + 1
        generations[key] = generation
        earlyValues[key] = nil
        verification[key] = .writing
        do {
            try await hub.write(id, capability, value)
        } catch {
            Self.logger.error("write failed: \(String(describing: error), privacy: .public)")
            if generations[key] == generation {
                verification[key] = .failed(Self.message(for: error))
            }
            return
        }
        guard generations[key] == generation else { return }
        if let index = devices.firstIndex(where: { $0.id == id }) {
            devices[index].state[capability.stringValue] = value
        }
        var state = VerifyState.verifying(expected: value)
        if let early = earlyValues.removeValue(forKey: key) {
            state = VerifyTracker.receive(early, in: state)
        }
        verification[key] = state
        if case .verifying = state {
            await confirm(key, generation: generation, hub: hub)
        }
    }

    private func writeProblem(_ capability: Capability, _ value: JSONValue, _ id: DeviceID) -> String? {
        if !capability.isWritable {
            return "Not writable."
        }
        if !capability.validate(value) {
            return "Invalid value."
        }
        if devices.first(where: { $0.id == id })?.reachable != true {
            return "Device is unreachable."
        }
        return nil
    }

    /// Waits `verifyDelay`, then reads the value back unless a notification already settled the state.
    private func confirm(_ key: VerifyKey, generation: Int, hub: DeviceHub) async {
        try? await Task.sleep(for: verifyDelay)
        guard generations[key] == generation, let pending = verification[key], case .verifying = pending else { return }
        let readBack = try? await hub.read(key.device, key.capability)
        guard generations[key] == generation, case .verifying = verification[key] else { return }
        verification[key] = VerifyTracker.finish(pending, readBack: readBack)
        if let readBack, let index = devices.firstIndex(where: { $0.id == key.device }) {
            devices[index].state[key.capability.stringValue] = readBack
        }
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
