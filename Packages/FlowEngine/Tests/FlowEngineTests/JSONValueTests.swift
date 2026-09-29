import FlowEngine
import Foundation
import Testing

@Suite("JSONValue")
struct JSONValueTests {
    @Test func literalsBuildValues() {
        let value: JSONValue = ["a": 1, "b": [true, nil, "x", 2.5], "c": ["d": "e"]]
        #expect(value["a"] == .number(1))
        #expect(value["b"]?[1] == .null)
        #expect(value["b"]?[3]?.doubleValue == 2.5)
        #expect(value["c"]?["d"]?.stringValue == "e")
        #expect(value["missing"] == nil)
        #expect(value["b"]?[99] == nil)
    }

    @Test func intValueOnlyForWholeNumbers() {
        #expect(JSONValue.number(60).intValue == 60)
        #expect(JSONValue.number(60.5).intValue == nil)
        #expect(JSONValue.string("60").intValue == nil)
    }

    @Test func typeNames() {
        #expect(JSONValue.null.typeName == "null")
        #expect(JSONValue.bool(true).typeName == "boolean")
        #expect(JSONValue.number(1).typeName == "number")
        #expect(JSONValue.string("").typeName == "string")
        #expect(JSONValue.array([]).typeName == "array")
        #expect(JSONValue.object([:]).typeName == "object")
    }

    @Test func descriptionIsCompactAndSorted() {
        let value: JSONValue = ["z": 1, "a": ["q\"uote", 2.5, nil, false], "m": ["k": 60]]
        #expect(value.description == #"{"a":["q\"uote",2.5,null,false],"m":{"k":60},"z":1}"#)
    }

    @Test func roundTripsThroughFoundationJSON() throws {
        let original: JSONValue = [
            "n": 60,
            "f": 1.25,
            "s": "hi",
            "b": true,
            "nil": nil,
            "arr": [1, [2, 3]],
            "obj": ["x": -4],
        ]
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(JSONValue.self, from: data)
        #expect(decoded == original)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(text.contains("\"n\":60"), "whole numbers encode without a fractional part: \(text)")
        #expect(text.contains("\"f\":1.25"))
    }

    @Test func decodesArbitraryJSON() throws {
        let text = #"""
        {"status":200,"headers":{"Content-Type":"application/json"},"body":{"main":{"temp":18.4}},"tags":[]}
        """#
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
        #expect(value["status"]?.intValue == 200)
        #expect(value["body"]?["main"]?["temp"]?.doubleValue == 18.4)
        #expect(value["tags"] == .array([]))
    }
}
