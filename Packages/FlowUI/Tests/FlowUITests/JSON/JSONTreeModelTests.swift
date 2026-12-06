// Flattening, collapse state, search and truncation for JSONTreeModel.

import FlowEngine
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("JSONTreeModel")
@MainActor
struct JSONTreeModelTests {
    static let sample: JSONValue = [
        "name": "lamp",
        "level": 62,
        "on": true,
        "gone": nil,
        "tags": ["hue", "kitchen"],
        "meta": ["room": "Living Room", "key with space": 1],
    ]

    @Test func flattensInSortedOrderWithPathsAndDepth() {
        let rows = JSONTreeFlattener.flatten(Self.sample)
        #expect(rows.map(\.path) == [
            "gone", "level", "meta", "meta[\"key with space\"]", "meta.room", "name", "on", "tags", "tags[0]",
            "tags[1]",
        ])
        #expect(rows.first { $0.path == "tags[1]" }?.depth == 1)
        #expect(rows.first { $0.path == "tags" }?.valueSummary == "[2]")
        #expect(rows.first { $0.path == "meta" }?.valueSummary == "{2}")
        #expect(rows.first { $0.path == "tags[0]" }?.key == "[0]")
    }

    @Test func typeBadgesAndSummaries() {
        let rows = JSONTreeFlattener.flatten(Self.sample)
        func row(_ path: String) -> JSONTreeRow? {
            rows.first { $0.path == path }
        }
        #expect(row("name")?.typeBadge == "str")
        #expect(row("name")?.valueSummary == "\"lamp\"")
        #expect(row("level")?.typeBadge == "num")
        #expect(row("on")?.typeBadge == "bool")
        #expect(row("gone")?.valueSummary == "null")
        #expect(row("meta")?.typeBadge == "obj")
        #expect(row("tags")?.typeBadge == "arr")
    }

    @Test func copyTextUnquotesStringsAndPrettyPrintsContainers() {
        let rows = JSONTreeFlattener.flatten(Self.sample)
        #expect(rows.first { $0.path == "name" }?.copyText == "lamp")
        #expect(rows.first { $0.path == "level" }?.copyText == "62")
        #expect(rows.first { $0.path == "tags" }?.copyText == "[\n  \"hue\",\n  \"kitchen\"\n]")
    }

    @Test func scalarRootIsASingleRow() {
        let rows = JSONTreeFlattener.flatten("hello")
        #expect(rows.count == 1)
        #expect(rows[0].key == nil)
        #expect(rows[0].path.isEmpty)
    }

    @Test func collapseHidesDescendantsOnly() {
        let rows = JSONTreeFlattener.flatten(Self.sample, collapsed: ["tags"])
        #expect(!rows.contains { $0.path.hasPrefix("tags[") })
        #expect(rows.first { $0.path == "tags" }?.isCollapsed == true)
        #expect(rows.contains { $0.path == "meta.room" })
    }

    @Test func toggleAndExpandCollapseAll() {
        let model = JSONTreeModel(value: Self.sample)
        let full = model.rows.count
        model.toggle("meta")
        #expect(model.rows.count == full - 2)
        model.toggle("meta")
        #expect(model.rows.count == full)
        model.collapseAll()
        #expect(model.rows.map(\.path) == ["gone", "level", "meta", "name", "on", "tags"])
        model.expandAll()
        #expect(model.rows.count == full)
        #expect(model.collapsedPaths.isEmpty)
    }

    @Test func nestedCollapseAllCollapsesEveryContainer() {
        let model = JSONTreeModel(value: ["a": ["b": ["c": 1]]])
        model.collapseAll()
        #expect(model.collapsedPaths == ["a", "a.b"])
        #expect(model.rows.map(\.path) == ["a"])
    }

    @Test func searchMatchesKeysAndValuesCaseInsensitively() {
        let byKey = JSONTreeFlattener.flatten(Self.sample, query: "ROOM")
        #expect(byKey.map(\.path) == ["meta", "meta.room"])
        let byValue = JSONTreeFlattener.flatten(Self.sample, query: "kitch")
        #expect(byValue.map(\.path) == ["tags", "tags[1]"])
    }

    @Test func searchKeepsAncestorsUnhighlightedAndMarksRanges() throws {
        let rows = JSONTreeFlattener.flatten(Self.sample, query: "room")
        #expect(rows[0].keyHighlights.isEmpty)
        let leaf = try #require(rows.last)
        #expect(leaf.keyHighlights == [0 ..< 4])
        #expect(leaf.valueHighlights == [8 ..< 12]) // "Living Room" with the opening quote at offset 0
    }

    @Test func searchIgnoresCollapseAndFindsMultipleHits() throws {
        let rows = JSONTreeFlattener.flatten(["a": ["aa": "aaa"]], collapsed: ["a"], query: "a")
        let leaf = try #require(rows.last)
        #expect(rows.count == 2)
        #expect(leaf.keyHighlights == [0 ..< 1, 1 ..< 2])
        #expect(leaf.valueHighlights == [1 ..< 2, 2 ..< 3, 3 ..< 4])
    }

    @Test func emptyQueryAndNoMatches() {
        #expect(JSONTreeFlattener.flatten(Self.sample, query: "   ").count == 10)
        #expect(JSONTreeFlattener.flatten(Self.sample, query: "zzz").isEmpty)
    }

    @Test func modelSearchFiltersAndClears() {
        let model = JSONTreeModel(value: Self.sample)
        model.setSearch("lamp")
        #expect(model.rows.map(\.path) == ["name"])
        model.setSearch("")
        #expect(model.rows.count == 10)
    }

    @Test func setValuePrunesStaleCollapseState() {
        let model = JSONTreeModel(value: Self.sample)
        model.toggle("tags")
        model.setValue(["other": 1])
        #expect(model.collapsedPaths.isEmpty)
        #expect(model.rows.map(\.path) == ["other"])
    }

    @Test func truncatedRootShowsMarkerRow() throws {
        let marker = PayloadTruncation.truncate(["big": .string(String(repeating: "x", count: 600))], limitBytes: 100)
        let model = JSONTreeModel(value: marker)
        #expect(model.isTruncated)
        let row = try #require(model.rows.first)
        #expect(row.kind == .truncated)
        #expect(model.rows.count == 1)
        #expect(row.valueSummary.hasPrefix("Payload truncated ("))
    }

    @Test func nestedTruncationMarkerIsNotExpandable() throws {
        let value: JSONValue = ["payload": ["$truncated": true, "bytes": 400_000], "ok": 1]
        let rows = JSONTreeFlattener.flatten(value)
        #expect(rows.map(\.path) == ["ok", "payload"])
        let marker = try #require(rows.last)
        #expect(marker.kind == .truncated)
        #expect(!marker.isContainer)
        #expect(JSONTreeModel(value: value).isTruncated)
    }

    @Test func untruncatedValueIsNotFlagged() {
        #expect(!JSONTreeModel(value: Self.sample).isTruncated)
    }

    @Test func prettyJSONIsCachedAndInvalidated() {
        let model = JSONTreeModel(value: ["a": 1])
        #expect(model.prettyJSON == "{\n  \"a\": 1\n}")
        model.setValue(["a": 2])
        #expect(model.prettyJSON == "{\n  \"a\": 2\n}")
    }

    @Test func fiveThousandRowsFlattenUnderFiftyMilliseconds() {
        let items: [JSONValue] = (0 ..< 1000).map { index in
            ["id": .number(Double(index)), "name": .string("item \(index)"), "ok": true, "tags": ["a", "b"]]
        }
        let value = JSONValue.array(items)
        // 1000 objects x (object row + 4 fields + 2 tag items) = 7000 rows; leave headroom in debug builds.
        let clock = ContinuousClock()
        var rows: [JSONTreeRow] = []
        let elapsed = clock.measure { rows = JSONTreeFlattener.flatten(value) }
        #expect(rows.count >= 5000)
        #expect(elapsed < PerfBudget.scaled(.milliseconds(50)), "flatten took \(elapsed)")
    }
}
