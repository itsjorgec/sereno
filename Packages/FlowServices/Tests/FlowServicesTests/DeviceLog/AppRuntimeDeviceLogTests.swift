// AppRuntimeDeviceLogTests — the recorder wired into AppRuntime: devices_cache after connect, rows written on
// stop, launch retention, and the diagnostics `device_log` block (numbers only; ADR 0030 §2–5, ADR 0029).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("AppRuntime device log")
struct AppRuntimeDeviceLogTests {
    static let app = AppInfo(
        name: "Sereno", version: "0.1.0", build: "42", bundleIdentifier: "com.example.sereno", idiom: "mac",
        bridgeLoaded: false
    )

    @Test("start caches every device once the backends connect; stop writes the buffered rows")
    func cacheAndRows() async throws {
        let harness = try RuntimeHarness()
        try await harness.startAndRefresh()
        let deviceLog = try #require(await harness.runtime.deviceLog)
        let hubCount = try #require(await harness.runtime.deviceHub?.devices().count)
        try await harness.waitUntil("the cache holds every hub device") {
            try await deviceLog.devices().count == hubCount
        }
        #expect(hubCount > 0)

        await harness.setTemperature(23, from: 21)
        try await harness.waitUntil("one buffered row") {
            await harness.runtime.recorderStats()?.buffered == 1
        }
        await harness.runtime.stop()

        let entries = try await deviceLog.entries()
        #expect(entries.count == 1)
        #expect(entries.first?.deviceID == RuntimeHarness.climateID.rawValue)
        #expect(entries.first?.previous == .number(21))
        #expect(await harness.runtime.recorderStats() == nil)
        await #expect(throws: AppRuntimeError.notRunning) { try await harness.runtime.deviceLogStats() }
    }

    @Test("the launch retention pass prunes device log rows older than device_log.retention_days")
    func launchRetention() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "sereno-devicelog-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "sereno.sqlite")
        let now = RuntimeHarness.t0
        do {
            let seed = try AppDatabase.open(at: url)
            try await DeviceLogRepository(database: seed).append([
                DeviceLogEntry(
                    deviceID: "d",
                    capability: "c",
                    value: 1,
                    observedAt: now.addingTimeInterval(-31 * 86400)
                ),
                DeviceLogEntry(deviceID: "d", capability: "c", value: 2, observedAt: now.addingTimeInterval(-86400)),
            ])
        }
        let runtime = AppRuntime(
            configuration: AppRuntimeConfiguration(databaseURL: url, webhook: WebhookServerConfiguration(port: 0)),
            backends: [],
            clock: ManualClock(now: now),
            notificationChannels: [],
            transport: ScriptedTransport(),
            secrets: { _ in InMemorySecretStore() }
        )
        await runtime.start()
        let stats = try await runtime.deviceLogStats()
        #expect(stats.rows == 1)
        #expect(stats.oldest == now.addingTimeInterval(-86400))
        await runtime.stop()
    }

    @Test("diagnostics carry device_log as counts, size, span, drops and the enabled flag — never a row or name")
    func diagnosticsBlock() async throws {
        let harness = try RuntimeHarness()
        try await harness.start()
        let deviceLog = try #require(await harness.runtime.deviceLog)
        // A device the hub does not hold, so the launch catch-up (which compares hub devices with the log) leaves
        // the row count alone.
        let secretDevice = "homekit:SECRET-ACCESSORY-4242:SECRET-SERVICE"
        try await deviceLog.append([DeviceLogEntry(
            deviceID: secretDevice, capability: "temperature", value: "secret-reading-4242",
            observedAt: RuntimeHarness.t0
        )])
        try await harness.waitUntil("the cache holds the climate sensor") {
            try await deviceLog.devices().contains { $0.id == RuntimeHarness.climateID.rawValue }
        }
        let report = await harness.runtime.diagnosticsReport(app: Self.app, logs: LogCollector(maxEntries: 1))
        let block = try #require(report.deviceLog)
        #expect(block.rows == 1)
        #expect(block.bytes > 0)
        #expect(block.dropped == 0)
        #expect(block.enabled)
        #expect(block.oldest == RuntimeHarness.t0)
        #expect(block.newest == RuntimeHarness.t0)

        let data = try report.encoded()
        let object = try #require(try JSONDecoder().decode(JSONValue.self, from: data).objectValue)
        let encoded = try #require(object["device_log"]?.objectValue)
        #expect(Set(encoded.keys) == ["rows", "bytes", "dropped", "oldest", "newest", "enabled"])
        let blockText = try #require(try String(bytes: JSONCoding.encoder.encode(encoded), encoding: .utf8))
        #expect(!blockText.contains("secret-reading-4242"))
        #expect(!blockText.contains(secretDevice))
        #expect(!blockText.contains(RuntimeHarness.climateID.rawValue))
        let json = try #require(String(bytes: data, encoding: .utf8))
        #expect(!json.contains("secret-reading-4242"), "no log value anywhere in the report")
        #expect(try DiagnosticsReport.decode(data).deviceLog == block)
        await harness.runtime.stop()
    }
}
