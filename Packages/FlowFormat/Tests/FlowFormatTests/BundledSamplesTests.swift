// BundledSamplesTests — every importable sample under the repo's `Fixtures/samples/` (D-69, ADR 0032 §1).
import FlowEngine
import FlowFormat
import Foundation
import Testing

@Suite("Bundled sample Flows")
struct BundledSamplesTests {
    /// File names under the repo's `Fixtures/samples/`; this file sits five levels below the repo root.
    static let samples: [String] = {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/samples")
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        return names.filter { $0.hasSuffix(".flow.json") }.sorted()
    }()

    @Test func samplesAreFound() {
        #expect(Self.samples.contains("humidity-history.flow.json"))
        #expect(Self.samples.contains("humidity-sampler.flow.json"))
    }

    @Test("validates with no issues, needs no device mapping, imports disabled", arguments: samples)
    func sampleIsCleanAndMappingFree(name: String) throws {
        let document = try FlowFormat.decode(Fixtures.repoData("samples/" + name))
        #expect(FlowValidator.validate(document).isEmpty)
        #expect(document.deviceRefs?.isEmpty ?? true)
        #expect(document.credentialRefs?.isEmpty ?? true)

        let encoded = try #require(String(bytes: Fixtures.repoData("samples/" + name), encoding: .utf8))
        #expect(!encoded.contains("$device."), "a sample must not need the device mapping sheet")
        #expect(!encoded.contains("homekit:"))

        let flow = try FlowImporter.flow(from: document)
        #expect(flow.enabled == false)
        #expect(flow.validate().isEmpty)
    }

    @Test func humidityHistoryUsesAnyDeviceAndRoundTrips() throws {
        let document = try FlowFormat.decode(Fixtures.repoData("samples/humidity-history.flow.json"))
        #expect(document.flow.slug == "humidity_history")
        let flow = try FlowImporter.flow(from: document)
        let trigger = try #require(flow.action("capture_humidity"))
        #expect(trigger.config["device_id"] == .string(DeviceEventConfig.anyDevice))
        #expect(DeviceEventConfig(config: trigger.config)?.matchesAnyDevice == true)

        let exported = try FlowExporter.document(from: flow) { _ in nil }
        #expect(exported.actions.first { $0.slug == "capture_humidity" }?.config["device_id"] == "any")
        #expect(exported.deviceRefs == nil)
    }

    @Test func humiditySamplerReadsAnyDeviceAndStoresEach() throws {
        let document = try FlowFormat.decode(Fixtures.repoData("samples/humidity-sampler.flow.json"))
        #expect(document.flow.slug == "humidity_sampler")
        let flow = try FlowImporter.flow(from: document)

        let trigger = try #require(flow.action("every_30_minutes"))
        let schedule = try #require(ScheduleConfig(config: trigger.config))
        #expect(schedule.mode == .interval)
        #expect(schedule.interval?.seconds == 1800)

        let get = try #require(flow.action("get_humidity"))
        let read = try #require(DeviceActionConfig(config: get.config))
        #expect(read.mode == .get)
        #expect(read.isAnyDevice && read.isListForm)
        #expect(read.capability == "humidity")
        #expect(ActionConfigs.declaredOutputShape(for: get) == DeviceActionConfig.readingsShape)

        let store = try #require(flow.action("store_readings"))
        let config = try #require(StoreConfig(config: store.config))
        #expect(config.table == "humidity", "the table Humidity history writes (ADR 0032 section 1)")
        #expect(config.each?.raw == "{{ get_humidity.readings }}")
        #expect(config.row.objectValue?.keys.sorted() == ["device", "device_id", "observed_at", "room", "value"])
        #expect(ActionConfigs.declaredOutputShape(for: store) == StoreConfig.eachOutputShape)

        let exported = try FlowExporter.document(from: flow) { _ in nil }
        #expect(exported.actions.first { $0.slug == "get_humidity" }?.config["device_id"] == "any")
        #expect(exported.deviceRefs == nil)
    }
}
