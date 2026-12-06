// CapabilityAliasRuntimeTests — the custom capability alias seam (ADR 0037 §7): the table loads at start, every change
// reaches the hub at once, a treated slug reads through the runtime, Writable is off after an import and a restore,
// `devices_cache` keeps the raw capability list, and no alias text reaches a log line. SimulatedBackend's TV Plug
// carries the two Eve-style customs of `Fixtures/devices.json`.

import DeviceKit
import FlowEngine
import FlowFormat
@testable import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("Custom capability aliases in the runtime", .timeLimit(.minutes(1)))
struct CapabilityAliasRuntimeTests {
    typealias Harness = RuntimeHarness

    static let plugID = DeviceID(
        backend: "homekit",
        accessory: "6C1E2A7B-4F3D-4C8A-9E21-000000000004",
        service: "00000047-0000-1000-8000-0026BB765291"
    )
    static let consumptionID = "E863F10D-079E-48FF-8F27-9C2605A29F52"
    static let totalID = "E863F10C-079E-48FF-8F27-9C2605A29F52"
    static var consumption: Capability {
        .custom(consumptionID)
    }

    static var total: Capability {
        .custom(totalID)
    }

    /// A Number alias over the plug's consumption, treated as `temperature` (the unit agrees), so the plug gains it.
    static func probe(_ name: String = "Probe", writable: Bool = false) -> CapabilityAlias {
        CapabilityAlias(
            characteristic: consumptionID, name: name, unit: "°C", kind: .number(min: nil, max: nil, step: nil),
            treatAs: .temperature, writable: writable
        )
    }

    private func started() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        return harness
    }

    private func plug(_ harness: Harness) async throws -> Device {
        let hub = try #require(await harness.runtime.deviceHub)
        return try #require(await hub.device(Self.plugID))
    }

    private func repository(_ harness: Harness) async throws -> CapabilityAliasRepository {
        try CapabilityAliasRepository(database: #require(await harness.runtime.database))
    }

    private func waitForAliasEvent(_ harness: Harness, count: Int = 1) async throws {
        try await harness.waitUntil("\(count) capabilityAliasesChanged event(s)") {
            await harness.events.events.count(where: { $0 == .capabilityAliasesChanged }) >= count
        }
    }

    // MARK: - Load at start

    @Test("start loads the stored table into the hub before devices are handed out; an unreadable row is skipped")
    func loadsAtStart() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "aliases-\(UUID().uuidString).sqlite")
        defer {
            for suffix in ["", "-wal", "-shm"] {
                try? FileManager.default.removeItem(at: URL(filePath: url.path() + suffix))
            }
        }
        let seed = try CapabilityAliasRepository(database: AppDatabase.open(at: url))
        try await seed.upsert(CapabilityAliasMapping.record(
            from: Self.probe(),
            createdAt: Harness.t0,
            updatedAt: Harness.t0
        ))
        try await seed.upsert(CapabilityAliasRecord(
            characteristic: Self.totalID,
            name: "Broken",
            kind: .toggle,
            treatAs: "not_a_capability"
        ))
        let backend = try SimulatedBackend(
            id: "homekit", snapshotData: Data(contentsOf: Harness.fixture("devices.json"))
        )
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(databaseURL: url, webhook: WebhookServerConfiguration(port: 0)),
            backends: [backend],
            clock: ManualClock(now: Harness.t0),
            notificationChannels: [RecordingNotificationChannel()],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
        await runtime.start()
        let hub = try #require(await runtime.deviceHub)
        #expect(await hub.capabilityAliases.count == 1, "the row with an unknown Treat as is skipped")
        let deadline = ContinuousClock.now + testWaitLimit
        while await hub.device(Self.plugID) == nil, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        let plug = try #require(await hub.device(Self.plugID))
        #expect(plug.displayName(of: Self.consumption) == "Probe")
        #expect(plug.capabilities.contains(.temperature))
        #expect(plug.displayName(of: Self.total) == "Total Consumption", "HomeKit's own name without an alias")
        await runtime.stop()
    }

    // MARK: - Changes reach the hub

    @Test("save, list and remove: each change is in hub.devices() at once and posts capabilityAliasesChanged")
    func changeReachesHub() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        #expect(try await plug(harness).displayName(of: Self.consumption) != "Probe")
        try await runtime.saveCapabilityAlias(Self.probe())
        let hub = try #require(await runtime.deviceHub)
        let device = try #require(await hub.devices().first { $0.id == Self.plugID })
        #expect(device.displayName(of: Self.consumption) == "Probe")
        #expect(device.capabilities.contains(.temperature))
        try await waitForAliasEvent(harness)

        let listing = try #require(try await runtime.capabilityAliases().first)
        #expect(listing.alias == Self.probe())
        #expect(listing.deviceCount == 1)
        #expect(listing.devices.first?.deviceName == "TV Plug")
        #expect(listing.devices.first?.value == .number(42.6), "the hub's value, not the device log's")

        #expect(try await runtime.removeCapabilityAlias(characteristic: Self.consumptionID.lowercased()))
        #expect(try await !plug(harness).capabilities.contains(.temperature))
        #expect(try await runtime.capabilityAliases().isEmpty)
        try await waitForAliasEvent(harness, count: 2)
        #expect(try await !runtime.removeCapabilityAlias(characteristic: Self.consumptionID))
        await runtime.stop()
    }

    @Test("a treated slug reads through the runtime's hub as its custom")
    func treatedSlugReadable() async throws {
        let harness = try await started()
        try await harness.runtime.saveCapabilityAlias(Self.probe())
        let hub = try #require(await harness.runtime.deviceHub)
        #expect(try await hub.read(Self.plugID, .temperature) == .number(42.6))
        #expect(await hub.lastKnownValue(Self.plugID, .temperature) == .number(42.6))
        await harness.runtime.stop()
    }

    @Test("a name another alias has, or a standard name, is refused and nothing is stored")
    func saveRefusesClash() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(Self.probe("Consumption"))
        let clash = CapabilityAlias(characteristic: Self.totalID, name: "consumption", kind: .text)
        await #expect(throws: CapabilityAliasRuntimeError.invalidAlias(
            characteristic: Self.totalID, problems: [.nameTaken]
        )) {
            try await runtime.saveCapabilityAlias(clash)
        }
        let standard = CapabilityAlias(characteristic: Self.totalID, name: "Humidity", kind: .text)
        await #expect(throws: CapabilityAliasRuntimeError.self) {
            try await runtime.saveCapabilityAlias(standard)
        }
        #expect(try await runtime.capabilityAliases().map(\.id) == [Self.consumptionID])
        await runtime.stop()
    }

    @Test("the sheet's save keeps Writable on; a list is stored in display order")
    func saveKeepsWritableAndOrdersList() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(Self.probe(writable: true))
        let mode = CapabilityAlias(characteristic: Self.totalID, name: "Mode", kind: .list([
            .init(raw: "10", label: "Ten"), .init(raw: "2", label: "Two"), .init(raw: "1", label: "One"),
        ]))
        let saved = try await runtime.saveCapabilityAlias(mode)
        #expect(saved.kind == .list([
            .init(raw: "1", label: "One"), .init(raw: "2", label: "Two"), .init(raw: "10", label: "Ten"),
        ]))
        let repository = try await repository(harness)
        #expect(try await repository.load(characteristic: Self.consumptionID)?.writable == true)
        let record = try #require(try await repository.load(characteristic: Self.totalID))
        #expect(record.listValues == #"{"1":"One","2":"Two","10":"Ten"}"#)
        let hub = try #require(await runtime.deviceHub)
        #expect(await hub.capabilityAliases[Self.totalID]?.kind == saved.kind, "the hub holds what the store reads")
        await runtime.stop()
    }

    // MARK: - Import, export, restore

    static let pastedJSON = """
    {
      "format": "sereno.capability_aliases", "format_version": 1,
      "aliases": [
        { "characteristic": "e863f10d-079e-48ff-8f27-9c2605a29f52", "name": "Pasted probe", "unit": "°C",
          "kind": { "number": {} }, "treat_as": "temperature", "writable": true, "hidden": false },
        { "characteristic": "E863F10C-079E-48FF-8F27-9C2605A29F52", "name": "Total", "unit": "kWh",
          "kind": { "number": { "min": 0 } }, "treat_as": null, "writable": true, "hidden": true }
      ]
    }
    """

    @Test("import adds and replaces with Writable off even when the file says true; Keep mine keeps mine")
    func importWritableOff() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(Self.probe(writable: true))
        let document = try CapabilityAliasesDocument.decode(Data(Self.pastedJSON.utf8))

        let kept = try await runtime.importCapabilityAliases(document, keepingMine: [Self.consumptionID.lowercased()])
        #expect(kept == CapabilityAliasImportResult(added: [Self.totalID], kept: [Self.consumptionID]))
        let repository = try await repository(harness)
        #expect(try await repository.load(characteristic: Self.consumptionID)?.writable == true)
        #expect(try await repository.load(characteristic: Self.consumptionID)?.name == "Probe")
        #expect(try await repository.load(characteristic: Self.totalID)?.writable == false)

        let replaced = try await runtime.importCapabilityAliases(document)
        #expect(replaced == CapabilityAliasImportResult(replaced: [Self.consumptionID, Self.totalID]))
        let stored = try await repository.list()
        #expect(stored.count == 2)
        #expect(stored.allSatisfy { !$0.writable })
        let device = try await plug(harness)
        #expect(device.displayName(of: Self.consumption) == "Pasted probe")
        #expect(device.isHidden(Self.total))
        #expect(!device.canWrite(Self.consumption), "a pasted alias never opens a write")
        try await waitForAliasEvent(harness, count: 3)
        await runtime.stop()
    }

    @Test("an import that clashes with a kept name, or fails the validator, stores nothing")
    func importRefusals() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(Self.probe("Total"))
        let document = try CapabilityAliasesDocument.decode(Data(Self.pastedJSON.utf8))
        await #expect(throws: CapabilityAliasRuntimeError.invalidAlias(
            characteristic: Self.totalID, problems: [.nameTaken]
        )) {
            try await runtime.importCapabilityAliases(document, keepingMine: [Self.consumptionID])
        }
        let bad = CapabilityAliasesDocument(aliases: [.init(characteristic: "nope", name: "X", kind: .text)])
        await #expect(throws: CapabilityAliasRuntimeError.self) {
            try await runtime.importCapabilityAliases(bad)
        }
        #expect(try await runtime.capabilityAliases().map(\.alias.name) == ["Total"])
        await runtime.stop()
    }

    @Test("export: every alias or only the chosen ones, writable false, by characteristic")
    func exportDocument() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(Self.probe(writable: true))
        try await runtime.saveCapabilityAlias(CapabilityAlias(characteristic: Self.totalID, name: "Total", kind: .text))
        let all = try await runtime.capabilityAliasesDocument()
        #expect(all.aliases.map(\.characteristic) == [Self.totalID, Self.consumptionID].sorted())
        let one = try await runtime.capabilityAliasesDocument(characteristics: [Self.totalID.lowercased()])
        #expect(one.aliases.map(\.name) == ["Total"])
        let json = try #require(String(data: CapabilityAliasesDocument.encode(all), encoding: .utf8))
        #expect(!json.contains("\"writable\" : true"))
        #expect(CapabilityAliasesValidator.issues(in: all).isEmpty)
        let back = try CapabilityAliasesDocument.decode(CapabilityAliasesDocument.encode(all))
        #expect(back == all)
        await runtime.stop()
    }

    @Test("export and backup leave out a stored row that cannot be read, and still succeed")
    func exportSkipsUnreadableRow() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(Self.probe())
        try await repository(harness).upsert(CapabilityAliasRecord(
            characteristic: Self.totalID, name: "Broken", kind: .toggle, treatAs: "not_a_capability"
        ))
        let document = try await runtime.capabilityAliasesDocument()
        #expect(document.aliases.map(\.characteristic) == [Self.consumptionID])
        let backup = try await runtime.backupDocument(appVersion: "0.2.0")
        #expect(backup.capabilityAliases.map(\.characteristic) == [Self.consumptionID])
        await runtime.stop()
    }

    @Test("restore stamps every row with the restore time: the document carries no dates")
    func restoreStampsNow() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        let backup = BackupDocument(exportedAt: Harness.t0, appVersion: "0.2.0", capabilityAliases: [
            CapabilityAliasMapping.documentAlias(from: Self.probe("Restored")),
        ])
        _ = try await runtime.restoreCapabilityAliases(from: backup)
        let stored = try #require(await repository(harness).list().first)
        #expect(stored.createdAt == stored.updatedAt)
        await runtime.stop()
    }

    @Test("restore from a v3 backup replaces the table with Writable off")
    func restoreWritableOff() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(Self.probe(writable: true))
        try await runtime.saveCapabilityAlias(CapabilityAlias(characteristic: Self.totalID, name: "Gone", kind: .text))
        let backup = BackupDocument(exportedAt: Harness.t0, appVersion: "0.2.0", capabilityAliases: [
            CapabilityAliasMapping.documentAlias(from: Self.probe("Restored", writable: true)),
        ])
        #expect(try await runtime.restoreCapabilityAliases(from: backup) == 1)
        let stored = try await repository(harness).list()
        #expect(stored.map(\.name) == ["Restored"])
        #expect(stored.allSatisfy { !$0.writable })
        #expect(try await !plug(harness).canWrite(Self.consumption))
        await runtime.stop()
    }

    // MARK: - devices_cache and logs

    @Test("devices_cache keeps the raw capability list of an aliased device (no treated slug)")
    func cacheKeepsRawCapabilities() async throws {
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(Self.probe())
        #expect(try await plug(harness).capabilities.contains(.temperature))
        await runtime.system?.recorder.refreshDevices()
        let repository = try DeviceLogRepository(database: #require(await runtime.database))
        let row = try #require(try await repository.devices().first { $0.id == Self.plugID.rawValue })
        let slugs = row.capabilities.arrayValue?.compactMap(\.stringValue) ?? []
        #expect(slugs == ["on_off", "power_state", Self.consumption.stringValue, Self.total.stringValue])

        let treated = try await CapabilityAliasTable([Self.probe()]).apply(to: plug(harness))
        #expect(treated.capabilities.contains(.temperature))
        #expect(DeviceCacheRow(treated).capabilities == row.capabilities)
        await runtime.stop()
    }

    @Test("no alias name, unit or label appears in any log line")
    func noAliasTextInLogs() async throws {
        let marker = "Zq\(UUID().uuidString.prefix(8))"
        let harness = try await started()
        let runtime = harness.runtime
        try await runtime.saveCapabilityAlias(Self.probe("Probe \(marker)"))
        try await runtime.saveCapabilityAlias(CapabilityAlias(
            characteristic: Self.totalID, name: "List \(marker)", unit: "u\(marker.prefix(4))",
            kind: .list([.init(raw: "1", label: "Label \(marker)")])
        ))
        let clash = CapabilityAlias(characteristic: Self.totalID, name: "Probe \(marker)", kind: .text)
        _ = try? await runtime.saveCapabilityAlias(clash)
        _ = try await runtime.capabilityAliasesDocument()
        _ = try await runtime.backupDocument(appVersion: "0.2.0")
        try await runtime.removeCapabilityAlias(characteristic: Self.totalID)
        await runtime.stop()
        await runtime.start()
        await runtime.stop()

        let lines = LogCollector(maxEntries: 5000).collect().entries.map(\.message)
        for line in lines {
            #expect(!line.contains(marker), "log line carries alias text: \(line)")
        }
        guard lines.contains(where: { $0.hasPrefix("capability aliases") }) else {
            withKnownIssue("log lines are not readable from OSLogStore in this environment") {
                Issue.record("no capability alias log lines found")
            }
            return
        }
    }
}
