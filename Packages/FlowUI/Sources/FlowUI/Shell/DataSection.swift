// DataSection — the main-area slot for the Data sidebar section (DESIGN §10): hosts the Data tab (task 6.11);
// the model reloads from the store each time the section appears.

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
            if data == nil {
                data = DataModel(runtime: model.runtime)
            }
        }
    }
}

#Preview("Data section") {
    DataSection(model: ShellPreview.model())
        .frame(width: DesignTokens.Metrics.minimumWindow.width, height: DesignTokens.Metrics.minimumWindow.height)
}
