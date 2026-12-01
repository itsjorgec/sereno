// DuplicateHomeSheet — "Duplicate to home…" step 1 (D-159): "Duplicate “<Flow>” to…", the other homes as a short
// list (one chosen), Cancel / Continue. Continue hands the choice back; the import sheet (step 2) opens once this
// sheet has gone (`ImportSlot`), so two sheets never overlap.

import FlowEngine
import FlowServices
import SwiftUI

struct DuplicateHomeSheet: View {
    let flowName: String
    let homes: [HomeStatus]
    let onCancel: () -> Void
    let onContinue: (HomeID) -> Void
    @State private var chosen: HomeID?

    init(
        flowName: String, homes: [HomeStatus], onCancel: @escaping () -> Void,
        onContinue: @escaping (HomeID) -> Void
    ) {
        self.flowName = flowName
        self.homes = homes
        self.onCancel = onCancel
        self.onContinue = onContinue
        _chosen = State(initialValue: homes.count == 1 ? homes.first?.id : nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) {
            Text("Duplicate “\(flowName)” to…")
                .font(DesignTokens.Typography.panelTitle)
                .foregroundStyle(DesignTokens.Colors.textPrimary)
                .lineLimit(2)
            VStack(spacing: DesignTokens.Metrics.hairline) {
                ForEach(homes) { home in
                    row(home)
                }
            }
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Spacer(minLength: 0)
                SecondaryButton("Cancel") { onCancel() }
                    .keyboardShortcut(.cancelAction)
                PrimaryButton("Continue") { confirm() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen == nil)
            }
            .padding(.top, DesignTokens.Spacing.sp1)
        }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.sheetWidth)
        .background(DesignTokens.Colors.surfaceRaised)
        .escapeAction { onCancel() }
        .submitAction { confirm() }
    }

    private func confirm() {
        guard let chosen else { return }
        onContinue(chosen)
    }

    private func row(_ home: HomeStatus) -> some View {
        let selected = chosen == home.id
        return Button {
            chosen = home.id
        } label: {
            HStack(spacing: DesignTokens.Spacing.sp2) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? DesignTokens.Colors.accent : DesignTokens.Colors.textTertiary)
                    .accessibilityHidden(true)
                Image(systemName: "house")
                    .foregroundStyle(DesignTokens.Colors.textSecondary)
                    .accessibilityHidden(true)
                Text(home.name)
                    .font(DesignTokens.Typography.body)
                    .foregroundStyle(DesignTokens.Colors.textPrimary)
                    .lineLimit(1)
                if home.isAdministrator == false {
                    BadgePill("Shared", accessibilityLabel: "Shared home")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, DesignTokens.Spacing.sp2)
            .frame(height: DesignTokens.Metrics.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

#Preview("Duplicate to home") {
    DuplicateHomeSheet(
        flowName: "Porch lights at dusk",
        homes: [
            HomeStatus(id: HomeID("B"), name: "Beach House", isAdministrator: false),
            HomeStatus(id: HomeID("C"), name: "Cabin"),
        ],
        onCancel: {}, onContinue: { _ in }
    )
}
