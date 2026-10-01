// InspectorSlot — the inspector's place in the shell (DESIGN §8). The inspector itself is `InspectorView`
// (Inspector/, task 6.7); the slot keeps the shell's call site unchanged and finds the `AppModel` through the
// document's command handler until the shell passes it explicitly.

import FlowEngine
import SwiftUI

struct InspectorSlot: View {
    @Bindable var document: EditorDocument
    var model: AppModel?

    var body: some View {
        InspectorView(document: document, model: model ?? document.commands as? AppModel)
    }
}

#Preview("Inspector — one action") {
    InspectorSlot(document: ShellPreview.document(selecting: ["check"]))
        .frame(width: PaneLayout.inspectorDefault, height: DesignTokens.Metrics.minimumWindow.height)
}

#Preview("Inspector — multi-select") {
    InspectorSlot(document: ShellPreview.document(selecting: ["lamp", "notify"]))
        .frame(width: PaneLayout.inspectorDefault, height: DesignTokens.Metrics.minimumWindow.height)
}
