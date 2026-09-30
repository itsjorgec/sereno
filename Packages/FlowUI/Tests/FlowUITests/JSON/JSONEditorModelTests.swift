// Pure mutations of JSONEditorModel.

import FlowEngine
@testable import FlowUI
import Testing

@Suite("JSONEditorModel")
struct JSONEditorModelTests {
    static let sample: JSONValue = ["a": "1", "b": 2, "c": ["x": true], "d": ["p", "q"]]

    private func id(_ model: JSONEditorModel, _ key: String) -> Int {
        model.root.children?.first { $0.key == key }?.id ?? -1
    }

    @Test func roundTripsValues() {
        #expect(JSONEditorModel(Self.sample).value == Self.sample)
        #expect(JSONEditorModel(.null).value == .null)
        #expect(JSONEditorModel(.number(1.5)).value == .number(1.5))
    }

    @Test func rowsIncludeAddRowsAndDepth() {
        let model = JSONEditorModel(["c": ["x": true], "d": ["p"]])
        let kinds = model.rows.map { "\($0.depth):\($0.id.prefix(1))" }
        // c, x, add(c), d, [0], add(d), add(root)
        #expect(kinds == ["0:n", "1:n", "1:a", "0:n", "1:n", "1:a", "0:a"])
    }

    @Test func scalarRootHasASingleNodeRow() {
        #expect(JSONEditorModel("hi").rows.count == 1)
    }

    @Test func setKeyAllowsDuplicatesThenNormalizes() {
        var model = JSONEditorModel(["a": 1, "b": 2])
        model.setKey(id(model, "b"), to: "a")
        #expect(model.duplicateKeyIDs.count == 1)
        #expect(model.value.objectValue?.keys.sorted() == ["a", "a_2"])
        model.normalizeKeys()
        #expect(model.duplicateKeyIDs.isEmpty)
        #expect(model.root.children?.map(\.key) == ["a", "a_2"])
    }

    @Test func renameKeyAppliesSuffixOnCollision() {
        var model = JSONEditorModel(["a": 1, "b": 2])
        let applied = model.renameKey(id(model, "b"), to: "a")
        #expect(applied == "a_2")
        #expect(model.value == ["a": 1, "a_2": 2])
        let res1 = model.renameKey(id(model, "a_2"), to: "fresh")
        #expect(res1 == "fresh")
        let res2 = model.renameKey(id(model, "fresh"), to: "fresh")
        #expect(res2 == "fresh")
    }

    @Test func renameKeyOnArrayItemIsIgnored() {
        var model = JSONEditorModel(["x", "y"])
        let first = model.root.children?[0].id ?? -1
        let res3 = model.renameKey(first, to: "k")
        #expect(res3 == "k")
        #expect(model.value == ["x", "y"])
    }

    @Test func setScalars() {
        var model = JSONEditorModel(Self.sample)
        model.setString(id(model, "a"), to: "hello")
        model.setNumber(id(model, "b"), text: "41.5")
        #expect(model.value["a"] == "hello")
        #expect(model.value["b"] == 41.5)
        model.setBool(id(model, "b"), to: true)
        #expect(model.value["b"] == true)
    }

    @Test func partialNumberTextIsKeptAndExportsZero() throws {
        var model = JSONEditorModel(["n": 1])
        let nid = id(model, "n")
        model.setNumber(nid, text: "1.")
        #expect(try #require(model.node(nid)).content == .number("1."))
        #expect(model.value["n"] == 1) // Double("1.") parses in Swift
        model.setNumber(nid, text: "abc")
        #expect(try !#require(model.node(nid)).isValidNumber)
        #expect(model.value["n"] == 0)
    }

    @Test func addMemberPicksFreshKeys() throws {
        var model = JSONEditorModel(["key": 1])
        let raw4 = model.addMember(to: model.root.id)
        let first = try #require(raw4)
        let raw5 = model.addMember(to: model.root.id)
        let second = try #require(raw5)
        #expect(model.node(first)?.key == "key_2")
        #expect(model.node(second)?.key == "key_3")
        #expect(model.value["key_2"] == "")
        let res6 = model.addMember(to: first)
        #expect(res6 == nil)
    }

    @Test func addItemAppends() throws {
        var model = JSONEditorModel(["l": [1]])
        let list = id(model, "l")
        let raw7 = model.addItem(to: list)
        let item = try #require(raw7)
        #expect(model.node(item) != nil)
        #expect(model.value["l"] == [1, ""])
        let res8 = model.addItem(to: model.root.id)
        #expect(res8 == nil)
    }

    @Test func addedIdsNeverCollide() {
        var model = JSONEditorModel(Self.sample)
        _ = model.addMember(to: model.root.id)
        _ = model.addItem(to: id(model, "d"))
        func ids(_ node: JSONEditorNode) -> [Int] {
            [node.id] + (node.children ?? []).flatMap(ids)
        }
        let all = ids(model.root)
        #expect(Set(all).count == all.count)
    }

    @Test func removeDeletesNestedNode() throws {
        var model = JSONEditorModel(Self.sample)
        let inner = try #require(model.node(id(model, "c"))?.children?.first?.id)
        let res9 = model.remove(inner)
        #expect(res9)
        #expect(model.value["c"] == [:])
        let res10 = model.remove(9999)
        #expect(!res10)
    }

    @Test func moveWithinArrayAndClamps() throws {
        var model = JSONEditorModel(["l": ["a", "b", "c"]])
        let items = try #require(model.node(id(model, "l"))?.children)
        let res11 = model.move(items[2].id, by: -1)
        #expect(res11)
        #expect(model.value["l"] == ["a", "c", "b"])
        #expect(model.canMove(items[0].id, by: 1))
        #expect(!model.canMove(items[0].id, by: -1))
        let res12 = model.move(items[0].id, by: -1)
        #expect(!res12)
        let res13 = model.move(items[1].id, by: 2)
        #expect(!res13)
    }

    @Test func moveObjectMemberChangesSessionOrderOnly() {
        var model = JSONEditorModel(["a": 1, "b": 2])
        let res14 = model.move(id(model, "b"), by: -1)
        #expect(res14)
        #expect(model.root.children?.map(\.key) == ["b", "a"])
        #expect(model.value == ["a": 1, "b": 2])
    }

    // MARK: Type conversions

    @Test func stringToNumber() {
        var model = JSONEditorModel(["a": "60", "b": " 2.5 ", "c": "nope"])
        for key in ["a", "b", "c"] {
            model.changeType(id(model, key), to: .number)
        }
        #expect(model.value == ["a": 60, "b": 2.5, "c": 0])
    }

    @Test func stringToBoolean() {
        var model = JSONEditorModel(["a": "true", "b": "No", "c": "ON"])
        for key in ["a", "b", "c"] {
            model.changeType(id(model, key), to: .boolean)
        }
        #expect(model.value == ["a": true, "b": false, "c": true])
    }

    @Test func booleanToString() {
        var model = JSONEditorModel(["t": true, "f": false])
        model.changeType(id(model, "t"), to: .string)
        model.changeType(id(model, "f"), to: .string)
        #expect(model.value == ["t": "true", "f": "false"])
    }

    @Test func numberConversions() {
        var model = JSONEditorModel(["n": 60, "z": 0, "m": 60])
        model.changeType(id(model, "n"), to: .string)
        model.changeType(id(model, "z"), to: .boolean)
        model.changeType(id(model, "m"), to: .array)
        #expect(model.value == ["n": "60", "z": false, "m": [60]])
    }

    @Test func nullConversions() {
        var model = JSONEditorModel(["a": nil, "b": nil, "c": nil, "d": nil])
        model.changeType(id(model, "a"), to: .string)
        model.changeType(id(model, "b"), to: .number)
        model.changeType(id(model, "c"), to: .object)
        model.changeType(id(model, "d"), to: .boolean)
        #expect(model.value == ["a": "", "b": 0, "c": [:], "d": false])
    }

    @Test func objectToArrayOfValuesAndBack() {
        var model = JSONEditorModel(["o": ["x": 1, "y": "two"]])
        let oid = id(model, "o")
        model.changeType(oid, to: .array)
        #expect(model.value["o"] == [1, "two"])
        model.changeType(oid, to: .object)
        #expect(model.value["o"] == ["item_0": 1, "item_1": "two"])
    }

    @Test func stringParsesIntoContainersWhenItIsJSON() {
        var model = JSONEditorModel(["o": "{\"k\": [1]}", "a": "[1, 2]", "s": "plain", "e": ""])
        model.changeType(id(model, "o"), to: .object)
        model.changeType(id(model, "a"), to: .array)
        model.changeType(id(model, "s"), to: .array)
        model.changeType(id(model, "e"), to: .object)
        #expect(model.value == ["o": ["k": [1]], "a": [1, 2], "s": ["plain"], "e": [:]])
    }

    @Test func containersToScalars() {
        var model = JSONEditorModel(["o": ["x": 1], "a": [1, 2], "e": []])
        model.changeType(id(model, "o"), to: .string)
        model.changeType(id(model, "a"), to: .number)
        model.changeType(id(model, "e"), to: .boolean)
        #expect(model.value == ["o": "{\"x\":1}", "a": 2, "e": false])
    }

    @Test func conversionsKeepIdsUniqueAndSameTypeIsNoOp() {
        var model = JSONEditorModel(["s": "[1, [2]]", "n": 1])
        model.changeType(id(model, "s"), to: .array)
        model.changeType(id(model, "n"), to: .array)
        func ids(_ node: JSONEditorNode) -> [Int] {
            [node.id] + (node.children ?? []).flatMap(ids)
        }
        let all = ids(model.root)
        #expect(Set(all).count == all.count)
        let before = model
        model.changeType(id(model, "n"), to: .array)
        #expect(model == before)
    }

    @Test func unknownStructureSurvivesUnrelatedEdits() {
        let original: JSONValue = ["deep": ["a": [["b": [nil, true, 1.5, "s"]]]], "k": "v"]
        var model = JSONEditorModel(original)
        model.setString(id(model, "k"), to: "w")
        #expect(model.value == ["deep": original["deep"] ?? .null, "k": "w"])
    }

    // MARK: Raw JSON

    @Test func rawApplyOnlyWhenValid() throws {
        let valid = try JSONTextParser.parse("{\"a\": [1, 2]}").get()
        #expect(JSONEditorModel(valid).value == ["a": [1, 2]])
        if case let .failure(error) = JSONTextParser.parse("{\"a\": [1, 2}") {
            #expect(error.line == 1)
            #expect(error.column == 12)
        } else {
            Issue.record("expected failure")
        }
    }

    @Test func prettyJSONMatchesPrettyPrinter() {
        let model = JSONEditorModel(Self.sample)
        #expect(model.prettyJSON == JSONPretty.string(Self.sample))
    }
}
