// DataSection — the main-area slot for the Data sidebar section (DESIGN §10): hosts the Data tab (task 6.11) over
// `AppModel.dataModel`, which the window keeps so the open table and its filters survive a section switch and Back /
// Forward (D-101); the model reloads from the store each time the section appears, and opens a table another section
// asked for.

import SwiftUI

struct DataSection: View {
    let model: AppModel

    var body: some View {
        DataView(model: model.dataModel, flows: model.currentFlows)
            .onAppear(perform: takeDataRequest)
            .onChange(of: model.pendingDataOpen) { takeDataRequest() }
    }

    /// Opens a table another section asked for ("View history in Data", D-85), once. The table and its filters are
    /// set in the same turn the request is taken, so no turn shows (or records, D-101) the previous table.
    private func takeDataRequest() {
        guard let request = model.pendingDataOpen else { return }
        let data = model.dataModel
        data.begin(request)
        model.pendingDataOpen = nil
        Task { await data.reloadPage() }
    }
}

#Preview("Data section") {
    DataSection(model: ShellPreview.model())
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: DesignTokens.Metrics.minimumWindow.height)
}
