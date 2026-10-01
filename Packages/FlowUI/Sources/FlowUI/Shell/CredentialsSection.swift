// CredentialsSection — the main-area slot for the Credentials sidebar section (DESIGN §10).

import SwiftUI

struct CredentialsSection: View {
    let model: AppModel

    var body: some View {
        CredentialsView(model: model)
    }
}
