// TrayHoverCard — the card a tray tile shows after 250 ms of hover (D-52, DESIGN §5 "Add"): the inspector's
// icon tile, the type name over its category, the one-line description and how to add it. Popover surface,
// hairline, `r.panel` and `shadow.popover`; the host (`CanvasContainerView`) places and fades it.

import FlowEngine
import SwiftUI

struct TrayHoverCard: View {
    static let width: CGFloat = 240
    static let hint = "Click to add · Drag onto the canvas"

    let type: ActionType

    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp2) {
            HStack(alignment: .center, spacing: DesignTokens.Spacing.sp2) {
                ActionIconTile(type: type)
                VStack(alignment: .leading, spacing: 0) {
                    Text(type.label)
                        .font(DesignTokens.Typography.ui(
                            DesignTokens.Typography.fsMD,
                            weight: DesignTokens.Typography.weightSemibold
                        ))
                        .foregroundStyle(DesignTokens.Colors.textPrimary)
                    Text(type.category.label)
                        .font(DesignTokens.Typography.subtitle)
                        .foregroundStyle(DesignTokens.Colors.textSecondary)
                }
                Spacer(minLength: 0)
            }
            Text(type.summaryDescription)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(Self.hint)
                .font(DesignTokens.Typography.subtitle)
                .foregroundStyle(DesignTokens.Colors.textTertiary)
                .lineLimit(1)
        }
        .padding(DesignTokens.Spacing.sp3)
        .frame(width: Self.width, alignment: .leading)
        .background(DesignTokens.Colors.surfaceRaised, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                .strokeBorder(DesignTokens.Colors.border, lineWidth: 1)
        )
        .tokenShadow(.popover)
        .accessibilityElement(children: .combine)
    }
}

/// The card with room around it for `shadow.popover` (24 pt blur, 8 pt drop), so a hosting view sized to its
/// content never clips the shadow; the host offsets its frame by `margin`.
struct TrayHoverCardOverlay: View {
    static let margin: CGFloat = DesignTokens.Spacing.sp7

    let type: ActionType

    var body: some View {
        TrayHoverCard(type: type)
            .padding(Self.margin)
    }
}

private struct TrayHoverCardPreview: View {
    var body: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp4) {
            ForEach([ActionType.deviceEvent, .deviceAction, .notify], id: \.self) { TrayHoverCard(type: $0) }
        }
        .padding(DesignTokens.Spacing.sp7)
        .background(DesignTokens.Colors.surfaceSunken)
    }
}

#Preview("Tray hover card — light") { TrayHoverCardPreview().preferredColorScheme(.light) }
#Preview("Tray hover card — dark") { TrayHoverCardPreview().preferredColorScheme(.dark) }
