import FlowEngine
import Foundation
import Testing

@Suite("Model Codable")
struct CodableTests {
    private func roundTrip<Value: Codable & Equatable>(_ value: Value) throws -> Value {
        let data = try JSONEncoder().encode(value)
        return try JSONDecoder().decode(Value.self, from: data)
    }

    @Test("The sample Flow round-trips through Foundation JSON unchanged")
    func flowRoundTrip() throws {
        var flow = SampleFlow.eveningMotionLights
        flow.createdAt = Date(timeIntervalSince1970: 1_756_000_000)
        flow.updatedAt = Date(timeIntervalSince1970: 1_758_000_000)
        #expect(try roundTrip(flow) == flow)
    }

    @Test("Every action round-trips, config included")
    func actionRoundTrip() throws {
        for action in SampleFlow.actions {
            #expect(try roundTrip(action) == action)
        }
    }

    @Test("Edges, points, ids and ports round-trip")
    func smallValuesRoundTrip() throws {
        for edge in SampleFlow.edges {
            #expect(try roundTrip(edge) == edge)
        }
        #expect(try roundTrip(Point(x: -12.5, y: 760)) == Point(x: -12.5, y: 760))
        #expect(try roundTrip([SampleFlow.actionID(3)]) == [SampleFlow.actionID(3)])
        #expect(try roundTrip([SampleFlow.flowID(1)]) == [SampleFlow.flowID(1)])
        #expect(try roundTrip([Port.error]) == [.error])
        #expect(try roundTrip([ActionType.sendToFlow]) == [.sendToFlow])
        #expect(try roundTrip([ActionCategory.io]) == [.io])
    }

    @Test("Ids encode as the UUID string")
    func idsEncodeAsStrings() throws {
        let data = try JSONEncoder().encode(["id": SampleFlow.actionID(3)])
        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(text == #"{"id":"A0000000-0000-4000-8000-000000000003"}"#)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode([String: ActionID].self, from: Data(#"{"id":"nope"}"#.utf8))
        }
    }

    @Test("The export-format shape decodes, with defaults for what it omits (PRD §10)")
    func decodesExportShape() throws {
        let json = """
        {
          "slug": "leak_alert",
          "name": "Leak alert",
          "actions": [
            { "slug": "leak_seen", "type": "device_event", "name": "Leak seen" },
            {
              "slug": "tell_me", "type": "notify", "name": "Tell me",
              "config": { "title": "Leak!" }, "position": { "x": 10, "y": 20 }
            }
          ],
          "edges": [ { "from": "leak_seen", "to": "tell_me" } ]
        }
        """
        let flow = try JSONDecoder().decode(Flow.self, from: Data(json.utf8))
        #expect(flow.enabled)
        #expect(flow.version == 1)
        #expect(flow.description.isEmpty)
        #expect(flow.tags.isEmpty)
        #expect(flow.returnAction == nil)
        #expect(flow.edges == [Edge(from: "leak_seen", port: .default, to: "tell_me")])
        let trigger = try #require(flow.action("leak_seen"))
        #expect(trigger.position == .zero)
        #expect(trigger.config.isEmpty)
        #expect(trigger.notes.isEmpty)
        #expect(trigger.enabled)
        #expect(try #require(flow.action("tell_me")).position == Point(x: 10, y: 20))
        // The empty Device Event config decodes; validation then asks for its two required keys (PRD §7.1 T1).
        #expect(flow.validate().map(\.field) == ["device_id", "capability"])
        #expect(flow.validate().allSatisfy { $0.code == .invalidConfig })
    }

    @Test("return_action, created_at and updated_at use snake_case keys (PRD §9.1)")
    func snakeCaseKeys() throws {
        let flow = SampleFlow.eveningMotionLights
        let data = try JSONEncoder().encode(flow)
        let text = try #require(String(bytes: data, encoding: .utf8))
        #expect(text.contains(#""return_action":"store_reading""#))
        let decoded = try JSONDecoder().decode(Flow.self, from: data)
        #expect(decoded.returnAction == "store_reading")
    }

    @Test("A malformed action slug fails the whole decode")
    func rejectsInvalidActionSlug() {
        let json = #"{"slug":"ok","name":"Ok","actions":[{"slug":"Not Ok","type":"notify","name":"x"}]}"#
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(Flow.self, from: Data(json.utf8))
        }
    }
}
