// DevicesSection — the main-area slot for the Devices sidebar section (DESIGN §10); the view is `DevicesView`.

import SwiftUI

struct DevicesSection: View {
    let model: AppModel

    var body: some View {
        DevicesView(model: model)
    }
}
