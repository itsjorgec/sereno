// DashboardGridHost — mounts `DashboardGridView` for the open dashboard (D-64): the panels, columns and mode come
// from `model.document`; the selection is the document's `selectedPanelID`; drops, resizes and keys call the
// document's mutations (each one undo entry) and ↩ / double-click open the panel editor through `model`. Each cell
// is a `PanelCardView` (D-65) reading `model.runner`; its menu edits through `model`, duplicates through the
// document and deletes through the grid's confirmation (the same one ⌫ asks). The card menus draw in the app menu
// host around the grid (`.appMenuHost()`, D-123), above its scroll view, and give the keyboard back to the grid.

import FlowEngine
import SwiftUI

struct DashboardGridHost: View {
    let model: DashboardModel

    var body: some View {
        if let document = model.document {
            DashboardGridView(
                panels: document.dashboard.panels,
                columns: document.columns,
                isEditingLayout: document.isEditingLayout,
                selection: Self.selection(document),
                onMove: { document.movePanel($0, to: $1) },
                onResize: { document.resizePanel($0, width: $1, height: $2) },
                onNudge: { document.nudge(dx: $0, dy: $1) },
                onGrow: { document.grow(dw: $0, dh: $1) },
                onOpen: { model.requestEdit($0) },
                onDelete: { document.deletePanel($0) },
                cell: { panel, context in
                    PanelCardView(
                        panel: panel,
                        runner: model.runner,
                        isEditingLayout: context.isEditingLayout,
                        isSelected: context.isSelected,
                        onEdit: { model.requestEdit(panel.id) },
                        onDuplicate: { model.duplicatePanel(panel.id) },
                        onDelete: context.requestDelete,
                        dragGrip: context.dragGrip
                    )
                }
            )
            .appMenuHost()
        }
    }

    /// The grid's selection, read from and written to the document.
    static func selection(_ document: DashboardDocument) -> Binding<Panel.ID?> {
        Binding(
            get: { document.selectedPanelID },
            set: { document.selectedPanelID = $0 }
        )
    }
}

#Preview("Dashboard grid host") {
    let model = DashboardModel(
        store: InMemoryDashboardStore(dashboards: [
            Dashboard(slug: Dashboard.homeSlug, name: Dashboard.homeName, panels: Dashboard.humidityPanels()),
        ]),
        autosaveDelay: nil
    )
    ControlPreviewPair {
        DashboardGridHost(model: model)
            .frame(height: DesignTokens.Metrics.minimumWindow.height / 2)
    }
    .task { await model.activate() }
}
