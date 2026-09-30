// JSONTreeModel — UIKit-free flattening of a JSONValue into display rows with collapse state, search filtering and
// truncation markers. `JSONTreeFlattener` is the pure core; `JSONTreeModel` holds the view state.

import FlowEngine
import FlowStore
import Foundation
import Observation

public enum JSONTreeValueKind: Sendable, Hashable {
    case string, number, bool, null, object, array
    /// A payload the store replaced with the `$truncated` marker (PRD §9.1, 256 KB).
    case truncated
}

public struct JSONTreeRow: Identifiable, Sendable, Hashable {
    /// Template-notation path; empty for a scalar root.
    public let path: String
    public let depth: Int
    /// Display key (`name`, or `[0]` for array items); nil for a scalar root.
    public let key: String?
    public let value: JSONValue
    public let kind: JSONTreeValueKind
    public let childCount: Int
    public let isCollapsed: Bool
    /// Character offsets into `key` / `valueSummary` that match the active search.
    public let keyHighlights: [Range<Int>]
    public let valueHighlights: [Range<Int>]

    public var id: String {
        path
    }

    public var isContainer: Bool {
        kind == .object || kind == .array
    }

    public var typeBadge: String {
        switch kind {
        case .string: "str"
        case .number: "num"
        case .bool: "bool"
        case .null: "null"
        case .object: "obj"
        case .array: "arr"
        case .truncated: "cut"
        }
    }

    public var valueSummary: String {
        switch kind {
        case .object: "{\(childCount)}"
        case .array: "[\(childCount)]"
        case .truncated: JSONTreeFlattener.truncationSummary(value)
        case .string, .number, .bool, .null: value.description
        }
    }

    /// What clicking the value copies: strings unquoted, containers pretty-printed.
    public var copyText: String {
        switch value {
        case let .string(text): text
        case .object, .array: JSONPretty.string(value)
        case .null, .bool, .number: value.description
        }
    }
}

public enum JSONTreeFlattener {
    public static func isTruncationMarker(_ value: JSONValue) -> Bool {
        PayloadTruncation.isMarker(value)
    }

    public static func truncationSummary(_ value: JSONValue) -> String {
        guard let bytes = value["bytes"]?.intValue else { return "Payload truncated" }
        return "Payload truncated (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)))"
    }

    public static func kind(of value: JSONValue) -> JSONTreeValueKind {
        if isTruncationMarker(value) {
            return .truncated
        }
        return switch value {
        case .string: .string
        case .number: .number
        case .bool: .bool
        case .null: .null
        case .object: .object
        case .array: .array
        }
    }

    /// All container paths (for collapse-all).
    public static func containerPaths(_ value: JSONValue) -> Set<String> {
        var paths: Set<String> = []
        func walk(_ value: JSONValue, _ path: String) {
            switch value {
            case let .object(members) where !isTruncationMarker(value):
                paths.insert(path)
                for (key, member) in members {
                    walk(member, JSONPath.appending(key: key, to: path))
                }
            case let .array(elements):
                paths.insert(path)
                for (index, element) in elements.enumerated() {
                    walk(element, JSONPath.appending(index: index, to: path))
                }
            default: break
            }
        }
        walk(value, "")
        paths.remove("")
        return paths
    }

    public static func flatten(_ value: JSONValue, collapsed: Set<String> = [], query: String = "") -> [JSONTreeRow] {
        var builder = Builder(collapsed: collapsed, query: query.trimmingCharacters(in: .whitespaces).lowercased())
        builder.visitRoot(value)
        return builder.rows
    }

    /// Case-insensitive match ranges of `needle` (already lowercased) in `text`, as character offsets.
    static func ranges(of needle: String, in text: String) -> [Range<Int>] {
        guard !needle.isEmpty else { return [] }
        let hay = Array(text.lowercased())
        let pin = Array(needle)
        guard hay.count >= pin.count, hay.count == text.count else { return [] }
        var result: [Range<Int>] = []
        var index = 0
        while index + pin.count <= hay.count {
            if hay[index ..< index + pin.count].elementsEqual(pin) {
                result.append(index ..< index + pin.count)
                index += pin.count
            } else {
                index += 1
            }
        }
        return result
    }

    private struct Builder {
        let collapsed: Set<String>
        let query: String
        var rows: [JSONTreeRow] = []

        var isSearching: Bool {
            !query.isEmpty
        }

        init(collapsed: Set<String>, query: String) {
            self.collapsed = collapsed
            self.query = query
        }

        mutating func visitRoot(_ value: JSONValue) {
            switch JSONTreeFlattener.kind(of: value) {
            case .object, .array:
                visitChildren(of: value, path: "", depth: 0)
            case .string, .number, .bool, .null, .truncated:
                _ = visit(key: nil, value: value, path: "", depth: 0)
            }
        }

        mutating func visitChildren(of value: JSONValue, path: String, depth: Int) {
            switch value {
            case let .object(members):
                for key in members.keys.sorted() {
                    guard let member = members[key] else { continue }
                    _ = visit(key: key, value: member, path: JSONPath.appending(key: key, to: path), depth: depth)
                }
            case let .array(elements):
                for (index, element) in elements.enumerated() {
                    _ = visit(
                        key: "[\(index)]",
                        value: element,
                        path: JSONPath.appending(index: index, to: path),
                        depth: depth
                    )
                }
            case .null, .bool, .number, .string: break
            }
        }

        /// Appends the row for this node (and descendants); returns whether anything was emitted.
        mutating func visit(key: String?, value: JSONValue, path: String, depth: Int) -> Bool {
            let kind = JSONTreeFlattener.kind(of: value)
            let childCount = switch value {
            case let .object(members) where kind == .object: members.count
            case let .array(elements): elements.count
            default: 0
            }
            let isContainer = kind == .object || kind == .array
            let isCollapsed = isContainer && !isSearching && collapsed.contains(path)
            var row = JSONTreeRow(
                path: path, depth: depth, key: key, value: value, kind: kind,
                childCount: childCount, isCollapsed: isCollapsed, keyHighlights: [], valueHighlights: []
            )
            var selfMatch = true
            if isSearching {
                let keyHits = key.map { JSONTreeFlattener.ranges(of: query, in: $0) } ?? []
                let valueHits = isContainer ? [] : JSONTreeFlattener.ranges(of: query, in: row.valueSummary)
                selfMatch = !keyHits.isEmpty || !valueHits.isEmpty
                row = JSONTreeRow(
                    path: path, depth: depth, key: key, value: value, kind: kind,
                    childCount: childCount, isCollapsed: false, keyHighlights: keyHits, valueHighlights: valueHits
                )
            }
            let slot = rows.count
            if !isSearching || selfMatch {
                rows.append(row)
            }
            guard isContainer, !isCollapsed else { return selfMatch }
            let before = rows.count
            visitChildren(of: value, path: path, depth: depth + 1)
            let descendantMatched = rows.count > before
            if isSearching, !selfMatch, descendantMatched {
                rows.insert(row, at: slot)
            }
            return selfMatch || descendantMatched
        }
    }
}

public enum JSONViewerMode: String, Sendable, CaseIterable, Hashable {
    case tree = "Tree"
    case raw = "Raw"
}

@MainActor @Observable
public final class JSONTreeModel {
    public private(set) var value: JSONValue
    public private(set) var searchText: String = ""
    public private(set) var collapsedPaths: Set<String> = []
    public private(set) var rows: [JSONTreeRow]
    public var mode: JSONViewerMode = .tree

    @ObservationIgnored private var cachedPretty: String?

    public init(value: JSONValue = .null) {
        self.value = value
        rows = JSONTreeFlattener.flatten(value)
    }

    public var prettyJSON: String {
        if let cachedPretty {
            return cachedPretty
        }
        let text = JSONPretty.string(value)
        cachedPretty = text
        return text
    }

    /// True when the value, or any part of it, is a store truncation marker.
    public var isTruncated: Bool {
        rows.contains { $0.kind == .truncated } || JSONTreeFlattener.isTruncationMarker(value)
    }

    public var hasContainers: Bool {
        !JSONTreeFlattener.containerPaths(value).isEmpty
    }

    public func setValue(_ newValue: JSONValue) {
        guard newValue != value else { return }
        value = newValue
        cachedPretty = nil
        collapsedPaths.formIntersection(JSONTreeFlattener.containerPaths(newValue))
        rebuild()
    }

    public func setSearch(_ text: String) {
        guard text != searchText else { return }
        searchText = text
        rebuild()
    }

    public func toggle(_ path: String) {
        if collapsedPaths.contains(path) {
            collapsedPaths.remove(path)
        } else {
            collapsedPaths.insert(path)
        }
        rebuild()
    }

    public func collapseAll() {
        collapsedPaths = JSONTreeFlattener.containerPaths(value)
        rebuild()
    }

    public func expandAll() {
        collapsedPaths = []
        rebuild()
    }

    private func rebuild() {
        rows = JSONTreeFlattener.flatten(value, collapsed: collapsedPaths, query: searchText)
    }
}
