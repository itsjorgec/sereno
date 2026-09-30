// SampleEventTree (#20) — "SAMPLE EVENT" section: a JSONViewer with a remembered collapse state (D-13) and an
// insert-path callback for the inspector.

import FlowEngine
import SwiftUI

public struct SampleEventTree: View {
    let value: JSONValue
    let rootSlug: String?
    @Binding var isExpanded: Bool
    let onInsertPath: ((String) -> Void)?
    let copyHandler: (@MainActor (String) -> Void)?
    let onCopyJSON: (() -> Void)?
    let onToast: ((String) -> Void)?

    /// - Parameters:
    ///   - isExpanded: collapse memory owned by the caller; D-13 says pass `true` initially (expanded by default).
    ///   - onInsertPath: receives the ready-made `{{ slug.path }}` text when a key is clicked. With no handler a
    ///     click copies it instead.
    public init(
        value: JSONValue,
        rootSlug: String? = nil,
        isExpanded: Binding<Bool>,
        onInsertPath: ((String) -> Void)? = nil,
        copyHandler: (@MainActor (String) -> Void)? = nil,
        onCopyJSON: (() -> Void)? = nil,
        onToast: ((String) -> Void)? = nil
    ) {
        self.value = value
        self.rootSlug = rootSlug
        _isExpanded = isExpanded
        self.onInsertPath = onInsertPath
        self.copyHandler = copyHandler
        self.onCopyJSON = onCopyJSON
        self.onToast = onToast
    }

    public var body: some View {
        JSONViewer(
            value: value,
            rootSlug: rootSlug,
            title: "SAMPLE EVENT",
            isExpanded: $isExpanded,
            emptyText: "No sample event yet",
            copyHandler: copyHandler,
            onCopyJSON: onCopyJSON,
            onToast: onToast,
            onKeyActivate: onInsertPath
        )
    }
}

private struct SampleEventTreePreview: View {
    @State private var expanded = true

    var body: some View {
        SampleEventTree(
            value: ["accessory": "Lamp", "value": true, "history": [1, 2, 3]],
            rootSlug: "event",
            isExpanded: $expanded,
            onInsertPath: { _ in }
        )
        .frame(width: 340, height: 260)
        .padding()
        .background(DesignTokens.Colors.surface)
    }
}

#Preview("SampleEventTree light") {
    SampleEventTreePreview().preferredColorScheme(.light)
}

#Preview("SampleEventTree dark") {
    SampleEventTreePreview().preferredColorScheme(.dark)
}
