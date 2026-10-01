// EditorDocument+Inspector — the inspector's edits, each one undoable edit through `update(_:_:)` so typing in one
// field coalesces (ADR 0027 §2, DESIGN §5, §8). Built only on the document's public editing API.

import FlowEngine
import Foundation

extension EditorDocument {
    /// The action with `id` in the open Flow.
    func action(id: ActionID) -> Action? {
        flow.actions.first { $0.id == id }
    }

    /// Applies config `edits` (`nil` removes a key) to the action `id`; edits with the same `field` coalesce.
    func setConfig(_ id: ActionID, field: String, _ edits: [String: JSONValue?]) {
        update(.field(id, field)) { flow in
            guard let index = flow.actions.firstIndex(where: { $0.id == id }) else { return }
            InspectorFieldCoding.apply(edits, to: &flow.actions[index].config)
        }
    }

    /// Sets one config key (`nil` removes it).
    func setConfig(_ id: ActionID, key: String, _ value: JSONValue?) {
        setConfig(id, field: key, [key: value])
    }

    /// Renames the action's display name; the slug follows while it was never edited by hand (DESIGN §8).
    func setName(_ id: ActionID, to name: String) {
        guard let action = action(id: id) else { return }
        rename(action.slug, to: name)
    }

    /// Renames the action's slug, rewriting every reference, edge and the return marker (D-12), and keeps it
    /// selected. Returns `false` when `new` is taken.
    @discardableResult
    func renameSlug(_ id: ActionID, to new: Slug) -> Bool {
        guard let action = action(id: id) else { return false }
        guard action.slug != new else { return true }
        guard !flow.actions.contains(where: { $0.slug == new }) else { return false }
        let wasSelected = selection.contains(action.slug)
        endCoalescing()
        commit(flow.renamingAction(action.slug, to: new))
        endCoalescing()
        if wasSelected {
            setSelection(selection.union([new]))
        }
        return true
    }

    /// Enables or disables one action.
    func setActionEnabled(_ id: ActionID, _ enabled: Bool) {
        guard let action = action(id: id) else { return }
        setEnabled(enabled, for: [action.slug])
    }

    /// The Flow's description (Flow settings); coalesces while typing.
    func setFlowDescription(_ text: String) {
        update(EditorToken.flowDescription) { $0.description = text }
    }
}

/// Coalescing tokens for inspector-only edits.
enum EditorToken {
    static let flowDescription = EditToken("flow-description")
}
