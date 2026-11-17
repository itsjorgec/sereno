// KeyValueRows — the rows a key/value section edits (D-137 compact rows, D-138 grid with tick boxes) over one flat
// JSON object. Rows keep a stable id while their key is typed, so a rename never jumps. Only ticked rows with a key
// reach `config` (`object`); an unticked row lives only here, in the inspector's view state for the open Flow
// (`InspectorViewState`), and is never saved, exported or sent (D-138). UIKit-free.

import FlowEngine

public struct KeyValueRow: Sendable, Hashable, Identifiable {
    public var id: Int
    public var key: String
    public var value: JSONValue
    public var isEnabled: Bool

    public init(id: Int, key: String, value: JSONValue, isEnabled: Bool = true) {
        self.id = id
        self.key = key
        self.value = value
        self.isEnabled = isEnabled
    }

    /// The value as the row shows it: a string as is, anything else as JSON text.
    public var text: String {
        if case let .string(text) = value {
            return text
        }
        return value.description
    }
}

public struct KeyValueRows: Sendable, Hashable {
    public private(set) var rows: [KeyValueRow] = []
    private var nextID = 0

    /// The rows of `value` (keys sorted), all ticked.
    public init(_ value: JSONValue? = nil) {
        for (key, member) in (value?.objectValue ?? [:]).sorted(by: { $0.key < $1.key }) {
            append(KeyValueRow(id: 0, key: key, value: member))
        }
    }

    /// Whether `value` can be edited as rows: absent, null, or an object whose members are all plain values.
    /// Anything nested keeps the structured JSON editor.
    public static func isFlat(_ value: JSONValue?) -> Bool {
        switch value {
        case nil, .null?: true
        case let .object(members)?: members.values.allSatisfy { member in
                switch member {
                case .object, .array: false
                default: true
                }
            }
        default: false
        }
    }

    public var isEmpty: Bool {
        rows.isEmpty
    }

    public var untickedCount: Int {
        rows.filter { !$0.isEnabled }.count
    }

    /// What `config` stores: the ticked rows with a key; the first row of a repeated key wins.
    public var object: JSONValue {
        var members: [String: JSONValue] = [:]
        for row in rows where row.isEnabled && !row.key.isEmpty && members[row.key] == nil {
            members[row.key] = row.value
        }
        return .object(members)
    }

    /// Follows a stored object changed elsewhere (undo, Raw JSON, Auth, paste): ticked rows take the stored values
    /// in their order, stored keys not shown yet are added, ticked rows no longer stored go, and unticked rows and
    /// ticked rows still being typed (no key yet) stay.
    public mutating func follow(_ stored: JSONValue?) {
        let members = stored?.objectValue ?? [:]
        guard object != .object(members) else { return }
        var kept: [KeyValueRow] = []
        var shown: Set<String> = []
        for var row in rows {
            if !row.isEnabled || row.key.isEmpty {
                kept.append(row)
            } else if let value = members[row.key], !shown.contains(row.key) {
                row.value = value
                shown.insert(row.key)
                kept.append(row)
            }
        }
        rows = kept
        for (key, value) in members.sorted(by: { $0.key < $1.key }) where !shown.contains(key) {
            append(KeyValueRow(id: 0, key: key, value: value))
        }
    }

    /// Adds an empty ticked row and returns its id.
    @discardableResult
    public mutating func add(key: String = "", value: JSONValue = "") -> Int {
        append(KeyValueRow(id: 0, key: key, value: value))
        return nextID - 1
    }

    /// ↩ in a row's value (D-138): on the last row it starts a new empty row and returns its id, for the caller to
    /// focus its key (as typing in the ghost row does); on any other row it changes nothing and returns `nil`, so ↩
    /// keeps its meaning there.
    public mutating func returnInValue(of id: Int) -> Int? {
        guard rows.last?.id == id else { return nil }
        return add()
    }

    public mutating func remove(_ id: Int) {
        rows.removeAll { $0.id == id }
    }

    public mutating func removeAll() {
        rows = []
    }

    public mutating func setKey(_ id: Int, _ key: String) {
        update(id) { $0.key = key }
    }

    /// Sets the value from the row's text: a string stays a string; a number, `true`, `false` or `null` that
    /// replaced the same kind of value keeps its type.
    public mutating func setText(_ id: Int, _ text: String) {
        update(id) { row in
            row.value = Self.value(fromText: text, replacing: row.value)
        }
    }

    public mutating func setEnabled(_ id: Int, _ isEnabled: Bool) {
        update(id) { $0.isEnabled = isEnabled }
    }

    static func value(fromText text: String, replacing old: JSONValue) -> JSONValue {
        if case .string = old {
            return .string(text)
        }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch trimmed {
        case "true": return .bool(true)
        case "false": return .bool(false)
        case "null": return .null
        default: return Double(trimmed).map(JSONValue.number) ?? .string(text)
        }
    }

    private mutating func update(_ id: Int, _ change: (inout KeyValueRow) -> Void) {
        guard let index = rows.firstIndex(where: { $0.id == id }) else { return }
        change(&rows[index])
    }

    private mutating func append(_ row: KeyValueRow) {
        var row = row
        row.id = nextID
        nextID += 1
        rows.append(row)
    }
}
