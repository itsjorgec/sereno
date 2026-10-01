// EdgeInspector — what the inspector shows while an edge is selected (task 6.14e): "Edge <a> → <b>", the port
// it leaves from, and a Delete edge button (one undoable edit, like ⌫ on the canvas).

import FlowEngine
import SwiftUI

struct EdgeInspector: View {
    let document: EditorDocument
    let edge: FlowEngine.Edge

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text(CanvasSelectionRules.title(of: edge, in: document.flow))
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text("\(edge.from.rawValue).\(edge.port.rawValue) → \(edge.to.rawValue)")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            SecondaryButton("Delete edge", systemImage: "trash") { document.deleteEdge(edge) }
        }
        .padding(DesignTokens.Spacing.sp4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(CanvasSelectionRules.accessibilityLabel(of: edge, in: document.flow, selected: true))
    }
}

@MainActor
private func edgePreviewDocument() -> EditorDocument {
    let document = ShellPreview.document()
    document.setSelectedEdge(document.flow.edges.first)
    return document
}

#Preview("Inspector — edge") {
    InspectorView(document: edgePreviewDocument(), model: nil)
        .frame(width: PaneLayout.inspectorDefault, height: ShellMetrics.minimumWindow.height)
}
