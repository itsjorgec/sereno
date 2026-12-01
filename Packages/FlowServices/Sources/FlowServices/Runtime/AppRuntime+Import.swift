// AppRuntime+Import — saving an imported Flow (PRD §10; ADR 0029 §1, D-39). FlowUI's import sheet builds the Flow
// from the `.flow.json` with `FlowImporter` and hands it here. Also the capability alias section of a backup
// (ADR 0037 §6).

import FlowEngine
import FlowFormat
import FlowStore
import Foundation

public extension AppRuntime {
    /// Saves an imported Flow **disabled** and applies it, so none of its triggers register until the user turns
    /// it on.
    ///
    /// - `replacing` a stored Flow's id ("Replace"): the Flow is saved under that id, so the repository bumps the
    ///   stored version as any save does and its history keeps the previous graph.
    /// - `nil` ("Import as copy", or no conflict): a new `FlowID`.
    ///
    /// Either way every action gets a fresh `ActionID` and the slug is made unique against the other Flows of its
    /// home (`Slug.uniqued(against:)`, `evening` → `evening_2`); a replace keeps its slug unless another Flow took it.
    ///
    /// The home (ADR 0041 §3): a replaced Flow keeps its own; otherwise `flow.homeID` when the caller set one
    /// (Duplicate to home, MCP), else the selected home (paste, import).
    /// - Throws: ``AppRuntimeError/notRunning``; ``AppRuntimeError/flowNotFound(_:)`` when `existingID` is not
    ///   stored.
    @discardableResult
    func importFlow(_ flow: Flow, replacing existingID: FlowID?) async throws -> Flow {
        guard let system else { throw AppRuntimeError.notRunning }
        if let existingID {
            guard try await system.flows.flow(id: existingID) != nil else {
                throw AppRuntimeError.flowNotFound(existingID)
            }
        }
        let id = existingID ?? FlowID()
        var imported = flow
        if let existingID, let stored = try await system.flows.flow(id: existingID) {
            imported.homeID = stored.homeID
        } else if imported.homeID == nil {
            imported.homeID = await homeForNewFlow()
        }
        try await ensureHomeStored(imported.homeID, in: system)
        let taken = try await system.flows.flows(in: imported.homeID).filter { $0.id != id }.map(\.slug)
        imported.id = id
        imported.slug = flow.slug.uniqued(against: taken)
        imported.enabled = false
        imported.version = 1
        imported.createdAt = nil
        imported.updatedAt = nil
        imported.actions = flow.actions.map { action in
            var fresh = action
            fresh.id = ActionID()
            return fresh
        }
        let saved = try await system.flows.save(imported, at: clock.now)
        await apply(flow: saved)
        return saved
    }

    /// Tells the UI that `ids` were written to the store from outside it (an MCP save): publishes
    /// ``RuntimeEvent/flowsChangedInStore(_:)`` so the Flows list adds or reloads each one without a relaunch.
    func announceFlowsChanged(_ ids: [FlowID]) {
        guard !ids.isEmpty else { return }
        let event = RuntimeEvent.flowsChangedInStore(ids)
        bus.publish(event)
        onEvent?(event)
    }

    /// Where a backup's Flows and dashboards go on this Mac (ADR 0041 open question 4, H10): each of the backup's
    /// home refs mapped to the one present home here with exactly its name. A ref whose name is missing or repeated
    /// is left out, so a restored Flow under it is saved without a home and the assignment pass places it, and a
    /// dashboard under it becomes All homes. There is no restore UI yet; a restore path reads
    /// `backup.flowHome(at:mapping:)` / `dashboardHome(at:mapping:)` with this mapping. Empty for a backup older
    /// than version 5 or while stopped.
    func backupHomeMapping(for backup: BackupDocument) async -> [String: HomeID] {
        guard let system, !backup.homes.isEmpty,
              let present = try? await HomeRepository(database: system.database).homes()
        else { return [:] }
        return backup.homeMapping(to: present.map { ($0.id, $0.name) })
    }

    /// Restores the custom capability aliases of a backup (ADR 0037 §6): a version 3 backup replaces the whole
    /// table with its `capability_aliases`, every alias with **Writable off**, and installs it in the hub at once. A
    /// version 1 or 2 backup has no such section and leaves the table as it is; returns `nil` then, else how many
    /// aliases were stored.
    /// - Throws: ``AppRuntimeError/notRunning``; ``CapabilityAliasRuntimeError`` or ``CapabilityAliasMappingError``
    ///   when an alias breaks a rule (nothing is stored then).
    @discardableResult
    func restoreCapabilityAliases(from backup: BackupDocument) async throws -> Int? {
        guard system != nil else { throw AppRuntimeError.notRunning }
        guard backup.formatVersion >= Self.backupVersionWithCapabilityAliases else { return nil }
        return try await replaceCapabilityAliases(with: backup.capabilityAliases)
    }
}

public extension AppRuntime {
    /// Restores the approval channels of a backup (ADR 0040 §6): a version 4 backup replaces every channel with its
    /// `approval_channels` (a channel whose slug exists here keeps its id, so open questions still find it; the
    /// built-in `mac` row keeps its fixed id). Pending questions and the `approvals.*` settings are untouched. A
    /// restored remote channel works once its credentials exist on this Mac. Returns `nil` for an older backup (the
    /// channels stay as they are), else how many channels are stored.
    /// - Throws: ``AppRuntimeError/notRunning``; `ApprovalChannelRepositoryError` or
    ///   ``ApprovalRuntimeError/unknownChannelKind(_:)`` when an entry breaks a rule (nothing is stored then).
    @discardableResult
    func restoreApprovalChannels(from backup: BackupDocument) async throws -> Int? {
        guard let system else { throw AppRuntimeError.notRunning }
        guard backup.formatVersion >= Self.backupVersionWithApprovalChannels else { return nil }
        let repository = ApprovalChannelRepository(database: system.database)
        let existing = try await Dictionary(
            repository.list().map { ($0.slug, $0.id) }, uniquingKeysWith: { first, _ in first }
        )
        let now = await clock.now
        let records = try backup.approvalChannels.map { entry in
            guard let kind = ApprovalChannelRecord.Kind(rawValue: entry.kind) else {
                throw ApprovalRuntimeError.unknownChannelKind(entry.kind)
            }
            var config = entry.config
            // The bot's access token goes to `service_url`: a backup cannot point it outside the Bot Framework hosts.
            if kind == .teams, let url = config[TeamsInstall.serviceURLKey]?.stringValue,
               !TeamsInstall.isAllowedServiceURL(url)
            {
                config[TeamsInstall.serviceURLKey] = nil
            }
            return ApprovalChannelRecord(
                id: kind == .mac ? ApprovalChannelRecord.macChannelID : existing[entry.slug] ?? UUID(),
                slug: entry.slug, kind: kind, name: entry.name, enabled: entry.enabled,
                config: .object(config), createdAt: now, updatedAt: now
            )
        }
        try await refuseStrandingOpenQuestions(system, replacing: repository.list(), with: records)
        let stored = try await repository.replaceAll(with: records)
        await refreshApprovalListener(system)
        bus.publish(.approvalsChanged)
        return stored.count
    }
}

extension AppRuntime {
    /// The Settings rule (D-146) on the restore path: a channel with open questions may not disappear, turn off or
    /// change kind, or its questions could never be answered.
    /// - Throws: ``ApprovalRuntimeError/channelHasOpenQuestions(_:)``.
    func refuseStrandingOpenQuestions(
        _ system: RuntimeSystem,
        replacing current: [ApprovalChannelRecord],
        with records: [ApprovalChannelRecord]
    ) async throws {
        let incoming = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        for channel in current {
            guard let next = incoming[channel.id] else {
                // `replaceAll` keeps the built-in `mac` row when the backup has none.
                if channel.id == ApprovalChannelRecord.macChannelID {
                    continue
                }
                try await refuseIfOpen(system, channel)
                continue
            }
            if next.kind != channel.kind || channel.enabled && !next.enabled {
                try await refuseIfOpen(system, channel)
            }
        }
    }

    private func refuseIfOpen(_ system: RuntimeSystem, _ channel: ApprovalChannelRecord) async throws {
        let open = try await system.approvals.openQuestionCount(channelID: channel.id)
        guard open == 0 else { throw ApprovalRuntimeError.channelHasOpenQuestions(open) }
    }

    /// The first `BackupDocument.formatVersion` that carries `capability_aliases`.
    static let backupVersionWithCapabilityAliases = 3
    /// The first `BackupDocument.formatVersion` that carries `approval_channels` (ADR 0040 §6).
    static let backupVersionWithApprovalChannels = 4
}
