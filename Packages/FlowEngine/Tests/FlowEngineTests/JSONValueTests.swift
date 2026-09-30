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

    // MARK: - Decoding depth cap (PLAN slice-2 open item, ADR 0022 §7)

    private static func decode(_ text: String) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: Data(text.utf8))
    }

    private static func nestedArrays(_ levels: Int, leaf: String = "") -> String {
        String(repeating: "[", count: levels) + leaf + String(repeating: "]", count: levels)
    }

    private static func nestedObjects(_ levels: Int) -> String {
        String(repeating: #"{"a":"#, count: levels) + "1" + String(repeating: "}", count: levels)
    }

    private static func expectDepthError(_ text: String) {
        do {
            _ = try decode(text)
            Issue.record("expected a depth error")
        } catch let DecodingError.dataCorrupted(context) {
            #expect(context.debugDescription.contains("\(JSONValue.maxDecodingDepth)"))
        } catch {
            Issue.record("wrong error: \(error)")
        }
    }

    @Test func limitIsSixtyFour() {
        #expect(JSONValue.maxDecodingDepth == 64)
    }

    @Test func sixtyFourDeepArrayDecodes() throws {
        let value = try Self.decode(Self.nestedArrays(64))
        var depth = 0
        var cursor = value
        while let inner = cursor.arrayValue {
            depth += 1
            guard let next = inner.first else { break }
            cursor = next
        }
        #expect(depth == 64)
    }

    @Test func sixtyFourDeepArrayWithScalarLeafDecodes() throws {
        #expect(throws: Never.self) { try Self.decode(Self.nestedArrays(64, leaf: "1")) }
    }

    @Test func sixtyFiveDeepArrayThrows() {
        Self.expectDepthError(Self.nestedArrays(65))
        Self.expectDepthError(Self.nestedArrays(65, leaf: "1"))
    }

    @Test func sixtyFourDeepObjectDecodes() throws {
        #expect(throws: Never.self) { try Self.decode(Self.nestedObjects(64)) }
    }

    @Test func sixtyFiveDeepObjectThrows() {
        Self.expectDepthError(Self.nestedObjects(65))
    }

    @Test func mixedNestingAtTheBoundary() throws {
        // Alternate array/object: 32 pairs = 64 levels.
        let ok = String(repeating: #"[{"a":"#, count: 32) + "1" + String(repeating: "}]", count: 32)
        #expect(throws: Never.self) { try Self.decode(ok) }
        // One more array level makes 65.
        Self.expectDepthError("[" + ok + "]")
        // Object as the 65th level.
        Self.expectDepthError(#"{"a":"# + ok + "}")
    }

    @Test func deepSiblingDoesNotMaskShallowOnes() throws {
        let value = try Self.decode("[[1],[2,[3]]," + Self.nestedArrays(63) + "]")
        #expect(value[0]?[0] == .number(1))
        Self.expectDepthError("[[1]," + Self.nestedArrays(64) + "]")
    }

    @Test func encoderIsNotCapped() throws {
        var value = JSONValue.number(1)
        for _ in 0 ..< 100 {
            value = .array([value])
        }
        let data = try JSONEncoder().encode(value)
        #expect(String(bytes: data, encoding: .utf8)?.hasPrefix(String(repeating: "[", count: 100)) == true)
        // The encoded text is deeper than the cap, so it does not decode back.
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(JSONValue.self, from: data) }
    }

    @Test func invalidScalarStillReportsNotAJSONValue() {
        #expect(throws: DecodingError.self) { try Self.decode("nope") }
    }
}
