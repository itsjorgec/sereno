// DrawerSlot — the runs & events drawer's place (DESIGN §9, #21; ⌘3, the Runs sidebar row opens it in
// all-Flows mode per D-26). Shown only in the Flows section (`AppModel.showsDrawer`, D-76). The drawer itself is
// `RunsDrawerView` (task 6.8).

import SwiftUI

struct DrawerSlot: View {
    let model: AppModel

    var body: some View {
        RunsDrawerView(model: model)
    }
}

#Preview("Drawer") {
    DrawerSlot(model: ShellPreview.model())
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: PaneLayout.drawerDefault)
}
