// GridHandles — the two pointer handles of Edit layout (D-64): the header grip a panel card places through
// `DashboardGridCellContext.dragGrip` (an SF Symbol `line.3.horizontal`, drags the panel), and the bottom-right
// corner handle of the `ResizeHandle` family (accent-soft on hover, resize cursor through the host's
// `\.resizeCursorSetter`, re-sent on every hover move because UIKit resets it). The bridge has no diagonal cursor,
// so the corner shows the column cursor on hover and the dominant axis while dragging (`GridResizeCursor`).
// Both report to the shared `GridDragController`; neither is a VoiceOver element (the cell's Move actions are).

import FlowEngine
import SwiftUI

/// The named coordinate space of the grid's content; drags measure their translation in it.
enum GridCoordinateSpace {
    static let name = "dashboardGrid"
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
    @State private var hovering = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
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

/// The bottom-right resize corner of a panel in Edit layout.
struct GridResizeCorner: View {
    let id: Panel.ID
    let controller: GridDragController
    @State private var hovering = false
    @State private var dragging = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.resizeCursorSetter) private var setCursor

    private var active: Bool {
        hovering || dragging
    }

    var body: some View {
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
    ControlPreviewPair {
        HStack(spacing: DesignTokens.Spacing.sp3) {
            GridDragGrip(id: UUID(), controller: controller)
            GridResizeCorner(id: UUID(), controller: controller)
        }
    }
}
