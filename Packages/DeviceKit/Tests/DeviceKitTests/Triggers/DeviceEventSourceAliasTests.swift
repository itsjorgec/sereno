import DeviceKit
import FlowEngine
import Foundation
import Testing

/// ADR 0037 §7: a Device Event trigger on a treated standard slug also watches the custom behind it; events keep the
/// custom slug and read with the alias's name and text.
@Suite("DeviceEventSource and capability aliases (ADR 0037 §7)", .timeLimit(.minutes(1)))
struct DeviceEventSourceAliasTests {
    typealias Alias = AliasFixture

    static let warmth = Capability.custom(Alias.warmth)

    static func config(_ device: String, _ capability: String) -> [String: JSONValue] {
        ["device_id": .string(device), "capability": .string(capability), "condition": "changed"]
    }

    static func harness(_ aliases: [CapabilityAlias]) async throws -> TriggerHarness {
        let harness = try await TriggerHarness.make(extra: [Alias.vendorHub])
        await harness.hub.setCapabilityAliases(CapabilityAliasTable(aliases))
        return harness
    }

    @Test("a trigger on the treated slug fires from the custom's event, seeded from the custom's value")
    func treatedFires() async throws {
        let harness = try await Self.harness([Alias.warmthAlias])
        try await harness.register(Self.config(Alias.hubID.rawValue, "temperature"))
        await harness.change(Alias.hubID, Self.warmth, 23)
        let fires = await harness.settle()
        #expect(fires.count == 1)
        let event = try #require(fires.first?.event)
        #expect(event["capability"] == .string(Self.warmth.stringValue), "events keep the custom slug")
        #expect(event["capability_name"] == "Warmth")
        #expect(event["value"] == 23)
        #expect(event["value_text"] == "23 °C")
        #expect(event["previous_value"] == 21.5, "seeded from the custom's value")
    }

    @Test("an \"any\" trigger on the treated slug fires from the custom on the aliased device and from real sensors")
    func anyDevice() async throws {
        let harness = try await Self.harness([Alias.warmthAlias])
        try await harness.register(Self.config("any", "temperature"))
        await harness.change(Alias.hubID, Self.warmth, 24)
        await harness.change(TriggerFixture.sensorID, .temperature, 22)
        let fires = await harness.settle()
        #expect(fires.compactMap { $0.event["device"]?["id"] } == [
            .string(Alias.hubID.rawValue), .string(TriggerFixture.sensorID.rawValue),
        ])
    }

    @Test("the alias is looked up when the change arrives: removing it stops the treated trigger")
    func aliasRemoved() async throws {
        let harness = try await Self.harness([Alias.warmthAlias])
        try await harness.register(Self.config("any", "temperature"))
        await harness.hub.setCapabilityAliases(.empty)
        await harness.change(Alias.hubID, Self.warmth, 25)
        #expect(await harness.settle().isEmpty)
    }

    @Test("a trigger on the custom itself still fires, and reads with the alias's label")
    func customTrigger() async throws {
        let harness = try await Self.harness([Alias.modeAlias(writable: false)])
        try await harness.register(Self.config(Alias.hubID.rawValue, "custom(\(Alias.mode))"))
        await harness.change(Alias.hubID, .custom(Alias.mode), 2)
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["value"] == 2, "values stay raw")
        #expect(fires.first?.event["value_text"] == "Deep")
        #expect(fires.first?.event["previous_value_text"] == "Light")
        #expect(fires.first?.event["capability_name"] == "Mode")
    }

    @Test("a treated trigger is reconciled through the custom after a stop")
    func reconciles() async throws {
        let harness = try await Self.harness([Alias.warmthAlias])
        try await harness.register(Self.config(Alias.hubID.rawValue, "temperature"))
        await harness.source.stop()
        let observer = await harness.hub.events()
        await harness.change(Alias.hubID, Self.warmth, 26)
        _ = await firstEvent(in: observer, timeout: .seconds(1)) { event in
            if case let .stateChanged(device, capability, _, _, _) = event {
                return device == Alias.hubID && capability == Self.warmth
            }
            return false
        }
        await harness.source.start()
        await harness.source.reconcile()
        let fires = await harness.settle()
        #expect(fires.count == 1)
        #expect(fires.first?.event["value"] == 26)
        #expect(fires.first?.event["previous_value"] == 21.5)
    }
}
