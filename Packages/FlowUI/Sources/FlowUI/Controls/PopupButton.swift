// PopupButton — macOS-style popup (DESIGN §2.5 "Popups") over `Menu`.

import SwiftUI

/// An action row appended below a popup's items, after a divider ("New credential…").
public struct PopupAction: Identifiable {
    public let id = UUID()
    public var title: String
    public var systemImage: String?
    public var perform: () -> Void

    public init(_ title: String, systemImage: String? = nil, perform: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.perform = perform
    }
}

/// One selectable row of a popup.
public struct PopupItem<Value: Hashable & Sendable>: Identifiable, Sendable {
    public var value: Value
    public var title: String
    public var id: Value {
        value
    }

    public init(_ value: Value, title: String) {
        self.value = value
        self.title = title
    }
}

public struct PopupButton<Value: Hashable & Sendable>: View {
    @Binding private var selection: Value?
    private let items: [PopupItem<Value>]
    private let placeholder: String
    private let actions: [PopupAction]
    private let accessibilityName: String
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    public init(
        selection: Binding<Value?>, items: [PopupItem<Value>], placeholder: String = "Choose…",
        actions: [PopupAction] = [], accessibilityLabel: String
    ) {
        _selection = selection
        self.items = items
        self.placeholder = placeholder
        self.actions = actions
        accessibilityName = accessibilityLabel
    }

    private var selectedTitle: String? {
        items.first { $0.value == selection }?.title
    }

    public var body: some View {
        Menu {
            ForEach(items) { item in
                Button {
                    selection = item.value
                } label: {
                    if item.value == selection {
                        Label(item.title, systemImage: "checkmark")
                    } else {
                        Text(item.title)
                    }
                }
            }
            if !actions.isEmpty {
                if !items.isEmpty {
                    Divider()
                }
                ForEach(actions) { action in
                    Button(action: action.perform) {
                        if let image = action.systemImage {
                            Label(action.title, systemImage: image)
                        } else {
                            Text(action.title)
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp1) {
                Text(selectedTitle ?? placeholder)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(selectedTitle == nil ? DesignTokens.Colors.textTertiary : DesignTokens.Colors
                        .textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down")
                    .font(DesignTokens.Typography.ui(
                        DesignTokens.Typography.fsXS,
                        weight: DesignTokens.Typography.weightSemibold
                    ))
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(minHeight: 24)
            .background(hovering && isEnabled ? DesignTokens.Colors.surfaceHover : DesignTokens.Colors.surfaceRaised)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
            .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.control))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { hovering = $0 }
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityLabel(accessibilityName)
        .accessibilityValue(selectedTitle ?? placeholder)
    }
}

#Preview("Popup") {
    struct Demo: View {
        @State private var choice: String? = "b"
        @State private var none: String?
        var body: some View {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
                let items = [PopupItem("a", title: "Alpha"), PopupItem("b", title: "Beta")]
                PopupButton(selection: $choice, items: items, accessibilityLabel: "Letter")
                PopupButton(
                    selection: $none, items: items, placeholder: "Select…",
                    actions: [PopupAction("New…", systemImage: "plus") {}], accessibilityLabel: "Letter"
                )
            }
            .frame(width: 200)
        }
    }
    return ControlPreviewPair { Demo() }
}
