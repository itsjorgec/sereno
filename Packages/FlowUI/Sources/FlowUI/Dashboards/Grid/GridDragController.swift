// GridDragController — the one live drag of the dashboard grid (D-64). The grip and the corner handle report the
// pointer here; the grid draws the session (dragged panel under the pointer, ghost at the landing cell, the other
// panels at their float-up preview). The cells read nothing from it, so a drag re-lays out frames only and never
// re-renders a card's body. The grid hands it the current panels and callbacks on every render (`sync`), so the
// grip views, which are built once per cell, never act on a stale layout.

import FlowEngine
import Foundation
import Observation

@MainActor
@Observable
final class GridDragController {
    /// The drag in progress, or `nil`.
    private(set) var session: GridDragSession?

    @ObservationIgnored private(set) var panels: [Panel] = []
    @ObservationIgnored private(set) var geometry = GridGeometry(width: 0, columns: GridLayout.Config.defaultColumns)
    @ObservationIgnored private var onCommit: (GridCommit) -> Void = { _ in }
    @ObservationIgnored private var onBegin: (Panel.ID) -> Void = { _ in }

    /// Refreshes the inputs a drag reads; called by the grid as it renders. Writes only unobserved state.
    func sync(
        panels: [Panel],
        geometry: GridGeometry,
        onBegin: @escaping (Panel.ID) -> Void,
        onCommit: @escaping (GridCommit) -> Void
    ) {
        self.panels = panels
        self.geometry = geometry
        self.onBegin = onBegin
        self.onCommit = onCommit
    }

    /// A pointer event of a drag on `id`; the first one starts the session (and selects the panel).
    func drag(_ id: Panel.ID, kind: GridDragSession.Kind, translation: CGSize) {
        var current = session
        if current?.id != id || current?.kind != kind {
            current = GridDragSession(id: id, kind: kind, panels: panels)
            if current != nil {
                onBegin(id)
            }
        }
        guard var current else { return }
        current.update(translation: translation, panels: panels, geometry: geometry)
        session = current
    }

    /// The drop: commits once (one undo entry) when the panel lands somewhere new.
    func end() {
        let commit = session?.commit
        session = nil
        if let commit {
            onCommit(commit)
        }
    }

    /// Abandons the drag without writing (the view disappeared, Edit layout turned off).
    func cancel() {
        session = nil
    }
}
