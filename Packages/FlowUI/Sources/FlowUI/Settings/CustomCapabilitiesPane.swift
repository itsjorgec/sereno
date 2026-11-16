import SwiftUI

/// placeholder; CA.5a replaces the body
struct CustomCapabilitiesPane: View {
    var body: some View {
        PaneScaffold(title: "Custom capabilities") {
            Text("No custom capabilities. Every characteristic on your devices is a standard one.")
                .font(DesignTokens.Typography.body)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
        }
    }
}

#Preview("Custom capabilities") {
    CustomCapabilitiesPane()
        .frame(width: 600, height: 400)
}
