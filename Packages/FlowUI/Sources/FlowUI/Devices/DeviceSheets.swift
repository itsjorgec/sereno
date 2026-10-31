// DeviceSheets — the Add device… sheet (D-36) and the Create Flow sheet (DESIGN §10). Both are presented by
// `DevicesView` as an overlay with a scrim, not as `.sheet`s over the live table.

import DeviceKit
import FlowEngine
import SwiftUI
#if canImport(UIKit)
    import UIKit
#endif

/// Opens the Home app. Verified on the Catalyst build against the real Home (2026-09-30): `com.apple.home://` is
/// refused (`NSCocoaErrorDomain 256`, `kLSApplicationNotFoundErr`), while opening `/System/Applications/Home.app`
/// by file URL launches it. The file URL is therefore tried first and the scheme second.
enum HomeApp {
    static let schemeURL = URL(string: "com.apple.home://")
    static let appURL = URL(fileURLWithPath: "/System/Applications/Home.app")

    @MainActor
    static func open() async -> Bool {
        #if canImport(UIKit)
            if await UIApplication.shared.open(appURL) {
                return true
            }
            if let schemeURL {
                return await UIApplication.shared.open(schemeURL)
            }
            return false
        #else
            return false
        #endif
    }
}

/// A modal card over a scrim, sized by `DesignTokens.Metrics.sheetWidth`.
struct SheetOverlay<Content: View>: View {
    let dismiss: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            DesignTokens.Colors.scrim
                .ignoresSafeArea()
                .onTapGesture(perform: dismiss)
                .accessibilityHidden(true)
            content()
                .padding(DesignTokens.Spacing.sp4)
                .frame(width: DesignTokens.Metrics.sheetWidth)
                .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(
                    cornerRadius: DesignTokens.Radius.panel
                ))
                .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                    .strokeBorder(DesignTokens.Colors.border, lineWidth: 1))
                .tokenShadow(.popover)
        }
        .onKeyPress(.escape) {
            dismiss()
            return .handled
        }
    }
}

struct AddDeviceSheet: View {
    let onOpenHome: () -> Void
    let onResync: () async -> Void
    let onClose: () -> Void
    @State private var resyncing = false

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("Add device")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
            Text(
                "Devices are paired in Apple Home. New accessories appear here automatically when HomeKit syncs."
            )
            .font(DesignTokens.Typography.body)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
            .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: DesignTokens.Spacing.sp2) {
                PrimaryButton("Open Home app", systemImage: "house", action: onOpenHome)
                SecondaryButton(resyncing ? "Re-syncing…" : "Re-sync now", systemImage: "arrow.triangle.2.circlepath") {
                    resyncing = true
                    Task {
                        await onResync()
                        resyncing = false
                    }
                }
                .disabled(resyncing)
                Spacer()
                TextButton("Close", density: .regular, action: onClose)
            }
        }
    }
}

struct CreateFlowSheet: View {
    @Binding var draft: DeviceFlowDraft
    let onCreate: () -> Void
    let onCancel: () -> Void

    private var message: FieldMessage? {
        guard draft.needsValue, !draft.valueText.isEmpty, draft.value == nil else { return nil }
        return .error(draft.condition == .between ? "Enter two numbers, low then high." : "Enter a valid value.")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("Create Flow from \(draft.device.name)")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(2)
            Text("The new Flow starts with a Device Event trigger and stays disabled until you turn it on.")
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
            LabeledRow("Capability") {
                PopupButton(
                    selection: Binding(
                        get: { draft.capability },
                        set: { newValue in
                            guard let newValue else { return }
                            draft.capability = newValue
                            if !DeviceFlowDraft.conditions(for: newValue).contains(draft.condition) {
                                draft.condition = .changed
                            }
                            draft.valueText = ""
                        }
                    ),
                    items: draft.device.capabilities.map {
                        PopupItem($0, title: DeviceLabels.name(of: $0, on: draft.device))
                    },
                    accessibilityLabel: "Capability"
                )
            }
            LabeledRow("When it") {
                PopupButton(
                    selection: Binding(
                        get: { draft.condition },
                        set: { draft.condition = $0 ?? .changed }
                    ),
                    items: DeviceFlowDraft.conditions(for: draft.capability).map {
                        PopupItem($0, title: DeviceFlowDraft.label(of: $0))
                    },
                    accessibilityLabel: "Condition"
                )
            }
            if draft.needsValue {
                LabeledRow("Value", message: message) { valueControl }
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer()
                SecondaryButton("Cancel", action: onCancel)
                PrimaryButton("Create Flow", action: onCreate)
                    .disabled(!draft.isValid)
            }
        }
    }

    @ViewBuilder
    private var valueControl: some View {
        switch (draft.condition, draft.capability.valueKind) {
        case (.equals, .boolean):
            PopupButton(
                selection: Binding(get: { draft.valueText.isEmpty ? nil : draft.valueText }, set: {
                    draft.valueText = $0 ?? ""
                }),
                items: [PopupItem("true", title: "True / on"), PopupItem("false", title: "False / off")],
                accessibilityLabel: "Value"
            )
        case let (.equals, .enumeration(values)):
            PopupButton(
                selection: Binding(get: { draft.valueText.isEmpty ? nil : draft.valueText }, set: {
                    draft.valueText = $0 ?? ""
                }),
                items: values.map { PopupItem($0, title: $0) },
                accessibilityLabel: "Value"
            )
        default:
            TextFieldControl(
                "Value", text: $draft.valueText,
                placeholder: draft.condition == .between ? "low, high" : "value"
            )
        }
    }
}
