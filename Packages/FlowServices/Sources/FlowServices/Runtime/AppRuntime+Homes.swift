// AppRuntime+Homes — the runtime side of multiple homes (ADR 0041): the `homes` cache kept from the hub, the home
// assignment pass (§10) and its one-time notice (D-161), the home a new Flow gets (§3), per-home status counts
// (open question 3), the per-home solar location (open question 1) and the Mac notification subtitle (open
// question 6). Home ids and names are user data: log lines carry counts only (§11).

import DeviceKit
import FlowEngine
import FlowStore
import Foundation

/// One home in ``RuntimeStatus/homes`` (ADR 0041 §8, open question 3): the menu bar and the status item keep
/// counting every home; this is the per-home breakdown for Settings › HomeKit and MCP `runtime_status`.
public struct HomeStatus: Sendable, Hashable, Identifiable {
    public var id: HomeID
    public var name: String
    public var isPrimary: Bool
    /// `false` is a home shared with the user (open question 2: a "Shared" tag); `nil` when unknown (HomeKit not
    /// connected yet).
    public var isAdministrator: Bool?
    /// The home the window shows (`homes.selected`, else the primary home).
    public var isSelected: Bool
    /// The home is gone from HomeKit (open question 5); its Flows keep running as they are.
    public var isRemoved: Bool
    /// Devices the hub knows in this home now (0 while HomeKit is not connected).
    public var deviceCount: Int
    public var flowCount: Int
    public var enabledFlowCount: Int

    public init(
        id: HomeID, name: String, isPrimary: Bool = false, isAdministrator: Bool? = nil, isSelected: Bool = false,
        isRemoved: Bool = false, deviceCount: Int = 0, flowCount: Int = 0, enabledFlowCount: Int = 0
    ) {
        self.id = id
        self.name = name
        self.isPrimary = isPrimary
        self.isAdministrator = isAdministrator
        self.isSelected = isSelected
        self.isRemoved = isRemoved
        self.deviceCount = deviceCount
        self.flowCount = flowCount
        self.enabledFlowCount = enabledFlowCount
    }
}

/// The one-time notice after the home assignment pass (ADR 0041 §10, D-161): the Flows that are mixed (devices in
/// several homes), narrowed (`"any"` now means their home only) or that call a Flow now in another home. Kept until
/// ``AppRuntime/dismissHomeAssignmentNotice()``; written only when more than one home exists.
public struct HomeAssignmentNotice: Sendable, Hashable {
    public var mixed: [FlowID]
    public var narrowed: [FlowID]
    public var crossHomeCalls: [FlowID]
    /// Flows left without a home because their slug is taken in the home they would go to: rename, then they are
    /// assigned on the next save.
    public var slugClashes: [FlowID]

    public init(
        mixed: [FlowID] = [], narrowed: [FlowID] = [], crossHomeCalls: [FlowID] = [], slugClashes: [FlowID] = []
    ) {
        self.mixed = mixed
        self.narrowed = narrowed
        self.crossHomeCalls = crossHomeCalls
        self.slugClashes = slugClashes
    }

    public var isEmpty: Bool {
        mixed.isEmpty && narrowed.isEmpty && crossHomeCalls.isEmpty && slugClashes.isEmpty
    }

    /// The settings value: `{ "mixed": [ids], "narrowed": [ids], "cross_home_calls": [ids] }`.
    var json: JSONValue {
        let ids = { (list: [FlowID]) in JSONValue.array(list.map { .string($0.description) }) }
        return [
            "mixed": ids(mixed), "narrowed": ids(narrowed), "cross_home_calls": ids(crossHomeCalls),
            "slug_clashes": ids(slugClashes),
        ]
    }

    init(json: JSONValue) {
        let ids = { (key: String) in
            (json[key]?.arrayValue ?? [])
                .compactMap { $0.stringValue.flatMap(UUID.init(uuidString:)).map(FlowID.init(uuid:)) }
        }
        self.init(
            mixed: ids("mixed"), narrowed: ids("narrowed"), crossHomeCalls: ids("cross_home_calls"),
            slugClashes: ids("slug_clashes")
        )
    }

    /// `self` with `other`'s ids added, each once, in order.
    func merged(with other: HomeAssignmentNotice) -> HomeAssignmentNotice {
        let union = { (first: [FlowID], second: [FlowID]) in first + second.filter { !first.contains($0) } }
        return HomeAssignmentNotice(
            mixed: union(mixed, other.mixed),
            narrowed: union(narrowed, other.narrowed),
            crossHomeCalls: union(crossHomeCalls, other.crossHomeCalls),
            slugClashes: union(slugClashes, other.slugClashes)
        )
    }
}

extension AppRuntime {
    /// The settings key holding the unseen ``HomeAssignmentNotice``. Never exported or backed up.
    static let homeAssignmentNoticeKey = "homes.assignment_notice"
}

// MARK: - Public API

public extension AppRuntime {
    /// The notice the Flows list shows once (D-161), or `nil` when there is none or the runtime is stopped. Flows
    /// deleted since are left out.
    func homeAssignmentNotice() async -> HomeAssignmentNotice? {
        guard let system, let value = try? await system.database.setting(Self.homeAssignmentNoticeKey) else {
            return nil
        }
        let stored = HomeAssignmentNotice(json: value)
        let present = await Set(((try? system.flows.allFlows()) ?? []).map(\.id))
        let notice = HomeAssignmentNotice(
            mixed: stored.mixed.filter(present.contains),
            narrowed: stored.narrowed.filter(present.contains),
            crossHomeCalls: stored.crossHomeCalls.filter(present.contains),
            slugClashes: stored.slugClashes.filter(present.contains)
        )
        return notice.isEmpty ? nil : notice
    }

    /// Forgets the notice: it is not shown again.
    func dismissHomeAssignmentNotice() async throws {
        guard let system else { throw AppRuntimeError.notRunning }
        try await system.database.setSetting(Self.homeAssignmentNoticeKey, to: .null)
    }

    /// The home the window shows (ADR 0041 §2): the stored `homes.selected` while that home is present, else the
    /// primary home; `nil` with no home known or while stopped.
    func selectedHome() async -> HomeID? {
        guard let system else { return nil }
        let homes = HomeRepository(database: system.database)
        if let stored = try? await system.database.selectedHome(),
           let record = try? await homes.home(stored), record.removedAt == nil
        {
            return stored
        }
        return await (try? homes.primaryHome())??.id
    }

    /// Stores the selection (`nil` forgets it). Scopes what the UI shows, never what runs (§2).
    func selectHome(_ home: HomeID?) async throws {
        guard let system else { throw AppRuntimeError.notRunning }
        try await system.database.setSelectedHome(home)
    }

    /// Stores the home's own location for its solar schedules (open question 1), or clears it with `nil`; every
    /// solar schedule is re-registered so the new location applies at once.
    ///
    /// - Throws: `HomeRepositoryError` for an unknown home or an out-of-range value; ``AppRuntimeError/notRunning``.
    func setHomeLocation(_ home: HomeID, _ location: (latitude: Double, longitude: Double)?) async throws {
        guard let system else { throw AppRuntimeError.notRunning }
        try await HomeRepository(database: system.database).setLocation(of: home, location)
        await locationChanged()
    }

    /// Reads the hub's homes into the `homes` cache and runs the assignment pass now (what the runtime does on its
    /// own after connecting and on every home change). Returns the pass's result, `nil` when nothing was assigned.
    @discardableResult
    func refreshHomes() async -> HomeAssignment? {
        guard let system else { return nil }
        return await syncHomes(system)
    }
}

// MARK: - The homes cache and the assignment pass

extension AppRuntime {
    /// A task that syncs the cache on every `hub.homeChanges()` report.
    func watchHomes(_ system: RuntimeSystem) async -> Task<Void, Never> {
        let changes = await system.hub.homeChanges()
        return Task { [weak self] in
            for await _ in changes {
                await self?.syncHomes(system)
            }
        }
    }

    /// Upserts the hub's homes into `homes` (primary as `HomeInfo.primary(of:)` says), marks the cached homes the hub
    /// no longer reports removed (open question 5: their Flows stay, enabled or not; a home that returns is cleared by
    /// the upsert), then, once the stored Flows are loaded, assigns a home to every Flow without one (§10) and
    /// re-applies those Flows so their triggers carry the home, and records which home owns each plain Webhook secret
    /// name (``claimWebhookSecrets(_:)``). With no homes reported nothing happens.
    ///
    /// Syncs run one at a time, in call order: the hub's home report, the connect task, `reloadFlows()` and an editor
    /// save can all ask at once, and two interleaved passes would each see the other's Flows as unassigned. (The pass
    /// itself applies only Flows that now have a home, so it never asks for another sync from inside.)
    @discardableResult
    func syncHomes(_ system: RuntimeSystem) async -> HomeAssignment? {
        let previous = homeSync
        let task = Task { [weak self] () -> HomeAssignment? in
            _ = await previous?.value
            return await self?.syncHomesNow(system)
        }
        homeSync = task
        return await task.value
    }

    private func syncHomesNow(_ system: RuntimeSystem) async -> HomeAssignment? {
        guard self.system != nil else { return nil }
        let homes = await system.hub.homes
        guard !homes.isEmpty else { return nil }
        let repository = HomeRepository(database: system.database)
        let primary = HomeInfo.primary(of: homes)?.id
        let now = await clock.now
        do {
            try await repository.upsert(
                homes.map { HomeUpsert(id: $0.id, name: $0.name, isPrimary: $0.id == primary) }, at: now
            )
            let removed = try await repository.markRemoved(allExcept: Set(homes.map(\.id)), at: now)
            if !removed.isEmpty {
                Self.logger.notice("homes missing count=\(removed.count, privacy: .public)")
            }
        } catch {
            Self.logger.error("homes cache not written: \(type(of: error), privacy: .public)")
            return nil
        }
        // The pass needs every Flow and every backend's devices (ADR 0041 §10 rule 1); the connect task and
        // `reloadFlows()` each sync again once their half is in.
        guard flowsLoaded, devicesConnected else { return nil }
        let result = await assignHomes(system, homes: homes)
        await claimWebhookSecrets(system)
        return result
    }

    private func assignHomes(_ system: RuntimeSystem, homes: [HomeInfo]) async -> HomeAssignment? {
        let flows: [Flow]
        do {
            flows = try await system.flows.allFlows()
        } catch {
            Self.logger.error("home assignment could not read Flows: \(type(of: error), privacy: .public)")
            return nil
        }
        guard flows.contains(where: { $0.homeID == nil }) else { return nil }
        var deviceHomes: [String: HomeID] = [:]
        for device in await system.hub.devices() {
            if let home = device.home?.id {
                deviceHomes[device.id.rawValue] = home
            }
        }
        var plan = HomeAssignment.plan(flows: flows, deviceHomes: deviceHomes, homes: homes)
        guard !plan.assignments.isEmpty else { return nil }
        let assigned: Set<FlowID>
        do {
            assigned = try await system.flows.assignHomes(plan.assignments)
        } catch {
            Self.logger.error("home assignment not written: \(type(of: error), privacy: .public)")
            return nil
        }
        plan.slugClashes = await stillUnassigned(Set(plan.assignments.keys).subtracting(assigned), in: system)
        plan.assignments = plan.assignments.filter { assigned.contains($0.key) }
        plan.mixed.formIntersection(assigned)
        plan.narrowed.formIntersection(assigned)
        plan.crossHomeCalls.formIntersection(assigned)
        Self.logger.notice("\(plan.logLine, privacy: .public)")
        var reloaded: [FlowID] = []
        for id in assigned.sorted(by: { $0.description < $1.description }) {
            guard let flow = try? await system.flows.flow(id: id) else { continue }
            await apply(flow: flow)
            reloaded.append(id)
        }
        if homes.count > 1 || !plan.slugClashes.isEmpty, plan.needsNotice {
            await storeNotice(plan, in: system)
        }
        if !reloaded.isEmpty {
            let event = RuntimeEvent.flowsChangedInStore(reloaded)
            bus.publish(event)
            onEvent?(event)
        }
        return plan
    }

    /// The planned Flows the store did not assign that are still stored without a home: slug clashes. A Flow deleted,
    /// or given a home by a save, meanwhile is neither.
    private func stillUnassigned(_ ids: Set<FlowID>, in system: RuntimeSystem) async -> Set<FlowID> {
        var result: Set<FlowID> = []
        for id in ids {
            if let flow = try? await system.flows.flow(id: id), flow.homeID == nil {
                result.insert(id)
            }
        }
        return result
    }

    private func storeNotice(_ plan: HomeAssignment, in system: RuntimeSystem) async {
        let sorted = { (ids: Set<FlowID>) in ids.sorted { $0.description < $1.description } }
        var notice = HomeAssignmentNotice(
            mixed: sorted(plan.mixed), narrowed: sorted(plan.narrowed), crossHomeCalls: sorted(plan.crossHomeCalls),
            slugClashes: sorted(plan.slugClashes)
        )
        if let value = try? await system.database.setting(Self.homeAssignmentNoticeKey) {
            notice = HomeAssignmentNotice(json: value).merged(with: notice)
        }
        do {
            try await system.database.setSetting(Self.homeAssignmentNoticeKey, to: notice.json)
        } catch {
            Self.logger.error("home assignment notice not stored: \(type(of: error), privacy: .public)")
        }
    }

    /// The home a new, pasted or imported Flow goes to (§3): the selected home, else the primary one; `nil` with
    /// no home known.
    func homeForNewFlow() async -> HomeID? {
        await selectedHome()
    }

    /// Makes sure `home` is a row of `homes` before a Flow is saved with it (`flows.home_id` references it): a home
    /// the hub reports is upserted; one it does not know is left to the store, which refuses it.
    func ensureHomeStored(_ home: HomeID?, in system: RuntimeSystem) async throws {
        guard let home, try await HomeRepository(database: system.database).home(home) == nil else { return }
        guard let info = await system.hub.homes.first(where: { $0.id == home }) else { return }
        let primary = await HomeInfo.primary(of: system.hub.homes)?.id
        try await HomeRepository(database: system.database).upsert(
            [HomeUpsert(id: info.id, name: info.name, isPrimary: info.id == primary)], at: clock.now
        )
    }
}

// MARK: - Status and notifications

extension AppRuntime {
    /// The per-home breakdown (open question 3): every cached home, removed ones too, in display order, with the
    /// hub's device counts and the runtime's Flow counts.
    func homesStatus(_ system: RuntimeSystem) async -> [HomeStatus] {
        guard let records = try? await HomeRepository(database: system.database).homes(includingRemoved: true),
              !records.isEmpty
        else { return [] }
        let live = await Dictionary(system.hub.homes.map { ($0.id, $0) }) { first, _ in first }
        let selected = await selectedHome()
        return records.map { record in
            let flows = known.values.filter { $0.home == record.id }
            return HomeStatus(
                id: record.id,
                name: record.name,
                isPrimary: record.isPrimary,
                isAdministrator: live[record.id]?.isAdministrator,
                isSelected: record.id == selected,
                isRemoved: record.removedAt != nil,
                deviceCount: live[record.id]?.deviceCount ?? 0,
                flowCount: flows.count,
                enabledFlowCount: flows.count(where: \.enabled)
            )
        }
    }

    /// The Mac notification subtitle for a Flow in `home` (open question 6): the home's name when more than one
    /// present home exists, else `nil`. Read from the `homes` cache at send time.
    static func homeSubtitle(in database: AppDatabase) -> @Sendable (HomeID?) async -> String? {
        let repository = HomeRepository(database: database)
        return { home in
            guard let home, let homes = try? await repository.homes(), homes.count > 1 else { return nil }
            return homes.first { $0.id == home }?.name
        }
    }
}
