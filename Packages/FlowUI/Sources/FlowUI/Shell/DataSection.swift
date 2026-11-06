// DataSection — the main-area slot for the Data sidebar section (DESIGN §10): hosts the Data tab (task 6.11);
// the model reloads from the store each time the section appears, and opens a table another section asked for.

import SwiftUI

struct DataSection: View {
    let model: AppModel
    @State private var data: DataModel?

    var body: some View {
        Group {
            if let data {
                DataView(model: data, flows: model.currentFlows)
            } else {
                Color.clear
            }
        }
        .onAppear {
            let current = data ?? DataModel(runtime: model.runtime)
            if data == nil {
                data = current
            }
            takeDataRequest(into: current)
        }
        .onChange(of: model.pendingDataOpen) { takeDataRequest(into: data) }
    }

    /// Opens a table another section asked for ("View history in Data", D-85), once.
    private func takeDataRequest(into data: DataModel?) {
        guard let data, let request = model.pendingDataOpen else { return }
        model.pendingDataOpen = nil
        Task { await data.open(request) }
    }
}

#Preview("Data section") {
    DataSection(model: ShellPreview.model())
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: DesignTokens.Metrics.minimumWindow.height)
}
