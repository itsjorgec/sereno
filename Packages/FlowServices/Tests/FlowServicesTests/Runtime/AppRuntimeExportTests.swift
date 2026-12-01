// AppRuntimeExportTests — "Export everything…" and "Export diagnostics…" on SimulatedBackend (ADR 0029 §2–3):
// every Flow present, credentials by name only, no secret value anywhere in the encoded JSON.

import DeviceKit
import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("AppRuntime export", .timeLimit(.minutes(1)))
struct AppRuntimeExportTests {
    typealias Harness = RuntimeHarness

    static let credentialValue = "fake-token-0123456789abcdef0123456789abcdef"
    static let webhookSecretValue = "fake-webhook-secret-value-9f8e7d6c5b4a39281706f5e4d3c2b1a0"
    static let literalToken = "FAKEliteral0123456789abcdefGHIJKLmnop"
    static let app = AppInfo(
        name: "Sereno", version: "0.1.0", build: "42", bundleIdentifier: "com.example.sereno", idiom: "mac",
        bridgeLoaded: false
    )

    /// A started harness with two Flows, a credential, a webhook secret, settings and a user table.
    private func seeded() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        let runtime = harness.runtime
        try await harness.save(Harness.flow("alpha", trigger: .deviceEvent, Harness.deviceTrigger()))
        try await harness.save(Self.webhookFlow())
        let credentials = try #require(await runtime.credentialRepository)
        try await credentials.upsert(CredentialRecord(name: "pushover", kind: .apiKey, note: "alerts"))
        try await harness.secrets.setSecret(Self.credentialValue, named: "pushover")
        try await credentials.upsert(CredentialRecord(name: "hook_secret", kind: .custom))
        try await harness.secrets.setSecret(Self.webhookSecretValue, named: "hook_secret")
        try await runtime.setRetentionDays(14)
        try await runtime.setSetting(SettingsKey.deviceLogEnabled, to: false)
        try await runtime.setSetting(SettingsKey.deviceLogRetentionDays, to: 7)
        try await runtime.setSetting(SettingsKey.deviceLogMaxBytes, to: 1_048_576)
        try await runtime.setSetting(SettingsKey.deviceLogExcludedCapabilities, to: ["power"])
        try await runtime.setLocation(latitude: 41.9, longitude: -87.6)
        let tables = try #require(await runtime.userTables)
        try await tables.createTable("readings", columns: [DeclaredColumn(name: "temp", type: .number)])
        try await tables.insert(["temp": 21.5, "where": "porch"], into: "readings")
        return harness
    }

    /// A webhook trigger naming its credential, and an HTTP Request with a pasted literal token.
    static func webhookFlow() -> Flow {
        Flow(slug: "hooked", name: "Hooked", enabled: false, actions: [
            Action(slug: "hook", type: .webhook, name: "Hook", config: ["path": "hooked", "secret": "hook_secret"]),
            Action(slug: "call", type: .httpRequest, name: "Call", config: [
                "method": "POST", "url": "https://example.com/hook",
                "headers": ["Authorization": .string("Bearer \(literalToken)"), "X-Key": "{{ credentials.pushover }}"],
            ]),
        ], edges: [Edge(from: "hook", to: "call")])
    }

    private func text(_ data: Data) throws -> String {
        try #require(String(data: data, encoding: .utf8))
    }

    // MARK: - Backup

    @Test("the backup holds every Flow, envelope checked by decode")
    func backupFlows() async throws {
        let harness = try await seeded()
        let backup = try await harness.runtime.backupDocument(appVersion: "0.1.0 (42)")
        #expect(backup.format == "sereno.backup")
        #expect(backup.formatVersion == 5)
        #expect(backup.appVersion == "0.1.0 (42)")
        #expect(backup.exportedAt == Harness.t0)
        #expect(backup.flows.map(\.flow.slug) == ["alpha", "hooked"])
        let alpha = try #require(backup.flows.first)
        #expect(alpha.actions.first?.config["device_id"] == "$device.living_room_climate")
        #expect(alpha.deviceRefs?["living_room_climate"]?.type == "sensor")
        let decoded = try BackupDocument.decode(BackupDocument.encode(backup))
        #expect(decoded == backup)
        await harness.runtime.stop()
    }

    @Test("credentials appear by name and kind only; no secret value anywhere in the backup JSON")
    func backupHasNoSecrets() async throws {
        let harness = try await seeded()
        let backup = try await harness.runtime.backupDocument(appVersion: "0.1.0")
        #expect(backup.credentials == [
            .init(name: "hook_secret", kind: "custom"),
            .init(name: "pushover", kind: "api_key", note: "alerts"),
        ])
        let json = try text(BackupDocument.encode(backup))
        #expect(!json.contains(Self.credentialValue))
        #expect(!json.contains(Self.webhookSecretValue))
        #expect(!json.contains(Self.literalToken))
        #expect(json.contains("\"Authorization\" : \"\(SecretRedactor.mask)\""), "a sensitive header is masked whole")
        #expect(json.contains("{{ credentials.pushover }}"), "template references survive")
        let hook = try #require(backup.flows.last?.actions.first)
        #expect(hook.config["secret"] == "hook_secret", "the webhook names its credential; the name survives")
        await harness.runtime.stop()
    }

    @Test("settings: retention.days in, location out; user tables with rows")
    func backupSettingsAndTables() async throws {
        let harness = try await seeded()
        let backup = try await harness.runtime.backupDocument(appVersion: "0.1.0")
        #expect(backup.settings["retention.days"] == 14)
        #expect(Set(backup.settings.keys) == [
            "retention.days", "device_log.enabled", "device_log.retention_days", "device_log.max_bytes",
            "device_log.excluded_capabilities",
        ])
        #expect(backup.settings["device_log.retention_days"] == 7)
        #expect(backup.settings["device_log.excluded_capabilities"] == ["power"])
        #expect(backup.settings["location.latitude"] == nil)
        #expect(backup.settings["location.longitude"] == nil)
        let table = try #require(backup.tables.first { $0.name == "readings" })
        #expect(table.columns == [.init(name: "temp", type: "number")])
        #expect(table.rows.count == 1)
        #expect(table.rows.first?.objectValue?["data"] == ["temp": 21.5, "where": "porch"])
        await harness.runtime.stop()
    }

    @Test("every dashboard is in the backup as a sereno.dashboard document, by slug (D-127)")
    func backupDashboards() async throws {
        let harness = try await seeded()
        let runtime = harness.runtime
        #expect(try await runtime.backupDocument(appVersion: "0.1.0").dashboards.isEmpty)
        let health = Dashboard.automationHealth()
        try await runtime.saveDashboard(health)
        var energy = Dashboard.makeEmpty(slug: "energy", name: "Energy")
        energy.panels = Dashboard.humidityPanels()
        try await runtime.saveDashboard(energy)
        let backup = try await runtime.backupDocument(appVersion: "0.1.0 (42)")
        #expect(backup.dashboards.map(\.dashboard.slug) == ["automation_health", "energy"])
        #expect(backup.dashboards.allSatisfy { $0.format == DashboardDocument.formatIdentifier })
        #expect(backup.dashboards.allSatisfy { $0.appVersion == "0.1.0 (42)" && $0.exportedAt == Harness.t0 })
        #expect(backup.dashboards.first?.dashboard == health, "time range, ids and panels are kept")
        let decoded = try BackupDocument.decode(BackupDocument.encode(backup))
        #expect(decoded.dashboards == backup.dashboards)
        await runtime.stop()
    }

    @Test("a v3 backup carries every capability alias by characteristic, writable false; diagnostics carry none")
    func backupCapabilityAliases() async throws {
        let harness = try await seeded()
        let runtime = harness.runtime
        #expect(try await runtime.backupDocument(appVersion: "0.2.0").capabilityAliases.isEmpty)
        let consumption = "E863F10D-079E-48FF-8F27-9C2605A29F52"
        let total = "E863F10C-079E-48FF-8F27-9C2605A29F52"
        try await runtime.saveCapabilityAlias(CapabilityAlias(
            characteristic: consumption, name: "Consumption", unit: "W", kind: .number(min: 0, max: nil, step: 0.1),
            writable: true
        ))
        try await runtime.saveCapabilityAlias(CapabilityAlias(
            characteristic: total, name: "Display mode",
            kind: .list([.init(raw: "2", label: "Off"), .init(raw: "0", label: "Auto")])
        ))
        let backup = try await runtime.backupDocument(appVersion: "0.2.0")
        #expect(backup.formatVersion == 5)
        #expect(backup.capabilityAliases.map(\.characteristic) == [total, consumption])
        #expect(backup.capabilityAliases.last?.kind == .number(min: 0, max: nil, step: 0.1))
        #expect(backup.capabilityAliases.first?.kind.orderedList.map(\.label) == ["Auto", "Off"])
        let json = try text(BackupDocument.encode(backup))
        #expect(json.contains("\"capability_aliases\""))
        #expect(!json.contains("\"writable\" : true"), "a backup never carries Writable on")
        let decoded = try BackupDocument.decode(BackupDocument.encode(backup))
        #expect(decoded.capabilityAliases == backup.capabilityAliases)

        let report = await runtime.diagnosticsReport(app: Self.app, logs: LogCollector(maxEntries: 10))
        let diagnostics = try text(report.encoded())
        #expect(!diagnostics.contains("Display mode"))
        #expect(!diagnostics.contains("capability_aliases"))
        await runtime.stop()
    }

    @Test("the Automation health seed flag (D-124) is backed up once set, and absent before")
    func backupKeepsSeedFlag() async throws {
        #expect(AppRuntime.exportedSettingKeys.contains(SettingsKey.automationHealthSeeded))
        let harness = try await seeded()
        let before = try await harness.runtime.backupDocument(appVersion: "0.1.0")
        #expect(before.settings[SettingsKey.automationHealthSeeded] == nil)
        try await harness.runtime.setSetting(SettingsKey.automationHealthSeeded, to: true)
        let after = try await harness.runtime.backupDocument(appVersion: "0.1.0")
        #expect(after.settings["dashboards.seeded.automation_health"] == true)
        await harness.runtime.stop()
    }

    @Test("an unknown device becomes $device.unknown_1 instead of failing the backup")
    func backupUnknownDevice() async throws {
        let harness = try Harness()
        try await harness.start()
        let ghost = "homekit:00000000-0000-0000-0000-00000000DEAD:00000043-0000-1000-8000-0026BB765291"
        try await harness.save(Harness.flow("ghost", trigger: .deviceEvent, [
            "device_id": .string(ghost), "capability": "on_off", "condition": "changed",
        ]))
        let backup = try await harness.runtime.backupDocument(appVersion: "0.1.0")
        let document = try #require(backup.flows.first)
        #expect(document.actions.first?.config["device_id"] == "$device.unknown_1")
        #expect(document.deviceRefs?["unknown_1"] == .init(type: "unknown", capabilities: [], hint: "unknown device"))
        #expect(try !text(BackupDocument.encode(backup)).contains(ghost))
        await harness.runtime.stop()
    }

    @Test("device_id \"any\" stays \"any\" in a backup (ADR 0032 §2)")
    func backupKeepsAnyDevice() async throws {
        let harness = try Harness()
        try await harness.start()
        try await harness.save(Harness.flow("humid", trigger: .deviceEvent, [
            "device_id": "any", "capability": "humidity",
        ]))
        let backup = try await harness.runtime.backupDocument(appVersion: "0.1.0")
        let document = try #require(backup.flows.first)
        #expect(document.actions.first?.config["device_id"] == "any")
        #expect(document.deviceRefs == nil)
        await harness.runtime.stop()
    }

    @Test("a stopped runtime refuses a backup")
    func backupNeedsRunning() async throws {
        let harness = try Harness()
        await #expect(throws: AppRuntimeError.notRunning) {
            try await harness.runtime.backupDocument(appVersion: "0.1.0")
        }
    }

    // MARK: - Diagnostics

    @Test("diagnostics: envelope, runtime, settings with location set/unset, Flows, devices")
    func diagnosticsSections() async throws {
        let harness = try await seeded()
        let report = await harness.runtime.diagnosticsReport(app: Self.app, logs: LogCollector(maxEntries: 50))
        #expect(report.format == "sereno.diagnostics")
        #expect(report.formatVersion == 1)
        #expect(report.generatedAt == Harness.t0)
        #expect(report.app == Self.app)
        #expect(report.runtime.state == "running")
        #expect(report.runtime.flowCount == 2)
        #expect(report.runtime.backendStates["homekit"] == "connected")
        #expect(report.settings["retention.days"] == 14)
        #expect(Set(report.settings.keys) == [
            "retention.days", "location", "device_log.enabled", "device_log.retention_days", "device_log.max_bytes",
            "device_log.excluded_capabilities",
        ])
        #expect(report.settings["device_log.enabled"] == false)
        #expect(report.settings["location"] == "set")
        #expect(report.settings["location.latitude"] == nil)
        #expect(report.flows.map(\.flow.slug) == ["alpha", "hooked"])
        #expect(report.devices.count == 21)
        #expect(report.devices.first?.id.hasPrefix("homekit:") == true)
        #expect(report.errors.isEmpty)
        let decoded = try DiagnosticsReport.decode(report.encoded())
        #expect(decoded.flows == report.flows)
        #expect(decoded.settings == report.settings)
        #expect(decoded.devices == report.devices)
        #expect(decoded.runtime == report.runtime)
        #expect(decoded.log.map(\.message) == report.log.map(\.message))
        for (read, written) in zip(decoded.log, report.log) {
            #expect(abs(read.date.timeIntervalSince(written.date)) < 0.001, "log dates keep milliseconds")
        }
        await harness.runtime.stop()
    }

    @Test("diagnostics JSON: top-level keys, no secret value, credential values never read")
    func diagnosticsHasNoSecrets() async throws {
        let harness = try await seeded()
        let report = await harness.runtime.diagnosticsReport(app: Self.app, logs: LogCollector(maxEntries: 50))
        let data = try report.encoded()
        let json = try text(data)
        #expect(!json.contains(Self.credentialValue))
        #expect(!json.contains(Self.webhookSecretValue))
        #expect(!json.contains(Self.literalToken))
        let object = try #require(try JSONDecoder().decode(JSONValue.self, from: data).objectValue)
        #expect(Set(object.keys).isSuperset(of: [
            "format", "format_version", "generated_at", "app", "system", "runtime", "settings", "flows", "devices",
            "runs", "log", "errors",
        ]))
        #expect(object["runtime"]?.objectValue?["webhook"] != nil)
        await harness.runtime.stop()
    }

    @Test("runs are summaries without payloads")
    func diagnosticsRuns() async throws {
        let harness = try await seeded()
        let flow = try #require(try await harness.runtime.flowRepository?.flow(slug: "alpha"))
        _ = try await harness.runtime.runFlow(flowID: flow.id)
        let run = try await harness.finishedRun(of: flow.id)
        let report = await harness.runtime.diagnosticsReport(app: Self.app, logs: LogCollector(maxEntries: 10))
        let summary = try #require(report.runs.first)
        #expect(summary.id == run.id.description)
        #expect(summary.flowSlug == "alpha")
        #expect(summary.status == run.status.rawValue)
        #expect(summary.triggerActionSlug == "start")
        #expect(summary.durationMs != nil)
        let data = try JSONCoding.encoder.encode(summary)
        let keys = try #require(try JSONDecoder().decode(JSONValue.self, from: data).objectValue?.keys)
        #expect(Set(keys).isSubset(of: [
            "id", "flow_slug", "status", "started_at", "finished_at", "duration_ms", "trigger_action_slug",
            "error_code", "error_message",
        ]))
        await harness.runtime.stop()
    }

    @Test("a stopped runtime still yields a report, with the gap named in errors")
    func diagnosticsWhenStopped() async throws {
        let harness = try Harness()
        let report = await harness.runtime.diagnosticsReport(app: Self.app, logs: LogCollector(maxEntries: 10))
        #expect(report.runtime.state == "stopped")
        #expect(report.flows.isEmpty)
        #expect(report.devices.isEmpty)
        #expect(report.errors.count == 1)
    }

    @Test("an unknown device in a Flow is symbolised in diagnostics too")
    func diagnosticsUnknownDevice() async throws {
        let harness = try Harness()
        try await harness.start()
        try await harness.save(Harness.flow("ghost", trigger: .deviceEvent, [
            "device_id": "homekit:AAAA:BBBB", "capability": "on_off", "condition": "changed",
        ]))
        let report = await harness.runtime.diagnosticsReport(app: Self.app, logs: LogCollector(maxEntries: 10))
        #expect(report.flows.first?.actions.first?.config["device_id"] == "$device.unknown_1")
        #expect(report.errors.isEmpty)
        await harness.runtime.stop()
    }
}
