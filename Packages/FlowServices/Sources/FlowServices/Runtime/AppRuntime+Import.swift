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
    /// Either way every action gets a fresh `ActionID` and the slug is made unique against the other stored Flows
    /// (`Slug.uniqued(against:)`, `evening` → `evening_2`); a replace keeps its slug unless another Flow took it.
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
        let taken = try await system.flows.allFlows().filter { $0.id != id }.map(\.slug)
        var imported = flow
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

extension AppRuntime {
    /// The first `BackupDocument.formatVersion` that carries `capability_aliases`.
    static let backupVersionWithCapabilityAliases = 3
}
