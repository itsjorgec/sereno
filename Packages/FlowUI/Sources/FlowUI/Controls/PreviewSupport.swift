// ControlPreviewPair — renders its content in light and dark side by side for `#Preview`s.

import SwiftUI

struct ControlPreviewPair<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: 0) {
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                content()
                    .padding(DesignTokens.Spacing.sp4)
                    .frame(minWidth: 320, maxWidth: .infinity, alignment: .topLeading)
                    .background(DesignTokens.Colors.surface)
                    .environment(\.colorScheme, scheme)
            }
        }
    }
}
