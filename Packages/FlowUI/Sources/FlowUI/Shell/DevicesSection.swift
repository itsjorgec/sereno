// DevicesSection — the main-area slot for the Devices sidebar section (DESIGN §10). Wave-2 task owns this file and
// replaces the placeholder body with the real view; AppShellView never changes for it.

import SwiftUI

struct DevicesSection: View {
    let model: AppModel

    var body: some View {
        SectionPlaceholder(section: .devices)
    }
}
