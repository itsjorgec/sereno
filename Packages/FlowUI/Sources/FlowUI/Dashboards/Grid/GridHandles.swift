// GridHandles — the two pointer handles of a dashboard panel (D-64, D-125): the header grip a panel card places
// through `DashboardGridCellContext.dragGrip` (an SF Symbol `line.3.horizontal`, drags the panel), and the
// bottom-right corner handle of the `ResizeHandle` family (accent-soft on hover, resize cursor through the host's
// `\.resizeCursorSetter`, re-sent on every hover move because UIKit resets it). The bridge has no diagonal cursor,
// so the corner shows the column cursor on hover and the dominant axis while dragging (`GridResizeCursor`).
// There is no layout mode (D-125): both are always live, shown while the pointer is over their panel
// (`GridHoverState`) and on the selected panel, otherwise invisible and not hit-testable (`GridHandleVisibility`).
// Each reads the hover in its own body, so the pointer entering or leaving a card never re-runs the card's body.
// Both report to the shared `GridDragController`; neither is a VoiceOver element (the cell's Move actions are).

import FlowEngine
import Observation
import SwiftUI

/// The named coordinate space of the grid's content; drags measure their translation in it.
enum GridCoordinateSpace {
    static let name = "dashboardGrid"
}

/// The panel the pointer is over, written by the grid cell's `.onHover` and read only by the handles.
@MainActor
@Observable
final class GridHoverState {
    private(set) var panelID: Panel.ID?

    /// The pointer entered (`true`) or left (`false`) the panel `id`. A late "left" from a panel the pointer has
    /// already moved past does not clear the newer one.
    func set(_ id: Panel.ID, hovering: Bool) {
        if hovering {
            if panelID != id {
                panelID = id
            }
        } else if panelID == id {
            panelID = nil
        }
    }

    func isHovered(_ id: Panel.ID) -> Bool {
        panelID == id
    }
}

/// When a panel's grip and resize corner show (D-125): on hover and on the selected panel.
enum GridHandleVisibility {
    static func isShown(isHovered: Bool, isSelected: Bool) -> Bool {
        isHovered || isSelected
    }
}

/// Shows a handle per `GridHandleVisibility`; hidden it is transparent and lets clicks through to the card.
private struct GridHandleReveal: ViewModifier {
    let isShown: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isShown ? 1 : 0)
            .allowsHitTesting(isShown)
            .tokenAnimation(DesignTokens.Motion.fast, value: isShown)
    }
}

/// The cursor a grid resize corner asks for.
enum GridResizeCursor {
    /// Hovering (`translation == nil`): the column cursor; dragging: the axis the pointer has moved most along.
    static func cursor(translation: CGSize?) -> ResizeCursor {
        guard let translation else { return .columnResize }
        return abs(translation.height) > abs(translation.width) ? .rowResize : .columnResize
    }
}

/// The drag grip for a panel's header.
struct GridDragGrip: View {
    let id: Panel.ID
    let controller: GridDragController
    let hover: GridHoverState
    let isSelected: Bool
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        grip.modifier(GridHandleReveal(
            isShown: GridHandleVisibility.isShown(isHovered: hover.isHovered(id), isSelected: isSelected)
        ))
    }

    private var grip: some View {
        Image(systemName: "line.3.horizontal")
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsSM, weight: .semibold))
            .foregroundStyle(hovering ? DesignTokens.Colors.textPrimary : DesignTokens.Colors.textTertiary)
            .frame(width: DesignTokens.Metrics.denseControlHeight, height: DesignTokens.Metrics.denseControlHeight)
            .background(
                hovering ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .tokenAnimation(DesignTokens.Motion.fast, value: hovering)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(GridCoordinateSpace.name))
                    .onChanged { controller.drag(id, kind: .move, translation: $0.translation) }
                    .onEnded { _ in controller.end() }
            )
            .help("Drag to move the panel")
            .accessibilityHidden(true)
    }
}

/// The bottom-right resize corner of a panel.
struct GridResizeCorner: View {
    let id: Panel.ID
    let controller: GridDragController
    let hover: GridHoverState
    let isSelected: Bool
    @State private var hovering = false
    @State private var dragging = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.resizeCursorSetter) private var setCursor

    private var active: Bool {
        hovering || dragging
    }

    var body: some View {
        corner.modifier(GridHandleReveal(
            isShown: dragging
                || GridHandleVisibility.isShown(isHovered: hover.isHovered(id), isSelected: isSelected)
        ))
    }

    private var corner: some View {
        Image(systemName: "arrow.up.left.and.arrow.down.right")
            .font(DesignTokens.Typography.ui(DesignTokens.Typography.fsXS, weight: .semibold))
            .foregroundStyle(active ? DesignTokens.Colors.accent : DesignTokens.Colors.textTertiary)
            .frame(width: DesignTokens.Spacing.sp5, height: DesignTokens.Spacing.sp5)
            .background(
                active ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear,
                in: RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
            )
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active:
                    hovering = true
                    if !dragging {
                        setCursor(GridResizeCursor.cursor(translation: nil))
                    }
                case .ended:
                    hovering = false
                    if !dragging {
                        setCursor(nil)
                    }
                }
            }
            .onDisappear {
                if hovering || dragging {
                    setCursor(nil)
                }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .named(GridCoordinateSpace.name))
                    .onChanged { value in
                        dragging = true
                        setCursor(GridResizeCursor.cursor(translation: value.translation))
                        controller.drag(id, kind: .resize, translation: value.translation)
                    }
                    .onEnded { _ in
                        dragging = false
                        setCursor(hovering ? GridResizeCursor.cursor(translation: nil) : nil)
                        controller.end()
                    }
            )
            .tokenAnimation(DesignTokens.Motion.fast, value: active)
            .help("Drag to resize the panel")
            .accessibilityHidden(true)
    }
}

#Preview("Grid handles") {
    let controller = GridDragController()
    let hover = GridHoverState()
    ControlPreviewPair {
        HStack(spacing: DesignTokens.Spacing.sp3) {
            GridDragGrip(id: UUID(), controller: controller, hover: hover, isSelected: true)
            GridResizeCorner(id: UUID(), controller: controller, hover: hover, isSelected: true)
        }
    }
}
