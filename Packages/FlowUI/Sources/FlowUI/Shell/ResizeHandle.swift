// ResizeHandle — the one resize affordance app-wide (D-28, DESIGN §2.5): a 6 pt transparent strip centred on the
// boundary that fills `accentSoft` on hover and for the whole drag, live resize, double-click resets, focusable,
// arrow keys nudge 10 pt, limits per D-19, size persisted by the owner. The math is `ResizeMath`; the cursor
// bookkeeping is `ResizeCursorRequest`, sent to the host through `\.resizeCursorSetter` (slice 7c).

import SwiftUI

/// A draggable pane boundary (D-28). Overlay it on the pane's inner edge; it straddles the boundary.
public struct ResizeHandle: View {
    /// `.vertical`: a column boundary (drag left/right, `col-resize`); `.horizontal`: a row boundary.
    public enum Orientation: Sendable {
        case vertical
        case horizontal
    }

    let orientation: Orientation
    let label: String
    @Binding var size: CGFloat
    let range: ClosedRange<CGFloat>
    let defaultSize: CGFloat
    /// +1 when dragging right/down grows the pane, −1 when it shrinks it.
    let direction: CGFloat

    @State private var hovering = false
    @State private var dragStart: CGFloat?
    @State private var cursorRequest: ResizeCursorRequest
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.resizeCursorSetter) private var setCursor

    public init(
        _ orientation: Orientation,
        label: String,
        size: Binding<CGFloat>,
        range: ClosedRange<CGFloat>,
        defaultSize: CGFloat,
        direction: CGFloat
    ) {
        self.orientation = orientation
        self.label = label
        _size = size
        self.range = range
        self.defaultSize = defaultSize
        self.direction = direction
        _cursorRequest = State(initialValue: ResizeCursorRequest(orientation))
    }

    private var active: Bool {
        hovering || dragStart != nil || focused
    }

    public var body: some View {
        Rectangle()
            .fill(active ? DesignTokens.Colors.accentSoft(for: colorScheme) : .clear)
            .frame(
                width: orientation == .vertical ? DesignTokens.Metrics.resizeHandleHitSize : nil,
                height: orientation == .horizontal ? DesignTokens.Metrics.resizeHandleHitSize : nil
            )
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active:
                    hovering = true
                    send(cursorRequest.hoverChanged(true))
                case .ended:
                    hovering = false
                    send(cursorRequest.hoverChanged(false))
                }
            }
            .onDisappear { send(cursorRequest.reset()) }
            .resizeCursor(orientation)
            .gesture(drag)
            .onTapGesture(count: 2) { size = PaneLayout.clamp(defaultSize, to: range) }
            .focusable()
            .focused($focused)
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                nudge(press.key)
            }
            .tokenAnimation(DesignTokens.Motion.fast, value: active)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue("\(Int(size)) points")
            .accessibilityAdjustableAction { adjustment in
                switch adjustment {
                case .increment: size = ResizeMath.nudged(size, by: 1, in: range)
                case .decrement: size = ResizeMath.nudged(size, by: -1, in: range)
                @unknown default: break
                }
            }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .global)
            .onChanged { value in
                let start = dragStart ?? size
                dragStart = start
                send(cursorRequest.dragChanged(true))
                let translation = orientation == .vertical ? value.translation.width : value.translation.height
                size = ResizeMath.resized(from: start, translation: translation, direction: direction, in: range)
            }
            .onEnded { _ in
                dragStart = nil
                send(cursorRequest.dragChanged(false))
            }
    }

    private func send(_ command: ResizeCursorRequest.Command?) {
        command?.perform(setCursor)
    }

    private func nudge(_ key: KeyEquivalent) -> KeyPress.Result {
        let axisKeys: (grow: KeyEquivalent, shrink: KeyEquivalent) = orientation == .vertical
            ? (direction > 0 ? .rightArrow : .leftArrow, direction > 0 ? .leftArrow : .rightArrow)
            : (direction > 0 ? .downArrow : .upArrow, direction > 0 ? .upArrow : .downArrow)
        switch key {
        case axisKeys.grow:
            size = ResizeMath.nudged(size, by: 1, in: range)
        case axisKeys.shrink:
            size = ResizeMath.nudged(size, by: -1, in: range)
        default:
            return .ignored
        }
        return .handled
    }
}

/// Which cursor a resize handle wants (D-28, DESIGN §2.2): its resize cursor while hovered or dragged, the arrow
/// once both end. UIKit's pointer system puts its own cursor back whenever the pointer moves, so every hover move
/// and drag step re-sends `.show`; the arrow is sent once, on the transition out.
struct ResizeCursorRequest: Equatable {
    enum Command: Equatable {
        case show(ResizeCursor)
        case restoreArrow

        /// Hands the command to the host's `setCursor` (`nil` = arrow).
        @MainActor
        func perform(_ setCursor: @MainActor (ResizeCursor?) -> Void) {
            switch self {
            case let .show(cursor): setCursor(cursor)
            case .restoreArrow: setCursor(nil)
            }
        }
    }

    let cursor: ResizeCursor
    private(set) var hovering = false
    private(set) var dragging = false

    init(_ orientation: ResizeHandle.Orientation) {
        cursor = orientation == .vertical ? .columnResize : .rowResize
    }

    /// The cursor the handle wants now; `nil` is the arrow.
    var desired: ResizeCursor? {
        hovering || dragging ? cursor : nil
    }

    /// `onContinuousHover`: `.active` (every move) is `true`, `.ended` is `false`.
    mutating func hoverChanged(_ hovering: Bool) -> Command? {
        update { $0.hovering = hovering }
    }

    /// The drag gesture: every `onChanged` is `true`, `onEnded` is `false`.
    mutating func dragChanged(_ dragging: Bool) -> Command? {
        update { $0.dragging = dragging }
    }

    /// The handle left the hierarchy mid-hover or mid-drag (a pane collapsed): give the arrow back.
    mutating func reset() -> Command? {
        update {
            $0.hovering = false
            $0.dragging = false
        }
    }

    private mutating func update(_ change: (inout Self) -> Void) -> Command? {
        let before = desired
        change(&self)
        if let now = desired {
            return .show(now)
        }
        return before == nil ? nil : .restoreArrow
    }
}

public extension EnvironmentValues {
    /// Where a `ResizeHandle` sends its cursor (`nil` = arrow). `AppShellView` points it at
    /// `HostServices.setCursor`; the default does nothing (previews, tests), so Catalyst shows the arrow there.
    @Entry var resizeCursorSetter: @MainActor (ResizeCursor?) -> Void = { _ in }
}

private extension View {
    /// `col-resize` / `row-resize` (DESIGN §2.2). SwiftUI's `pointerStyle` is macOS-only; Catalyst has no resize
    /// cursor through UIKit's pointer API, so there the handle asks the host (`\.resizeCursorSetter` → the
    /// macOSBridge's `NSCursor`, slice 7c) and shows the arrow when no host is injected (previews, tests).
    @ViewBuilder
    func resizeCursor(_ orientation: ResizeHandle.Orientation) -> some View {
        #if os(macOS)
            pointerStyle(orientation == .vertical ? .columnResize : .rowResize)
        #else
            self
        #endif
    }
}

#Preview("Resize handle") {
    @Previewable @State var width: CGFloat = 240
    HStack(spacing: 0) {
        Text("\(Int(width)) pt")
            .frame(width: width)
            .frame(maxHeight: .infinity)
            .background(DesignTokens.Colors.surfaceSunken)
            .overlay(alignment: .trailing) {
                ResizeHandle(
                    .vertical, label: "Resize sidebar", size: $width,
                    range: PaneLayout.sidebarRange, defaultSize: PaneLayout.sidebarDefault, direction: 1
                )
                .offset(x: DesignTokens.Metrics.resizeHandleHitSize / 2)
            }
            .zIndex(1)
        DesignTokens.Colors.surface
    }
    .frame(width: DesignTokens.Metrics.minimumWindow.width, height: DesignTokens.Metrics.minimumWindow.height / 2)
}
