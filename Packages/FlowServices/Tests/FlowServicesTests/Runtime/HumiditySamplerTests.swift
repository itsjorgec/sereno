// HumiditySamplerTests — the bundled `humidity-sampler` Flow end to end on SimulatedBackend (ADR 0033 §7), and the
// live sample of a Device Action in `get` mode (ADR 0033 §5, D-45).

import DeviceKit
import FlowEngine
import FlowFormat
import FlowServices
import Foundation
import Testing

@Suite("Humidity sampler and get live samples", .timeLimit(.minutes(1)))
struct HumiditySamplerTests {
    typealias Harness = RuntimeHarness

    private func started() async throws -> Harness {
        let harness = try Harness()
        try await harness.start()
        try await harness.waitUntil("hub has devices") {
            await harness.runtime.deviceHub?.device(Harness.climateID) != nil
        }
        return harness
    }

    /// The humidity devices of the fixture snapshot, by name then id (the order `"any"` reads them in).
    private func humidityDevices(_ harness: Harness) async -> [Device] {
        await (harness.runtime.deviceHub?.devices() ?? [])
            .filter { $0.capabilities.contains(.humidity) }
            .sorted { ($0.name, $0.id.rawValue) < ($1.name, $1.id.rawValue) }
    }

    private func makeUnreachable(_ harness: Harness, _ id: DeviceID) async throws {
        await harness.backend.setReachable(id, false)
        try await harness.waitUntil("hub sees the device unreachable") {
            await harness.runtime.deviceHub?.device(id)?.reachable == false
        }
    }

    private static func samplerFlow() throws -> Flow {
        let document = try FlowFormat.decode(Data(contentsOf: Harness.fixture("samples/humidity-sampler.flow.json")))
        return try FlowImporter.flow(from: document)
    }

    // MARK: - End to end

    @Test("every 30 minutes: one row per humidity device, NULL for the unreachable one, which AVG ignores")
    func samplerEndToEnd() async throws {
        let harness = try await started()
        let devices = await humidityDevices(harness)
        #expect(devices.count == 3, "the fixture snapshot has three humidity devices")
        // The snapshot's Nursery Humidifier is unreachable: the one sensor that does not answer.
        let unreachable = devices.filter { !$0.reachable }
        #expect(unreachable.count == 1)
        let dead = try #require(unreachable.first)

        var flow = try Self.samplerFlow()
        #expect(!flow.enabled, "an import starts disabled")
        flow.enabled = true
        let saved = try await harness.save(flow)
        #expect(await harness.runtime.status.registeredTriggers == ["schedule": 1])

        await waitForSleeper(on: harness.clock, deadline: Harness.t0.addingTimeInterval(1800))
        await harness.clock.advance(by: 1800)
        let run = try await harness.finishedRun(of: saved.id)
        #expect(run.status == .succeeded, "a sensor that does not answer does not fail the list form")

        let tables = try #require(await harness.runtime.userTables)
        let sql = "SELECT device_id, device, room, value FROM user_humidity ORDER BY device"
        let rows = try await tables.query(sql: sql).rows
        #expect(rows.count == devices.count, "one row per humidity device")
        #expect(Set(rows.compactMap { $0.first?.stringValue }) == Set(devices.map(\.id.rawValue)))
        for device in devices {
            let row = try #require(rows.first { $0.first?.stringValue == device.id.rawValue })
            #expect(row[1].stringValue == device.name)
            #expect(row[2].stringValue == device.room)
            if device.id == dead.id {
                #expect(row[3] == .null, "the unreachable sensor stores value NULL")
            } else {
                #expect(row[3] == device.value(of: .humidity), "\(device.name)")
            }
        }

        let alive = devices.filter { $0.id != dead.id }.compactMap { $0.value(of: .humidity)?.doubleValue }
        let expected = alive.reduce(0, +) / Double(alive.count)
        let average = try await tables.query(sql: "SELECT AVG(value), COUNT(value), COUNT(*) FROM user_humidity").rows
        #expect(average.first?[0].doubleValue == expected, "AVG skips the NULL row")
        #expect(average.first?[1] == .number(Double(alive.count)))
        #expect(average.first?[2] == .number(Double(devices.count)))
        await harness.runtime.stop()
    }

    // MARK: - Live sample of a get

    /// Schedule → Device Action get with `get` → Transform; the test is of the Transform.
    private func getFlow(_ get: [String: JSONValue]) -> Flow {
        var config = get
        config["mode"] = "get"
        config["capability"] = "humidity"
        return Flow(
            slug: "reader",
            name: "Reader",
            actions: [
                Action(slug: "tick", type: .schedule, name: "Tick", config: ["mode": "interval", "expression": "30m"]),
                Action(slug: "get_humidity", type: .deviceAction, name: "Get", config: config),
                Action(slug: "echo", type: .transform, name: "Echo", config: ["template": "{{ get_humidity }}"]),
            ],
            edges: [Edge(from: "tick", to: "get_humidity"), Edge(from: "get_humidity", to: "echo")]
        )
    }

    private func testEcho(_ harness: Harness, _ flow: Flow) async throws -> ActionTestResult {
        let saved = try await harness.save(flow)
        return try await harness.runtime.testAction(flowID: saved.id, actionID: #require(saved.action("echo")).id)
    }

    private static let readingKeys = [
        "capability", "capability_name", "device", "error", "observed_at", "previous_value", "value", "value_text",
    ]

    @Test("single form: the reading the executor emits, from the value the hub holds, error null")
    func singleSample() async throws {
        let harness = try await started()
        let device = try #require(await harness.runtime.deviceHub?.device(Harness.climateID))
        let result = try await testEcho(harness, getFlow(["device_id": .string(Harness.climateID.rawValue)]))
        #expect(result.inputSource == .liveSample)
        let sample = result.inputUsed
        #expect(sample.objectValue?.keys.sorted() == (Self.readingKeys + ["live_sample"]).sorted())
        #expect(sample["value"] == device.value(of: .humidity))
        #expect(sample["value_text"]?.stringValue != nil)
        #expect(sample["error"] == .null)
        #expect(sample["previous_value"] == .null)
        #expect(sample["stale"] == nil)
        #expect(sample["device"]?["id"]?.stringValue == Harness.climateID.rawValue)
        #expect(sample["device"]?["room"]?.stringValue == device.room)
        #expect(sample["observed_at"]?.stringValue == "2026-09-30T12:00:00Z")
        #expect(sample["live_sample"] == true)
        #expect(result.output == sample, "the Transform sees the sample as {{ get_humidity }}")
        await harness.runtime.stop()
    }

    @Test("list form with any: every humidity device by name, an unreachable one null with its error")
    func anySample() async throws {
        let harness = try await started()
        let devices = await humidityDevices(harness)
        // The snapshot's Nursery Humidifier is unreachable; make the Office Air Monitor (last by name) one too.
        let dead = try #require(devices.last)
        try await makeUnreachable(harness, dead.id)
        let failedIDs = devices.filter { $0.id == dead.id || !$0.reachable }.map(\.id.rawValue)
        #expect(failedIDs.count == 2)
        let result = try await testEcho(harness, getFlow(["device_id": "any"]))
        #expect(result.inputSource == .liveSample)
        let sample = result.inputUsed
        #expect(sample.objectValue?.keys.sorted()
            == ["capability", "capability_name", "count", "failed_count", "live_sample", "observed_at", "readings"])
        let readings = try #require(sample["readings"]?.arrayValue)
        #expect(readings.map { $0["device"]?["id"]?.stringValue } == devices.map(\.id.rawValue))
        #expect(sample["count"] == .number(Double(devices.count)))
        #expect(sample["failed_count"] == .number(Double(failedIDs.count)))
        for (reading, device) in zip(readings, devices) {
            #expect(reading.objectValue?.keys.sorted() == Self.readingKeys)
            if failedIDs.contains(device.id.rawValue) {
                #expect(reading["value"] == .null)
                #expect(reading["value_text"] == .null)
                #expect(reading["error"]?["code"] == "device_unreachable")
            } else {
                #expect(reading["error"] == .null)
                #expect(reading["value"] == device.value(of: .humidity))
            }
        }
        await harness.runtime.stop()
    }

    @Test("list form with device_ids[] of one: still the readings envelope")
    func oneInListSample() async throws {
        let harness = try await started()
        let result = try await testEcho(harness, getFlow(["device_ids": [.string(Harness.climateID.rawValue)]]))
        #expect(result.inputSource == .liveSample)
        #expect(result.inputUsed["count"] == 1)
        #expect(result.inputUsed["readings"]?[0]?["device"]?["id"]?.stringValue == Harness.climateID.rawValue)
        await harness.runtime.stop()
    }

    @Test("single form on an unreachable device, or an unknown device: the declared reading shape instead")
    func singleFallsBack() async throws {
        let harness = try await started()
        let unknown = try await testEcho(harness, getFlow(["device_id": "homekit:nope:nope"]))
        #expect(unknown.inputSource == .declaredShape)
        #expect(unknown.inputUsed["declared_shape"] == true)
        #expect(unknown.inputUsed["observed_at"] != nil, "the get's reading shape, not the set result")
        #expect(unknown.inputUsed["confirmed_value"] == nil)

        try await makeUnreachable(harness, Harness.climateID)
        var single = getFlow(["device_id": .string(Harness.climateID.rawValue)])
        single.slug = "reader_single"
        let dead = try await testEcho(harness, single)
        #expect(dead.inputSource == .declaredShape, "the action would fail, so there is no live reading")
        await harness.runtime.stop()
    }

    /// A reachable humidity sensor that has never reported a value, added to the hub.
    private func addSilentSensor(_ harness: Harness) async throws -> DeviceID {
        let id = DeviceID(backend: "homekit", accessory: "silent", service: "1")
        await harness.backend.simulate(.deviceAdded(Device(
            id: id, backend: "homekit", name: "Attic Sensor", room: "Attic", type: .sensor,
            capabilities: [.humidity], reachable: true, lastSeen: nil, state: [:]
        )))
        try await harness.waitUntil("hub has the silent sensor") { await harness.runtime.deviceHub?.device(id) != nil }
        return id
    }

    @Test("list form: a device that never reported the value is value null with error no_value, counted failed")
    func neverReportedInList() async throws {
        let harness = try await started()
        let silent = try await addSilentSensor(harness)
        let ids: [JSONValue] = [.string(Harness.climateID.rawValue), .string(silent.rawValue)]
        let result = try await testEcho(harness, getFlow(["device_ids": .array(ids)]))
        #expect(result.inputSource == .liveSample)
        #expect(result.inputUsed["failed_count"] == 1)
        let reading = try #require(result.inputUsed["readings"]?[1])
        #expect(reading["value"] == .null)
        #expect(reading["error"]?["code"] == "no_value")
        #expect(result.inputUsed["readings"]?[0]?["error"] == .null)
        await harness.runtime.stop()
    }

    @Test("single form on a device that never reported the value: the declared reading shape instead")
    func neverReportedSingle() async throws {
        let harness = try await started()
        let silent = try await addSilentSensor(harness)
        let result = try await testEcho(harness, getFlow(["device_id": .string(silent.rawValue)]))
        #expect(result.inputSource == .declaredShape, "the action would fail with no_value")
        await harness.runtime.stop()
    }

    @Test("the declared sample of a reading has error null, so a Test on it does not see every reading failed")
    func declaredReadingErrorIsNull() async throws {
        let harness = try await started()
        let single = try await testEcho(harness, getFlow(["device_id": "homekit:nope:nope"]))
        #expect(single.inputSource == .declaredShape)
        #expect(single.inputUsed["error"] == .null)
        var list = getFlow(["device_ids": ["homekit:nope:nope"]])
        list.slug = "reader_list"
        let many = try await testEcho(harness, list)
        #expect(many.inputSource == .declaredShape)
        #expect(many.inputUsed["readings"]?[0]?["error"] == .null)
        #expect(many.inputUsed["readings"]?[0]?["observed_at"] != nil)
        await harness.runtime.stop()
    }

    @Test("a Store with each after an unknown-device get: declared shapes follow the config")
    func declaredShapesFollowConfig() async throws {
        let harness = try await started()
        var flow = getFlow(["device_ids": ["homekit:nope:nope"]])
        flow.actions.append(Action(slug: "after", type: .transform, name: "After", config: ["template": "{{ x }}"]))
        flow.actions[2] = Action(
            slug: "echo", type: .store, name: "Store",
            config: ["table": "t", "each": "{{ get_humidity.readings }}", "row": ["v": "{{ item.value }}"]]
        )
        flow.edges.append(Edge(from: "echo", to: "after"))
        let saved = try await harness.save(flow)
        let store = try #require(saved.action("echo"))
        let after = try #require(saved.action("after"))

        let storeTest = await harness.runtime.testAction(flowID: saved.id, actionID: store.id)
        #expect(storeTest.inputSource == .declaredShape)
        #expect(storeTest.inputUsed["readings"]?.arrayValue != nil, "a get in list form declares readings")

        let afterTest = await harness.runtime.testAction(flowID: saved.id, actionID: after.id)
        #expect(afterTest.inputSource == .declaredShape)
        #expect(afterTest.inputUsed["row_ids"]?.arrayValue != nil, "a Store with each declares row_ids")
        await harness.runtime.stop()
    }
}
