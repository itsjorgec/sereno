// SettingsSection — the main-area slot for the Settings sidebar section (DESIGN §10); the panes live in
// `Settings/`. AppShellView never changes for it.

import SwiftUI

struct SettingsSection: View {
    let model: AppModel

    var body: some View {
        SettingsView(model: model)
    }
}
