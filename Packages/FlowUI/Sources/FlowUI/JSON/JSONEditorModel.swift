// JSONEditorModel — UIKit-free ordered editing model for the structured JSON editor (#18).
//
// JSONValue objects are unordered, so the editor works on an ordered node tree with stable ids. Converting back to
// JSONValue (`value`) drops the session order of object members and resolves duplicate keys by suffixing later ones.

import FlowEngine
import Foundation

public enum JSONEditorType: String, Sendable, CaseIterable, Hashable {
    case string, number, boolean, null, object, array
}

public struct JSONEditorNode: Identifiable, Sendable, Equatable {
    public enum Content: Sendable, Equatable {
        case string(String)
        /// Kept as text so intermediate input such as `1.` survives editing.
        case number(String)
        case bool(Bool)
        case null
        case object([JSONEditorNode])
        case array([JSONEditorNode])
    }

    public let id: Int
    /// Member key when the parent is an object; unused otherwise.
    public var key: String
    public var content: Content

    public var type: JSONEditorType {
        switch content {
        case .string: .string
        case .number: .number
        case .bool: .boolean
        case .null: .null
        case .object: .object
        case .array: .array
        }
    }

    public var children: [JSONEditorNode]? {
        switch content {
        case let .object(nodes), let .array(nodes): nodes
        default: nil
        }
    }

    public var isValidNumber: Bool {
        guard case let .number(text) = content else { return true }
        return Double(text.trimmingCharacters(in: .whitespaces))?.isFinite == true
    }
}

public struct JSONEditorPosition: Sendable, Equatable {
    public let parentID: Int
    public let index: Int
    public let count: Int
    public let parentIsArray: Bool
}

public struct JSONEditorRow: Identifiable, Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case node(id: Int)
        /// "+ Add key" / "+ Add item" for the container with this id.
        case add(containerID: Int, isArray: Bool)
    }

    public let kind: Kind
    public let depth: Int

    public var id: String {
        switch kind {
        case let .node(id): "n\(id)"
        case let .add(containerID, _): "a\(containerID)"
        }
    }
}

public struct JSONEditorModel: Sendable, Equatable {
    public private(set) var root: JSONEditorNode
    private var nextID: Int

    public init(_ value: JSONValue = .object([:])) {
        var counter = 0
        root = Self.makeNode(from: value, key: "", counter: &counter)
        nextID = counter
    }

    private static func makeNode(from value: JSONValue, key: String, counter: inout Int) -> JSONEditorNode {
        let id = counter
        counter += 1
        let content: JSONEditorNode.Content = switch value {
        case let .string(text): .string(text)
        case .number: .number(value.description)
        case let .bool(flag): .bool(flag)
        case .null: .null
        case let .object(members):
            .object(members.keys.sorted().map { makeNode(from: members[$0] ?? .null, key: $0, counter: &counter) })
        case let .array(elements):
            .array(elements.map { makeNode(from: $0, key: "", counter: &counter) })
        }
        return JSONEditorNode(id: id, key: key, content: content)
    }

    // MARK: Export

    public var value: JSONValue {
        Self.export(root)
    }

    public var prettyJSON: String {
        JSONPretty.string(value)
    }

    private static func export(_ node: JSONEditorNode) -> JSONValue {
        switch node.content {
        case let .string(text): .string(text)
        case let .number(text): .number(Double(text.trimmingCharacters(in: .whitespaces))
                .flatMap { $0.isFinite ? $0 : nil } ?? 0)
        case let .bool(flag): .bool(flag)
        case .null: .null
        case let .array(children): .array(children.map(export))
        case let .object(children):
            .object(Dictionary(uniqueKeysWithValues: zip(uniqueKeys(children), children.map(export))))
        }
    }

    /// Keys of `children` with later duplicates suffixed `_2`, `_3`, … so they cannot collide.
    static func uniqueKeys(_ children: [JSONEditorNode]) -> [String] {
        var taken = Set<String>()
        var result: [String] = []
        for child in children {
            var candidate = child.key
            var suffix = 2
            while taken.contains(candidate) {
                candidate = "\(child.key)_\(suffix)"
                suffix += 1
            }
            taken.insert(candidate)
            result.append(candidate)
        }
        return result
    }

    // MARK: Queries

    public func node(_ id: Int) -> JSONEditorNode? {
        Self.find(id, in: root)
    }

    private static func find(_ id: Int, in node: JSONEditorNode) -> JSONEditorNode? {
        if node.id == id {
            return node
        }
        return node.children?.lazy.compactMap { find(id, in: $0) }.first
    }

    /// Ids of object members whose key is shared with an earlier sibling.
    public var duplicateKeyIDs: Set<Int> {
        var result = Set<Int>()
        func walk(_ node: JSONEditorNode) {
            if case let .object(children) = node.content {
                var seen = Set<String>()
                for child in children where !seen.insert(child.key).inserted {
                    result.insert(child.id)
                }
            }
            node.children?.forEach(walk)
        }
        walk(root)
        return result
    }

    /// The parent's id and the node's index among its siblings.
    public func position(of id: Int) -> JSONEditorPosition? {
        func walk(_ node: JSONEditorNode) -> JSONEditorPosition? {
            guard let children = node.children else { return nil }
            if let index = children.firstIndex(where: { $0.id == id }) {
                return JSONEditorPosition(
                    parentID: node.id, index: index, count: children.count, parentIsArray: node.type == .array
                )
            }
            return children.lazy.compactMap(walk).first
        }
        return walk(root)
    }

    public func canMove(_ id: Int, by offset: Int) -> Bool {
        guard let position = position(of: id) else { return false }
        return (0 ..< position.count).contains(position.index + offset)
    }

    /// Flat rows for a lazy list: each node, its children indented, and an add row at the end of every container.
    /// A container root shows its children at depth 0; a scalar root shows itself.
    public var rows: [JSONEditorRow] {
        var result: [JSONEditorRow] = []
        func walk(_ node: JSONEditorNode, depth: Int) {
            result.append(JSONEditorRow(kind: .node(id: node.id), depth: depth))
            if let children = node.children {
                for child in children {
                    walk(child, depth: depth + 1)
                }
                result.append(JSONEditorRow(
                    kind: .add(containerID: node.id, isArray: node.type == .array),
                    depth: depth + 1
                ))
            }
        }
        if let children = root.children {
            for child in children {
                walk(child, depth: 0)
            }
            result.append(JSONEditorRow(kind: .add(containerID: root.id, isArray: root.type == .array), depth: 0))
        } else {
            walk(root, depth: 0)
        }
        return result
    }

    // MARK: Mutations

    @discardableResult
    private mutating func update(_ id: Int, _ change: (inout JSONEditorNode) -> Void) -> Bool {
        func walk(_ node: inout JSONEditorNode) -> Bool {
            if node.id == id {
                change(&node)
                return true
            }
            switch node.content {
            case var .object(children):
                for index in children.indices where walk(&children[index]) {
                    node.content = .object(children)
                    return true
                }
            case var .array(children):
                for index in children.indices where walk(&children[index]) {
                    node.content = .array(children)
                    return true
                }
            default: break
            }
            return false
        }
        return walk(&root)
    }

    /// Sets a member key as typed. Duplicates are allowed while editing (flagged by `duplicateKeyIDs`).
    public mutating func setKey(_ id: Int, to key: String) {
        update(id) { $0.key = key }
    }

    /// Renames a member; when a sibling already uses `key`, the name gets the next free `_2`, `_3`, … suffix.
    /// Returns the key actually applied.
    @discardableResult
    public mutating func renameKey(_ id: Int, to key: String) -> String {
        guard let position = position(of: id), !position.parentIsArray,
              let parent = node(position.parentID), let siblings = parent.children else { return key }
        let taken = Set(siblings.filter { $0.id != id }.map(\.key))
        var candidate = key
        var suffix = 2
        while taken.contains(candidate) {
            candidate = "\(key)_\(suffix)"
            suffix += 1
        }
        setKey(id, to: candidate)
        return candidate
    }

    /// Resolves every duplicate key left by `setKey` (call on commit).
    public mutating func normalizeKeys() {
        func walk(_ node: inout JSONEditorNode) {
            switch node.content {
            case var .object(children):
                let unique = Self.uniqueKeys(children)
                for index in children.indices {
                    children[index].key = unique[index]
                    walk(&children[index])
                }
                node.content = .object(children)
            case var .array(children):
                for index in children.indices {
                    walk(&children[index])
                }
                node.content = .array(children)
            default: break
            }
        }
        walk(&root)
    }

    public mutating func setString(_ id: Int, to text: String) {
        update(id) { $0.content = .string(text) }
    }

    public mutating func setNumber(_ id: Int, text: String) {
        update(id) { $0.content = .number(text) }
    }

    public mutating func setBool(_ id: Int, to flag: Bool) {
        update(id) { $0.content = .bool(flag) }
    }

    /// Adds a string member with a fresh key; returns the new node id (nil when `containerID` is not an object).
    @discardableResult
    public mutating func addMember(to containerID: Int, key: String = "key") -> Int? {
        guard let container = node(containerID), case let .object(children) = container.content else { return nil }
        let taken = Set(children.map(\.key))
        var candidate = key
        var suffix = 2
        while taken.contains(candidate) {
            candidate = "\(key)_\(suffix)"
            suffix += 1
        }
        let fresh = JSONEditorNode(id: nextID, key: candidate, content: .string(""))
        nextID += 1
        update(containerID) { $0.content = .object(children + [fresh]) }
        return fresh.id
    }

    /// Appends an empty-string item; returns the new node id (nil when `containerID` is not an array).
    @discardableResult
    public mutating func addItem(to containerID: Int) -> Int? {
        guard let container = node(containerID), case let .array(children) = container.content else { return nil }
        let fresh = JSONEditorNode(id: nextID, key: "", content: .string(""))
        nextID += 1
        update(containerID) { $0.content = .array(children + [fresh]) }
        return fresh.id
    }

    @discardableResult
    public mutating func remove(_ id: Int) -> Bool {
        guard let position = position(of: id) else { return false }
        return update(position.parentID) { parent in
            switch parent.content {
            case var .object(children):
                children.remove(at: position.index)
                parent.content = .object(children)
            case var .array(children):
                children.remove(at: position.index)
                parent.content = .array(children)
            default: break
            }
        }
    }

    /// Moves a node among its siblings by `offset` (clamped out-of-range moves are refused). For object members
    /// this changes session order only.
    @discardableResult
    public mutating func move(_ id: Int, by offset: Int) -> Bool {
        guard canMove(id, by: offset), let position = position(of: id) else { return false }
        let target = position.index + offset
        return update(position.parentID) { parent in
            switch parent.content {
            case var .object(children):
                children.insert(children.remove(at: position.index), at: target)
                parent.content = .object(children)
            case var .array(children):
                children.insert(children.remove(at: position.index), at: target)
                parent.content = .array(children)
            default: break
            }
        }
    }

    /// Changes a node's type with best-effort conversion of its current content.
    public mutating func changeType(_ id: Int, to type: JSONEditorType) {
        guard let current = node(id), current.type != type else { return }
        let converted = convert(current, to: type)
        update(id) { $0.content = converted }
    }

    private mutating func freshNode(_ key: String, _ content: JSONEditorNode.Content) -> JSONEditorNode {
        defer { nextID += 1 }
        return JSONEditorNode(id: nextID, key: key, content: content)
    }

    private mutating func convert(_ node: JSONEditorNode, to type: JSONEditorType) -> JSONEditorNode.Content {
        switch (node.content, type) {
        case let (.string(text), _): fromString(text, to: type)
        case let (.number(text), _): fromNumber(text, to: type, node: node)
        case let (.bool(flag), _): fromBool(flag, to: type, node: node)
        case (.null, _): empty(type)
        case let (.object(children), _): fromContainer(children, isArray: false, to: type)
        case let (.array(children), _): fromContainer(children, isArray: true, to: type)
        }
    }

    private func empty(_ type: JSONEditorType) -> JSONEditorNode.Content {
        switch type {
        case .string: .string("")
        case .number: .number("0")
        case .boolean: .bool(false)
        case .null: .null
        case .object: .object([])
        case .array: .array([])
        }
    }

    private mutating func fromString(_ text: String, to type: JSONEditorType) -> JSONEditorNode.Content {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch type {
        case .string: return .string(text)
        case .number:
            if let number = Double(trimmed), number.isFinite {
                return .number(trimmed)
            }
            return .number("0")
        case .boolean: return .bool(["true", "yes", "on", "1"].contains(trimmed.lowercased()))
        case .null: return .null
        case .object:
            if case let .success(parsed) = JSONTextParser.parse(trimmed), case .object = parsed {
                return Self(parsed).root.content.reidentified(&nextID)
            }
            return .object([])
        case .array:
            if case let .success(parsed) = JSONTextParser.parse(trimmed), case .array = parsed {
                return Self(parsed).root.content.reidentified(&nextID)
            }
            return trimmed.isEmpty ? .array([]) : .array([freshNode("", .string(text))])
        }
    }

    private mutating func fromNumber(
        _ text: String,
        to type: JSONEditorType,
        node: JSONEditorNode
    ) -> JSONEditorNode.Content {
        let number = Double(text.trimmingCharacters(in: .whitespaces)) ?? 0
        switch type {
        case .string: return .string(JSONValue.number(number).description)
        case .number: return node.content
        case .boolean: return .bool(number != 0)
        case .null: return .null
        case .object: return .object([])
        case .array: return .array([freshNode("", .number(text))])
        }
    }

    private mutating func fromBool(_ flag: Bool, to type: JSONEditorType, node: JSONEditorNode) -> JSONEditorNode
        .Content
    {
        switch type {
        case .string: .string(flag ? "true" : "false")
        case .number: .number(flag ? "1" : "0")
        case .boolean: node.content
        case .null: .null
        case .object: .object([])
        case .array: .array([freshNode("", .bool(flag))])
        }
    }

    private mutating func fromContainer(
        _ children: [JSONEditorNode],
        isArray: Bool,
        to type: JSONEditorType
    ) -> JSONEditorNode.Content {
        let value = Self.export(JSONEditorNode(
            id: -1,
            key: "",
            content: isArray ? .array(children) : .object(children)
        ))
        switch type {
        case .string: return .string(value.description)
        case .number: return .number(String(children.count))
        case .boolean: return .bool(!children.isEmpty)
        case .null: return .null
        case .object:
            // array -> object: items keyed item_0, item_1, …
            return .object(children.enumerated().map { offset, child in
                JSONEditorNode(id: child.id, key: "item_\(offset)", content: child.content)
            })
        case .array:
            // object -> array of the values, in editor order
            return .array(children.map { JSONEditorNode(id: $0.id, key: "", content: $0.content) })
        }
    }
}

private extension JSONEditorNode.Content {
    /// Rebuilds child ids from `counter` so nodes parsed in a scratch model cannot collide with this one.
    func reidentified(_ counter: inout Int) -> JSONEditorNode.Content {
        func redo(_ node: JSONEditorNode) -> JSONEditorNode {
            let id = counter
            counter += 1
            return JSONEditorNode(id: id, key: node.key, content: node.content.reidentified(&counter))
        }
        switch self {
        case let .object(children): return .object(children.map(redo))
        case let .array(children): return .array(children.map(redo))
        default: return self
        }
    }
}
