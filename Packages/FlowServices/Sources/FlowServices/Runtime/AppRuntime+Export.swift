// AppRuntime+Export — "Export everything…" and "Export diagnostics…" (ADR 0029 §2–3, DESIGN §10 Settings ›
// Advanced). Both documents pass through `SecretRedactor`; credential values are never read (ADR 0019).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowStore
import Foundation

public extension AppRuntime {
    /// Every Flow (symbolic device refs), every dashboard (each a `sereno.dashboard` document, by slug; D-127), every
    /// custom capability alias (`capability_aliases`, by characteristic, `"writable": false`; ADR 0037 §6), the
    /// non-secret settings (no `location.*`), credential names and kinds, and every `user_*` table with its rows —
    /// redacted. The diagnostics report carries no alias. Approval channels (ADR 0040 §6, format version 4) are in,
    /// by slug: kinds, names, ids, credential names and the public key, never a secret; `pending_approvals` and the
    /// `approvals.*` settings (this Mac's tunnel) are not.
    /// - Throws: ``AppRuntimeError/notRunning`` while stopped; a store or export error otherwise, a dashboard row
    ///   whose definition does not decode included (``DashboardRuntimeError/corruptDefinition(slug:detail:)``), so
    ///   a backup never silently drops one.
    func backupDocument(appVersion: String) async throws -> BackupDocument {
        guard let system else { throw AppRuntimeError.notRunning }
        let exporter = await SymbolicFlowExport(devices: system.hub.devices())
        let flows = try await system.flows.allFlows().sorted { $0.slug < $1.slug }
        let credentials = try await credentialEntries(system)
        let exportedAt = await clock.now
        let dashboards = try await backupDashboards(appVersion: appVersion, exportedAt: exportedAt)
        let capabilityAliases = try await Self.documentAliases(system)
        let approvalChannels = try await Self.approvalChannelEntries(system.database)
        let document = try await BackupDocument(
            exportedAt: exportedAt,
            appVersion: appVersion,
            flows: flows.map(exporter.document(from:)),
            dashboards: dashboards,
            capabilityAliases: capabilityAliases,
            approvalChannels: approvalChannels,
            settings: Self.storedSettings(system.database),
            credentials: credentials,
            tables: Self.tableEntries(UserTables(database: system.database))
        )
        // A channel's `bot_token` / `signing_secret` / `app_secret` hold credential names (ADR 0019), kept like the
        // credential entries' names even when that credential is not on this Mac yet. A value that is itself
        // secret-shaped (a token pasted where the name belongs) is not a name: it stays masked, here and everywhere
        // else in the document.
        let channelCredentialNames = approvalChannels.flatMap { entry in
            Self.approvalCredentialKeys.compactMap { entry.config[$0]?.stringValue }
        }.filter { SecretRedactor.redact($0) == $0 }
        return SecretRedactor(referenceNames: Set(credentials.map(\.name) + channelCredentialNames)).redact(document)
    }

    /// The diagnostics report (ADR 0029 §3). Never throws: a section that cannot be built is empty and named in
    /// `errors`; a log that cannot be read is empty with `log_collection_error`.
    func diagnosticsReport(app: AppInfo, logs: LogCollector = LogCollector()) async -> DiagnosticsReport {
        var report = await DiagnosticsReport(
            generatedAt: clock.now,
            app: app,
            system: SystemInfo.current(),
            runtime: RuntimeStatusReport(status)
        )
        let collected = await Task.detached { logs.collect() }.value
        report.log = collected.entries
        report.logCollectionError = collected.error
        var referenceNames: Set<String> = []
        if let system {
            referenceNames = await diagnosticsSections(system, into: &report)
        } else {
            report.errors.append("The runtime is not running: settings, Flows, devices and runs are unavailable.")
        }
        return SecretRedactor(referenceNames: referenceNames).redact(report)
    }
}

// MARK: - Sections

extension AppRuntime {
    /// Every stored dashboard as its own `sereno.dashboard` document, sorted by slug, stamped like the backup.
    func backupDashboards(appVersion: String, exportedAt: Date) async throws -> [DashboardDocument] {
        var documents: [DashboardDocument] = []
        for summary in try await dashboards().sorted(by: { $0.slug < $1.slug }) {
            guard let dashboard = try await loadDashboard(slug: summary.slug) else { continue }
            documents.append(.make(dashboard: dashboard, appVersion: appVersion, exportedAt: exportedAt))
        }
        return documents
    }

    /// The `settings` keys the app stores, minus `location.*` (privacy; diagnostics reduce it to set/unset).
    static let exportedSettingKeys = [
        SettingsKey.maxConcurrentRuns, SettingsKey.retentionDays, SettingsKey.retentionMaxBytes,
        WebhookSettingsKey.port, WebhookSettingsKey.bindLAN, WebhookSettingsKey.alwaysOn,
        SettingsKey.deviceLogEnabled, SettingsKey.deviceLogRetentionDays, SettingsKey.deviceLogMaxBytes,
        SettingsKey.deviceLogExcludedCapabilities,
        // D-124: the backup remembers that Automation health was seeded, so a deleted one is not seeded again.
        SettingsKey.automationHealthSeeded,
    ]

    /// The channel `config` keys that hold credential names (ADR 0040 §4).
    static let approvalCredentialKeys = ["bot_token", "signing_secret", "app_secret"]

    /// Every approval channel row as a backup entry, by slug (the built-in `mac` row included).
    static func approvalChannelEntries(_ database: AppDatabase) async throws -> [BackupDocument.ApprovalChannelEntry] {
        try await ApprovalChannelRepository(database: database).list().sorted { $0.slug < $1.slug }.map { record in
            BackupDocument.ApprovalChannelEntry(
                slug: record.slug,
                kind: record.kind.rawValue,
                name: record.name,
                enabled: record.enabled,
                config: record.config.objectValue ?? [:]
            )
        }
    }

    static func storedSettings(_ database: AppDatabase) async throws -> [String: JSONValue] {
        var settings: [String: JSONValue] = [:]
        for key in exportedSettingKeys {
            if let value = try await database.setting(key) {
                settings[key] = value
            }
        }
        return settings
    }

    /// Credential rows plus any Keychain name without a row (kind `custom`); names, kinds and notes only.
    func credentialEntries(_ system: RuntimeSystem) async throws -> [BackupDocument.CredentialEntry] {
        let rows = try await CredentialRepository(database: system.database).all()
        var entries = rows.map { BackupDocument.CredentialEntry(name: $0.name, kind: $0.kind.rawValue, note: $0.note) }
        let known = Set(rows.map(\.name))
        for name in try await system.secrets.names() where !known.contains(name) {
            entries.append(BackupDocument.CredentialEntry(name: name, kind: CredentialKind.custom.rawValue))
        }
        return entries.sorted { $0.name < $1.name }
    }

    static func tableEntries(_ tables: UserTables) async throws -> [BackupDocument.TableEntry] {
        var entries: [BackupDocument.TableEntry] = []
        for info in try await tables.listTables().sorted(by: { $0.name < $1.name }) {
            let json = try await tables.exportJSON(table: info.name)
            let rows = try JSONDecoder().decode([JSONValue].self, from: Data(json.utf8))
            entries.append(BackupDocument.TableEntry(
                name: info.name,
                columns: info.declaredColumns.map { .init(name: $0.name, type: $0.type.rawValue) },
                rows: rows
            ))
        }
        return entries
    }

    /// Fills settings, Flows, devices and runs; returns the credential names for the redactor.
    func diagnosticsSections(_ system: RuntimeSystem, into report: inout DiagnosticsReport) async -> Set<String> {
        do {
            var settings = try await Self.storedSettings(system.database)
            settings["location"] = try await system.database.location() == nil ? "unset" : "set"
            report.settings = settings
        } catch {
            report.errors.append("settings: \(error)")
        }
        let devices = await system.hub.devices()
        report.devices = devices.sorted { $0.id.rawValue < $1.id.rawValue }.map(Self.summary)
        var flows: [Flow] = []
        do {
            flows = try await system.flows.allFlows().sorted { $0.slug < $1.slug }
        } catch {
            report.errors.append("flows: \(error)")
        }
        let exporter = SymbolicFlowExport(devices: devices)
        for flow in flows {
            do {
                try report.flows.append(exporter.document(from: flow))
            } catch {
                report.errors.append("flow \(flow.slug): \(error)")
            }
        }
        do {
            report.runs = try await system.runs.runs(limit: 50).map { Self.summary($0, flows: flows) }
        } catch {
            report.errors.append("runs: \(error)")
        }
        await deviceLogSection(system, into: &report)
        return await Set((try? system.secrets.names()) ?? [])
    }

    static func summary(_ device: Device) -> DiagnosticsReport.DeviceSummary {
        DiagnosticsReport.DeviceSummary(
            id: device.id.rawValue,
            name: device.name,
            room: device.room,
            type: device.type.rawValue,
            capabilities: device.capabilities.map(\.stringValue),
            reachable: device.reachable,
            lastSeen: device.lastSeen
        )
    }

    static func summary(_ run: Run, flows: [Flow]) -> DiagnosticsReport.RunSummary {
        let flow = flows.first { $0.id == run.flowID }
        let trigger = run.triggerActionID.flatMap { id in flow?.actions.first { $0.id == id } }
        let duration = run.finishedAt.map { Int(($0.timeIntervalSince(run.startedAt) * 1000).rounded()) }
        return DiagnosticsReport.RunSummary(
            id: run.id.description,
            flowSlug: flow?.slug.rawValue ?? run.flowID.description,
            status: run.status.rawValue,
            startedAt: run.startedAt,
            finishedAt: run.finishedAt,
            durationMs: duration,
            triggerActionSlug: trigger?.slug.rawValue,
            errorCode: run.error?.code,
            errorMessage: run.error?.message
        )
    }
}
