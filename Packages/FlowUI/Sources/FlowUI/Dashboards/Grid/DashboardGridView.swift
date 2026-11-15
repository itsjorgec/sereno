// DashboardGridView — the dashboard's 12-column grid (D-64, ADR 0031 §5). Generic over its cell so the panel card
// (task 8.7) plugs in through `cell`. Layout: `GridGeometry` turns grid frames into points for the available width
// (rows of `dashboardRowHeight`, gutter `sp3`), and the grid scrolls vertically.
//
// Edit layout off: cells are static; click selects, double-click opens. Edit layout on: the cell's header grip
// (`DashboardGridCellContext.dragGrip`) drags the panel and the bottom-right corner resizes it; while dragging,
// a ghost marks the landing cell and the other panels sit at the float-up preview (`GridDragSession`), and the
// drop commits once (`onMove` / `onResize`, one undo entry). Keyboard on the focused grid: arrows move and
// ⇧-arrows resize the selected panel (Edit layout), ↩ opens, ⌫ asks "Delete panel “Title”?", ⎋ deselects. ⌘D
// is the menu bar's Duplicate (`ShellMenuBindings.bindDuplicate`, D-120), not a grid key. When a card's "…" menu
// closes (D-123) the grid takes the keyboard back (`.tableHeaderMenuReturnsFocus`, from the host around it), so ⌫ and
// the arrows act on the selected panel without a click.
//
// Performance (ADR 0031: 20 panels at 60 fps while dragging): a pointer event changes only the controller's
// session; the preview is recomputed only when the target cell changes; each cell sits in an `Equatable` slot
// keyed on the panel, its selection and the mode, so during a drag only frames change and no card body re-runs.

import FlowEngine
import SwiftUI

/// What the grid tells a cell besides its panel.
struct DashboardGridCellContext {
    var isSelected: Bool
    var isEditingLayout: Bool
    /// The header grip to place in the card; empty outside Edit layout.
    var dragGrip: AnyView
    /// Asks "Delete panel “Title”?" (the card menu's Delete…), the same confirmation as ⌫.
    var requestDelete: () -> Void = {}
}

struct DashboardGridView<Cell: View>: View {
    let panels: [Panel]
    let columns: Int
    let isEditingLayout: Bool
    @Binding var selection: Panel.ID?
    let onMove: (Panel.ID, GridFrame) -> Void
    let onResize: (Panel.ID, Int, Int) -> Void
    let onNudge: (Int, Int) -> Void
    let onGrow: (Int, Int) -> Void
    let onOpen: (Panel.ID) -> Void
    let onDelete: (Panel.ID) -> Void
    let cell: (Panel, DashboardGridCellContext) -> Cell

    @State private var controller = GridDragController()
    @State private var pendingDelete: GridDeleteConfirmation?
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    init(
        panels: [Panel],
        columns: Int,
        isEditingLayout: Bool,
        selection: Binding<Panel.ID?>,
        onMove: @escaping (Panel.ID, GridFrame) -> Void,
        onResize: @escaping (Panel.ID, Int, Int) -> Void,
        onNudge: @escaping (Int, Int) -> Void,
        onGrow: @escaping (Int, Int) -> Void,
        onOpen: @escaping (Panel.ID) -> Void,
        onDelete: @escaping (Panel.ID) -> Void,
        @ViewBuilder cell: @escaping (Panel, DashboardGridCellContext) -> Cell
    ) {
        self.panels = panels
        self.columns = columns
        self.isEditingLayout = isEditingLayout
        _selection = selection
        self.onMove = onMove
        self.onResize = onResize
        self.onNudge = onNudge
        self.onGrow = onGrow
        self.onOpen = onOpen
        self.onDelete = onDelete
        self.cell = cell
    }

    private static var padding: CGFloat {
        DesignTokens.Spacing.sp3
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView(.vertical) {
                grid(GridGeometry(width: proxy.size.width - 2 * Self.padding, columns: columns))
                    .padding(Self.padding)
            }
        }
        .background(DesignTokens.Colors.surfaceSunken)
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .tableHeaderMenuReturnsFocus($focused)
        .modifier(DashboardGridFocusProbe(isFocused: focused))
        .onKeyPress(phases: .down) { press in
            handle(press)
        }
        .onChange(of: isEditingLayout) {
            if !isEditingLayout {
                controller.cancel()
            }
        }
        .onDisappear { controller.cancel() }
        .alert(
            pendingDelete?.title ?? "",
            isPresented: Binding(
                get: { pendingDelete != nil },
                set: {
                    if !$0 {
                        pendingDelete = nil
                    }
                }
            ),
            presenting: pendingDelete
        ) { confirmation in
            Button("Cancel", role: .cancel) {}
            Button("Delete", role: .destructive) { onDelete(confirmation.id) }
        }
        .blocksNavigation(while: pendingDelete != nil)
    }

    // MARK: Layout

    private func grid(_ geometry: GridGeometry) -> some View {
        controller.sync(
            panels: panels,
            geometry: geometry,
            onBegin: { id in
                selection = id
                focused = true
            },
            onCommit: commit
        )
        let session = controller.session
        let height = contentHeight(geometry, session: session)
        return ZStack(alignment: .topLeading) {
            Color.clear
                .frame(width: geometry.width, height: height)
                .contentShape(Rectangle())
                .onTapGesture {
                    selection = nil
                    focused = true
                }
            if let session {
                ghost(geometry.rect(for: session.landing))
            }
            ForEach(panels) { panel in
                slot(panel, geometry: geometry, session: session)
            }
        }
        .frame(width: geometry.width, height: height, alignment: .topLeading)
        .coordinateSpace(.named(GridCoordinateSpace.name))
    }

    private func contentHeight(_ geometry: GridGeometry, session: GridDragSession?) -> CGFloat {
        guard let session else { return geometry.contentHeight(for: panels.map(\.frame)) }
        return max(geometry.contentHeight(for: session.preview.values), geometry.liveRect(for: session).maxY)
    }

    private func slot(_ panel: Panel, geometry: GridGeometry, session: GridDragSession?) -> some View {
        let isActive = session?.id == panel.id
        let rect = if let session, isActive {
            geometry.liveRect(for: session)
        } else {
            geometry.rect(for: session?.preview[panel.id] ?? panel.frame)
        }
        let isSelected = selection == panel.id
        return GridCellSlot(
            panel: panel,
            isSelected: isSelected,
            isEditingLayout: isEditingLayout,
            controller: controller,
            requestDelete: { pendingDelete = GridDeleteConfirmation(panel.id, in: panels) },
            cell: cell
        )
        .equatable()
        .frame(width: rect.width, height: rect.height)
        .background {
            if isActive {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                    .fill(DesignTokens.Colors.surfaceRaised)
                    .tokenShadow(.popover)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if isEditingLayout {
                GridResizeCorner(id: panel.id, controller: controller)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            selection = panel.id
            onOpen(panel.id)
        }
        .simultaneousGesture(TapGesture().onEnded {
            selection = panel.id
            focused = true
        })
        .accessibilityElement(children: .combine)
        .accessibilityLabel(GridAccessibility.label(panel))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActions {
            Button("Edit") { onOpen(panel.id) }
            Button("Delete") { pendingDelete = GridDeleteConfirmation(panel.id, in: panels) }
            if isEditingLayout {
                ForEach(GridAccessibility.moveActions, id: \.name) { action in
                    Button(action.name) {
                        selection = panel.id
                        onNudge(action.dx, action.dy)
                    }
                }
            }
        }
        .offset(x: rect.minX, y: rect.minY)
        .zIndex(isActive ? 1 : 0)
        .animation(isActive || reduceMotion ? nil : motion, value: rect)
    }

    private func ghost(_ rect: CGRect) -> some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
            .fill(DesignTokens.Colors.accentSoft(for: colorScheme))
            .overlay(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.panel)
                    .strokeBorder(
                        DesignTokens.Colors.accent,
                        style: StrokeStyle(
                            lineWidth: DesignTokens.Metrics.hairline,
                            dash: [DesignTokens.Spacing.sp1, DesignTokens.Spacing.sp1]
                        )
                    )
            )
            .frame(width: rect.width, height: rect.height)
            .offset(x: rect.minX, y: rect.minY)
            .animation(
                reduceMotion ? nil : DesignTokens.Motion.animation(DesignTokens.Motion.fast, reduceMotion: false),
                value: rect
            )
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var motion: Animation {
        DesignTokens.Motion.animation(DesignTokens.Motion.base, reduceMotion: false)
    }

    // MARK: Commands

    private func commit(_ commit: GridCommit) {
        switch commit {
        case let .move(id, frame): onMove(id, frame)
        case let .resize(id, width, height): onResize(id, width, height)
        }
    }

    private func handle(_ press: KeyPress) -> KeyPress.Result {
        guard let key = Self.gridKey(press.key) else { return .ignored }
        let selected = selection.flatMap { id in panels.contains { $0.id == id } ? id : nil }
        guard let command = GridKeyCommand.resolve(
            key,
            shift: press.modifiers.contains(.shift),
            isEditingLayout: isEditingLayout,
            hasSelection: selected != nil
        ), let selected else { return .ignored }
        perform(command, on: selected)
        return .handled
    }

    private func perform(_ command: GridKeyCommand, on id: Panel.ID) {
        switch command {
        case let .nudge(dx, dy): onNudge(dx, dy)
        case let .grow(dw, dh): onGrow(dw, dh)
        case .open: onOpen(id)
        case .requestDelete: pendingDelete = GridDeleteConfirmation(id, in: panels)
        case .deselect: selection = nil
        }
    }

    static func gridKey(_ key: KeyEquivalent) -> GridKey? {
        switch key {
        case .leftArrow: .left
        case .rightArrow: .right
        case .upArrow: .up
        case .downArrow: .down
        case .return: .returnKey
        case .delete, .deleteForward: .delete
        case .escape: .escape
        default: nil
        }
    }
}

#if DEBUG
    /// Whether the grid holds the keyboard, for the hosted tests (focus is private view state). Debug builds only.
    @MainActor
    enum DashboardGridProbe {
        static var isFocused = false
    }
#endif

/// Reports the grid's focus to `DashboardGridProbe` in debug builds; nothing in release.
private struct DashboardGridFocusProbe: ViewModifier {
    let isFocused: Bool

    func body(content: Content) -> some View {
        #if DEBUG
            content.onChange(of: isFocused, initial: true) { _, focused in DashboardGridProbe.isFocused = focused }
        #else
            content
        #endif
    }
}

/// One cell, compared by the inputs its body reads, so moving frames during a drag never re-runs the card's body.
/// The grip reaches the live drag through the controller (a stable reference), not through captured state.
private struct GridCellSlot<Cell: View>: View, Equatable {
    let panel: Panel
    let isSelected: Bool
    let isEditingLayout: Bool
    let controller: GridDragController
    let requestDelete: () -> Void
    let cell: (Panel, DashboardGridCellContext) -> Cell

    var body: some View {
        cell(panel, DashboardGridCellContext(
            isSelected: isSelected,
            isEditingLayout: isEditingLayout,
            dragGrip: isEditingLayout
                ? AnyView(GridDragGrip(id: panel.id, controller: controller))
                : AnyView(EmptyView()),
            requestDelete: requestDelete
        ))
    }

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.panel == rhs.panel && lhs.isSelected == rhs.isSelected && lhs.isEditingLayout == rhs.isEditingLayout
    }
}

#Preview("Dashboard grid, view and edit layout") {
    @Previewable @State var panels = Dashboard.humidityPanels()
    @Previewable @State var selection: Panel.ID?
    @Previewable @State var runner = PanelRunner(query: { _, _, _ in DashboardModel.emptyResult }, signals: nil)
    ControlPreviewPair {
        VStack(spacing: DesignTokens.Spacing.sp3) {
            ForEach([false, true], id: \.self) { editing in
                DashboardGridView(
                    panels: panels,
                    columns: GridLayout.Config.defaultColumns,
                    isEditingLayout: editing,
                    selection: $selection,
                    onMove: { id, frame in
                        panels = GridLayout.place(id, at: frame, in: panels, columns: GridLayout.Config.defaultColumns)
                    },
                    onResize: { id, width, height in
                        panels = GridLayout.resize(
                            id, width: width, height: height, in: panels, columns: GridLayout.Config.defaultColumns
                        )
                    },
                    onNudge: { _, _ in },
                    onGrow: { _, _ in },
                    onOpen: { _ in },
                    onDelete: { id in panels.removeAll { $0.id == id } },
                    cell: { panel, context in
                        PanelCardView(
                            panel: panel, runner: runner, isEditingLayout: context.isEditingLayout,
                            isSelected: context.isSelected, onEdit: {}, onDuplicate: {},
                            onDelete: context.requestDelete, dragGrip: context.dragGrip
                        )
                    }
                )
                .frame(height: DesignTokens.Metrics.minimumWindow.height / 2)
                .appMenuHost()
            }
        }
    }
}
