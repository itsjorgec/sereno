// InspectorViewState — what the inspector remembers for the open Flow and nothing saves (D-138): the HTTP tab each
// node shows, the key/value rows of each section (with the rows kept unticked, which never reach `config`) and
// which sections show Raw JSON. `InspectorView` holds one per open Flow and starts a fresh one when the Flow changes.

import FlowEngine
import Observation

@MainActor @Observable
final class InspectorViewState {
    private var tabs: [ActionID: HTTPTab] = [:]
    private var rows: [String: KeyValueRows] = [:]
    private var raw: Set<String> = []

    func tab(for id: ActionID) -> HTTPTab {
        tabs[id] ?? .params
    }

    func setTab(_ tab: HTTPTab, for id: ActionID) {
        tabs[id] = tab
    }

    static func key(_ id: ActionID, _ field: String) -> String {
        "\(id.uuid.uuidString)|\(field)"
    }

    /// The rows of the section `field` of `id`, following what is stored now.
    func rows(for id: ActionID, field: String, stored: JSONValue?) -> KeyValueRows {
        var current = rows[Self.key(id, field)] ?? KeyValueRows(stored)
        current.follow(stored)
        return current
    }

    func setRows(_ value: KeyValueRows, for id: ActionID, field: String) {
        rows[Self.key(id, field)] = value
    }

    func isRaw(_ id: ActionID, field: String) -> Bool {
        raw.contains(Self.key(id, field))
    }

    func setRaw(_ isRaw: Bool, for id: ActionID, field: String) {
        if isRaw {
            raw.insert(Self.key(id, field))
        } else {
            raw.remove(Self.key(id, field))
        }
    }

    /// Applies `mutate` to the rows of `field` and writes what reaches `config` (ticked rows with a key) as one
    /// coalescing edit, only when that changed; an empty object removes the key. Returns the rows after the edit.
    @discardableResult
    func edit(
        _ id: ActionID, field: String, in document: EditorDocument, _ mutate: (inout KeyValueRows) -> Void
    ) -> KeyValueRows {
        let stored = document.action(id: id)?.config[field]
        var next = rows(for: id, field: field, stored: stored)
        mutate(&next)
        setRows(next, for: id, field: field)
        let object = next.object
        if object != (stored ?? .object([:])) {
            // `JSONValue` is `ExpressibleByNilLiteral` (`.null`): say `.none` to remove the key.
            let value: JSONValue? = object == .object([:]) ? JSONValue?.none : object
            document.setConfig(id, field: field, [field: value])
        }
        return next
    }
}
