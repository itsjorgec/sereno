// Path formatting, pretty-printing and the line/column JSON parser.

import FlowEngine
@testable import FlowUI
import Testing

@Suite("JSON paths, pretty printer and parser")
struct JSONPathAndParserTests {
    @Test func identifiersUseDotNotation() {
        #expect(JSONPath.format([.key("a"), .key("b_2"), .key("_c")]) == "a.b_2._c")
    }

    @Test func nonIdentifiersUseBrackets() {
        #expect(JSONPath.format([.key("key with space")]) == "[\"key with space\"]")
        #expect(JSONPath.format([.key("a"), .key("x-y"), .key("z")]) == "a[\"x-y\"].z")
        #expect(JSONPath.format([.key("1abc")]) == "[\"1abc\"]")
        #expect(JSONPath.format([.key("")]) == "[\"\"]")
    }

    @Test func arraysUseIndexes() {
        #expect(JSONPath.format([.key("a"), .index(0), .key("c")]) == "a[0].c")
        #expect(JSONPath.format([.index(2), .index(3)]) == "[2][3]")
    }

    @Test func quotesAndBackslashesAreEscaped() {
        #expect(JSONPath.format([.key("say \"hi\"")]) == "[\"say \\\"hi\\\"\"]")
    }

    @Test func referenceAndTemplate() {
        #expect(JSONPath.reference(root: "event", path: "a.b") == "event.a.b")
        #expect(JSONPath.reference(root: "event", path: "[0]") == "event[0]")
        #expect(JSONPath.reference(root: nil, path: "a.b") == "a.b")
        #expect(JSONPath.reference(root: "", path: "a") == "a")
        #expect(JSONPath.reference(root: "event", path: "") == "event")
        #expect(JSONPath.template(root: "event", path: "a") == "{{ event.a }}")
        #expect(JSONPath.template(root: nil, path: "a") == "{{ a }}")
    }

    @Test func prettyPrintsSortedAndIndented() {
        let value: JSONValue = ["b": [1, 2], "a": "x", "c": [:], "d": []]
        let expected = """
        {
          "a": "x",
          "b": [
            1,
            2
          ],
          "c": {},
          "d": []
        }
        """
        #expect(JSONPretty.string(value) == expected)
    }

    @Test func prettyOutputRoundTripsThroughParser() throws {
        let value: JSONValue = ["s": "line\nbreak \"q\" é", "n": 1.5, "t": true, "z": nil, "arr": [[1], ["k": 2]]]
        #expect(try JSONTextParser.parse(JSONPretty.string(value)).get() == value)
    }

    @Test func parsesScalarsAndNesting() throws {
        #expect(try JSONTextParser.parse(" 12.5e1 ").get() == .number(125))
        #expect(try JSONTextParser.parse("\"\\u00e9\\ud83d\\ude00\"").get() == .string("é😀"))
        #expect(try JSONTextParser.parse("{\"a\":[true,null,{}]}").get() == ["a": [true, nil, [:]]])
    }

    @Test func errorsCarryLineAndColumn() {
        guard case let .failure(error) = JSONTextParser.parse("{\n  \"a\": 1,\n  \"b\" 2\n}") else {
            Issue.record("expected a parse failure")
            return
        }
        #expect(error.line == 3)
        #expect(error.column == 7)
        #expect(error.description.hasPrefix("Line 3, column 7"))
    }

    @Test(arguments: ["", "{", "[1,]", "{\"a\":}", "01", "1.", "\"abc", "tru", "{} x", "[1 2]", "{'a':1}", "\"\\x\""])
    func rejectsInvalidInput(_ text: String) {
        if case .success = JSONTextParser.parse(text) {
            Issue.record("accepted \(text)")
        }
    }

    @Test func rejectsExcessiveNesting() {
        let deep = String(repeating: "[", count: 200) + String(repeating: "]", count: 200)
        if case .success = JSONTextParser.parse(deep) {
            Issue.record("accepted 200 levels")
        }
    }
}
