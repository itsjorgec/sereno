// AppRuntime+CapabilityAliases — the seam Settings › Custom capabilities calls (ADR 0037 §7, D-130, D-131).
//
// FlowUI lists, saves, removes, imports and exports the owner's custom capability aliases through these members, the
// way it reaches dashboards through `AppRuntime+Dashboards`. Every change is stored, then the whole table is read
// back and installed in the hub at once (`DeviceHub.setCapabilityAliases(_:)`), then
// `RuntimeEvent.capabilityAliasesChanged` is posted so open views reload. Conversions live in
// `CapabilityAliasMapping.swift`.
//
// Writable is never read from a document: an imported or restored alias is stored with Writable off (ADR 0037 §3,
// §6); only `saveCapabilityAlias(_:)`, the sheet's save, can store it on. Alias names, units and labels are the
// owner's text and never reach a log line: logs carry counts and error types only (ADR 0037 §10).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowStore
import Foundation

/// One device that carries an alias's characteristic, with the value the hub last saw for it.
public struct CapabilityAliasDeviceValue: Sendable, Hashable, Identifiable {
    public var id: DeviceID {
        deviceID
    }

    public var deviceID: DeviceID
    public var deviceName: String
    /// The hub's last known value (`DeviceHub.lastKnownValue`, else the device's snapshot); `nil` when never seen.
    /// Never read from the device log.
    public var value: JSONValue?

    public init(deviceID: DeviceID, deviceName: String, value: JSONValue?) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.value = value
    }
}

/// One stored alias as the Settings pane lists it.
public struct CapabilityAliasListing: Sendable, Hashable, Identifiable {
    /// The characteristic type UUID, upper-cased.
    public var id: String {
        alias.characteristic
    }

    public var alias: CapabilityAlias
    /// The devices the hub holds now that report the characteristic, by name then id.
    public var devices: [CapabilityAliasDeviceValue]
    public var createdAt: Date
    public var updatedAt: Date

    /// How many devices carry the characteristic now.
    public var deviceCount: Int {
        devices.count
    }

    public init(alias: CapabilityAlias, devices: [CapabilityAliasDeviceValue], createdAt: Date, updatedAt: Date) {
        self.alias = alias
        self.devices = devices
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// What an import of a `sereno.capability_aliases` document did, by characteristic.
public struct CapabilityAliasImportResult: Sendable, Hashable {
    /// Characteristics that had no alias here.
    public var added: [String]
    /// Characteristics whose alias here the document's replaced ("Replace").
    public var replaced: [String]
    /// Characteristics whose alias here was kept ("Keep mine").
    public var kept: [String]

    public init(added: [String] = [], replaced: [String] = [], kept: [String] = []) {
        self.added = added
        self.replaced = replaced
        self.kept = kept
    }
}

/// An alias change the runtime refused before anything was stored.
public enum CapabilityAliasRuntimeError: Error, Sendable, Hashable, CustomStringConvertible {
    /// The alias of `characteristic` breaks the rules of ADR 0037 §1 and §2 (a clash with another alias's name is
    /// `.nameTaken` among the problems).
    case invalidAlias(characteristic: String, problems: [CapabilityAlias.Problem])
    /// The document failed `CapabilityAliasesValidator` (error-level issues only).
    case invalidDocument([CapabilityAliasesIssue])

    public var description: String {
        switch self {
        case let .invalidAlias(characteristic, problems):
            "The custom capability \(characteristic) cannot be saved: "
                + problems.map(\.message).joined(separator: " ")
        case let .invalidDocument(issues):
            "The custom capabilities file has problems: "
                + issues.map { "\($0.path): \($0.message)" }.joined(separator: "; ")
        }
    }
}

public extension AppRuntime {
    /// Every stored alias, by name (ignoring case) then characteristic, each with the devices that carry its
    /// characteristic and the hub's last value for each. A row that cannot be read is left out (and logged as a
    /// count).
    /// - Throws: ``AppRuntimeError/notRunning`` while stopped; a store error.
    func capabilityAliases() async throws -> [CapabilityAliasListing] {
        guard let system else { throw AppRuntimeError.notRunning }
        let records = try await CapabilityAliasRepository(database: system.database).list()
        let devices = await system.hub.devices()
        var listings: [CapabilityAliasListing] = []
        for record in records {
            guard let alias = try? CapabilityAliasMapping.alias(from: record) else { continue }
            var carriers: [CapabilityAliasDeviceValue] = []
            for device in devices where device.capabilities.contains(alias.capability) {
                let known = await system.hub.lastKnownValue(device.id, alias.capability)
                carriers.append(CapabilityAliasDeviceValue(
                    deviceID: device.id, deviceName: device.name,
                    value: known ?? device.state[alias.capability.stringValue]
                ))
            }
            carriers.sort { ($0.deviceName, $0.deviceID.rawValue) < ($1.deviceName, $1.deviceID.rawValue) }
            listings.append(CapabilityAliasListing(
                alias: alias, devices: carriers, createdAt: record.createdAt, updatedAt: record.updatedAt
            ))
        }
        return listings
    }

    /// Inserts or updates `alias` by characteristic, Writable as given (the sheet's switch is the confirmation,
    /// ADR 0037 §3). A list is stored in display order. Returns the alias as stored.
    /// - Throws: ``CapabilityAliasRuntimeError/invalidAlias(characteristic:problems:)``;
    ///   ``AppRuntimeError/notRunning``; a store error.
    @discardableResult
    func saveCapabilityAlias(_ alias: CapabilityAlias) async throws -> CapabilityAlias {
        guard let system else { throw AppRuntimeError.notRunning }
        let repository = CapabilityAliasRepository(database: system.database)
        let saved = CapabilityAliasMapping.normalized(alias)
        let others = try await Self.readableAliases(repository.list()).filter {
            $0.characteristic != saved.characteristic
        }
        try Self.check(CapabilityAliasTable(others + [saved]), only: [saved.characteristic])
        let now = await clock.now
        try await repository.upsert(CapabilityAliasMapping.record(from: saved, createdAt: now, updatedAt: now), at: now)
        await capabilityAliasesDidChange(system)
        return saved
    }

    /// Deletes the alias of `characteristic` (any case); returns whether one existed. Stored slugs are untouched
    /// (ADR 0037 §4); Flows relying on a removed Treat as fail with `capability_not_supported` at run time.
    @discardableResult
    func removeCapabilityAlias(characteristic: String) async throws -> Bool {
        guard let system else { throw AppRuntimeError.notRunning }
        let removed = try await CapabilityAliasRepository(database: system.database)
            .remove(characteristic: CapabilityAlias.canonical(characteristic))
        if removed {
            await capabilityAliasesDidChange(system)
        }
        return removed
    }

    /// Imports a pasted `sereno.capability_aliases` document in one transaction. A characteristic with no alias here
    /// is added; one that has an alias here is replaced unless it is in `keepingMine` ("Keep mine", per
    /// characteristic, D-122). Every alias that enters from the document is stored with **Writable off**; a kept one
    /// keeps its own. Nothing is stored when the document or the resulting table breaks a rule.
    /// - Throws: ``CapabilityAliasRuntimeError``, ``CapabilityAliasMappingError``, ``AppRuntimeError/notRunning``.
    @discardableResult
    func importCapabilityAliases(
        _ document: CapabilityAliasesDocument, keepingMine: Set<String> = []
    ) async throws -> CapabilityAliasImportResult {
        guard let system else { throw AppRuntimeError.notRunning }
        let errors = CapabilityAliasesValidator.issues(in: document).filter { $0.severity == .error }
        guard errors.isEmpty else { throw CapabilityAliasRuntimeError.invalidDocument(errors) }
        let keep = Set(keepingMine.map(CapabilityAlias.canonical))
        let incoming = try document.aliases.map(CapabilityAliasMapping.alias(from:))
        let repository = CapabilityAliasRepository(database: system.database)
        let existing = try await repository.list()
        let stored = Dictionary(existing.map { ($0.characteristic, $0) }, uniquingKeysWith: { first, _ in first })
        let now = await clock.now
        var result = CapabilityAliasImportResult()
        var records = Dictionary(existing.map { ($0.characteristic, $0) }, uniquingKeysWith: { first, _ in first })
        for alias in incoming {
            let id = alias.characteristic
            if let mine = stored[id] {
                if keep.contains(id) {
                    if !result.kept.contains(id) {
                        result.kept.append(id)
                    }
                    continue
                }
                records[id] = CapabilityAliasMapping.record(from: alias, createdAt: mine.createdAt, updatedAt: now)
                if !result.replaced.contains(id) {
                    result.replaced.append(id)
                }
            } else {
                records[id] = CapabilityAliasMapping.record(from: alias, createdAt: now, updatedAt: now)
                if !result.added.contains(id) {
                    result.added.append(id)
                }
            }
        }
        let changed = Set(result.added + result.replaced)
        try Self.check(CapabilityAliasTable(Self.readableAliases(Array(records.values))), only: changed)
        guard !changed.isEmpty else { return result }
        try await repository.replaceAll(with: records.values.sorted { $0.characteristic < $1.characteristic })
        await capabilityAliasesDidChange(system)
        return result
    }

    /// Every stored alias (or only those of `characteristics`, any case) as a `sereno.capability_aliases` document,
    /// by characteristic, through `SecretRedactor` like every export. `"writable"` is written `false`.
    func capabilityAliasesDocument(characteristics: Set<String>? = nil) async throws -> CapabilityAliasesDocument {
        guard let system else { throw AppRuntimeError.notRunning }
        let wanted = characteristics.map { Set($0.map(CapabilityAlias.canonical)) }
        let aliases = try await Self.documentAliases(system).filter { wanted?.contains($0.characteristic) ?? true }
        return SecretRedactor(referenceNames: []).redact(CapabilityAliasesDocument(aliases: aliases))
    }
}

// MARK: - Runtime internals

extension AppRuntime {
    /// Launch step (`start()`): reads the table and installs it in the hub before any device is handed out. A
    /// failure is one count-only log line and the app runs with no aliases.
    func loadCapabilityAliases(into system: RuntimeSystem) async {
        do {
            let records = try await CapabilityAliasRepository(database: system.database).list()
            let count = await installCapabilityAliases(records, in: system)
            Self.logger.notice("capability aliases loaded count=\(count, privacy: .public)")
        } catch {
            await system.hub.setCapabilityAliases(.empty)
            Self.logger.error("capability aliases not loaded count=0 error=\(type(of: error), privacy: .public)")
        }
    }

    /// Replaces the whole table with `aliases` from a backup, **Writable off** for every one (ADR 0037 §6), then
    /// installs it. Returns how many were stored.
    /// - Throws: ``CapabilityAliasRuntimeError``, ``CapabilityAliasMappingError``, ``AppRuntimeError/notRunning``.
    func replaceCapabilityAliases(with entries: [CapabilityAliasesDocument.Alias]) async throws -> Int {
        guard let system else { throw AppRuntimeError.notRunning }
        let document = CapabilityAliasesDocument(aliases: entries)
        let errors = CapabilityAliasesValidator.issues(in: document).filter { $0.severity == .error }
        guard errors.isEmpty else { throw CapabilityAliasRuntimeError.invalidDocument(errors) }
        let aliases = try entries.map(CapabilityAliasMapping.alias(from:))
        let table = CapabilityAliasTable(aliases)
        try Self.check(table, only: nil)
        // A `sereno.capability_aliases` entry (and so a backup's section) carries no dates, so every restored row is
        // stamped `now`; `replaceAll` keeps whatever dates the records bring.
        let now = await clock.now
        let records = table.aliases.map { CapabilityAliasMapping.record(from: $0, createdAt: now, updatedAt: now) }
        try await CapabilityAliasRepository(database: system.database).replaceAll(with: records)
        await capabilityAliasesDidChange(system)
        return records.count
    }

    /// Every stored alias as a document entry, by characteristic (the backup section and the export).
    static func documentAliases(_ system: RuntimeSystem) async throws -> [CapabilityAliasesDocument.Alias] {
        let records = try await CapabilityAliasRepository(database: system.database).list()
        let readable = readableAliases(records)
        let skipped = records.count - readable.count
        if skipped > 0 {
            // The documents have no place for a count, so the log line is the only trace of a row left out.
            Self.logger.error("capability aliases skipped on export count=\(skipped, privacy: .public)")
        }
        return readable
            .sorted { $0.characteristic < $1.characteristic }
            .map(CapabilityAliasMapping.documentAlias(from:))
    }

    /// Re-reads the table, installs it in the hub, posts ``RuntimeEvent/capabilityAliasesChanged``.
    private func capabilityAliasesDidChange(_ system: RuntimeSystem) async {
        do {
            let records = try await CapabilityAliasRepository(database: system.database).list()
            let count = await installCapabilityAliases(records, in: system)
            Self.logger.notice("capability aliases changed count=\(count, privacy: .public)")
        } catch {
            Self.logger.error("capability aliases not reloaded error=\(type(of: error), privacy: .public)")
        }
        let event = RuntimeEvent.capabilityAliasesChanged
        bus.publish(event)
        onEvent?(event)
    }

    /// Maps `records` and installs them in the hub; a row that cannot be read is skipped with a count-only line.
    /// Returns how many were installed.
    private func installCapabilityAliases(_ records: [CapabilityAliasRecord], in system: RuntimeSystem) async -> Int {
        let aliases = Self.readableAliases(records)
        let skipped = records.count - aliases.count
        if skipped > 0 {
            Self.logger.error("capability aliases skipped count=\(skipped, privacy: .public)")
        }
        await system.hub.setCapabilityAliases(CapabilityAliasTable(aliases))
        return aliases.count
    }

    static func readableAliases(_ records: [CapabilityAliasRecord]) -> [CapabilityAlias] {
        records.compactMap { try? CapabilityAliasMapping.alias(from: $0) }
    }

    /// Throws the first alias's problems in `table` (only those in `characteristics`, when given), name clashes
    /// included.
    private static func check(_ table: CapabilityAliasTable, only characteristics: Set<String>?) throws {
        let problems = table.problems
        for characteristic in problems.keys.sorted() where characteristics?.contains(characteristic) ?? true {
            throw CapabilityAliasRuntimeError.invalidAlias(
                characteristic: characteristic, problems: problems[characteristic] ?? []
            )
        }
    }
}
