// PopupButton — macOS-style popup (DESIGN §2.5 "Popups") over `Menu`. Its height is the form-field height
// (`Metrics.popupFieldHeight`, 24 pt) unless a `ControlDensity` is passed: a toolbar popup passes `.regular` to sit at
// the 28 pt of the buttons beside it (the dashboard time range, D-125 note).

import SwiftUI

/// The closed popup's minimum height.
public enum PopupButtonMetrics {
    /// `nil`: the form-field height every popup had before densities (`Metrics.popupFieldHeight`); otherwise the
    /// density's height, the same as a button of that density.
    public static func height(_ density: ControlDensity?) -> CGFloat {
        density?.height ?? DesignTokens.Metrics.popupFieldHeight
    }
}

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
    /// Secondary monospace text after the title (a slug, an id); never part of the selected-value label.
    public var detail: String?
    /// The section header this row sits under; `nil` rows come first, ungrouped.
    public var section: String?
    public var id: Value {
        value
    }

    public init(_ value: Value, title: String, detail: String? = nil, section: String? = nil) {
        self.value = value
        self.title = title
        self.detail = detail
        self.section = section
    }
}

/// Splits popup items into the leading ungrouped rows and one group per section title, in first-seen order.
public enum PopupSections {
    public struct Group<Value: Hashable & Sendable>: Identifiable, Sendable {
        public var title: String?
        public var items: [PopupItem<Value>]
        public var id: String {
            title ?? ""
        }
    }

    public static func groups<Value>(_ items: [PopupItem<Value>]) -> [Group<Value>] {
        var result: [Group<Value>] = []
        let ungrouped = items.filter { $0.section == nil }
        if !ungrouped.isEmpty {
            result.append(Group(title: nil, items: ungrouped))
        }
        var titles: [String] = []
        for title in items.compactMap(\.section) where !titles.contains(title) {
            titles.append(title)
        }
        for title in titles {
            result.append(Group(title: title, items: items.filter { $0.section == title }))
        }
        return result
    }
}

public struct PopupButton<Value: Hashable & Sendable>: View {
    @Binding private var selection: Value?
    private let items: [PopupItem<Value>]
    private let placeholder: String
    private let actions: [PopupAction]
    private let accessibilityName: String
    private let density: ControlDensity?
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    /// `density` `nil` keeps the form-field height (24 pt); `.regular` matches 28 pt toolbar buttons.
    public init(
        selection: Binding<Value?>, items: [PopupItem<Value>], placeholder: String = "Choose…",
        actions: [PopupAction] = [], accessibilityLabel: String, density: ControlDensity? = nil
    ) {
        _selection = selection
        self.items = items
        self.placeholder = placeholder
        self.actions = actions
        accessibilityName = accessibilityLabel
        self.density = density
    }

    private var selectedTitle: String? {
        items.first { $0.value == selection }?.title
    }

    private func rows(_ items: [PopupItem<Value>]) -> some View {
        ForEach(items) { item in
            Button {
                selection = item.value
            } label: {
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    if item.value == selection {
                        Label(item.title, systemImage: "checkmark")
                    } else {
                        Text(item.title)
                    }
                    if let detail = item.detail {
                        Spacer(minLength: DesignTokens.Spacing.sp2)
                        Text(detail)
                            .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                            .foregroundStyle(DesignTokens.Colors.textTertiary)
                    }
                }
            }
        }
    }

    public var body: some View {
        Menu {
            ForEach(PopupSections.groups(items)) { group in
                if let title = group.title {
                    Section(title) { rows(group.items) }
                } else {
                    rows(group.items)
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
            .frame(minHeight: PopupButtonMetrics.height(density))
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
                let items = [
                    PopupItem("a", title: "Alpha", detail: "alpha"), PopupItem("b", title: "Beta", detail: "beta"),
                    PopupItem("c", title: "Vendor thing", detail: "custom(1234)", section: "Vendor"),
                ]
                PopupButton(selection: $choice, items: items, accessibilityLabel: "Letter")
                PopupButton(
                    selection: $none, items: items, placeholder: "Select…",
                    actions: [PopupAction("New…", systemImage: "plus") {}], accessibilityLabel: "Letter"
                )
                HStack(spacing: DesignTokens.Spacing.sp2) {
                    PopupButton(selection: $choice, items: items, accessibilityLabel: "Letter", density: .regular)
                    SecondaryButton("Regular") {}
                }
            }
            .frame(width: 200)
        }
    }
    return ControlPreviewPair { Demo() }
}
