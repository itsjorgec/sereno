// GridGeometry — the pure math of the dashboard grid (D-64, ADR 0031 §5): grid frames to points for a given width,
// a pointer translation to the target cell, the drag session with its live float-up preview (`GridLayout.place` /
// `GridLayout.resize` on a copy, recomputed only when the target cell changes), the keyboard map, the delete
// confirmation and the VoiceOver wording. No SwiftUI here, so `swift test` covers all of it.

import FlowEngine
import Foundation

/// Grid frames ↔ points: `columns` equal columns across `width`, rows of `rowHeight`, `gutter` between cells.
struct GridGeometry: Equatable {
    var width: CGFloat
    var columns: Int
    var rowHeight: CGFloat
    var gutter: CGFloat

    init(
        width: CGFloat,
        columns: Int,
        rowHeight: CGFloat = DesignTokens.Metrics.dashboardRowHeight,
        gutter: CGFloat = DesignTokens.Spacing.sp3
    ) {
        self.width = max(0, width)
        self.columns = max(1, columns)
        self.rowHeight = rowHeight
        self.gutter = gutter
    }

    /// The width of one column, never negative.
    var columnWidth: CGFloat {
        max(0, (width - gutter * CGFloat(columns - 1)) / CGFloat(columns))
    }

    /// From one column's leading edge to the next.
    var columnPitch: CGFloat {
        columnWidth + gutter
    }

    /// From one row's top edge to the next.
    var rowPitch: CGFloat {
        rowHeight + gutter
    }

    /// The rectangle of `frame`, in the grid's coordinate space (origin at the first cell's top-left).
    func rect(for frame: GridFrame) -> CGRect {
        CGRect(
            x: CGFloat(frame.x) * columnPitch,
            y: CGFloat(frame.y) * rowPitch,
            width: span(frame.width, cell: columnWidth),
            height: span(frame.height, cell: rowHeight)
        )
    }

    /// The height the grid needs to show every frame.
    func contentHeight(for frames: some Sequence<GridFrame>) -> CGFloat {
        let rows = frames.map(\.maxY).max() ?? 0
        return span(rows, cell: rowHeight)
    }

    /// The cell whose top-left corner is nearest to `point` (clamped to the first column and row; columns also to
    /// the last one). A dragged panel's top-left snaps to this cell.
    func nearestCell(to point: CGPoint) -> (column: Int, row: Int) {
        let column = columnPitch > 0 ? Int((point.x / columnPitch).rounded()) : 0
        let row = rowPitch > 0 ? Int((point.y / rowPitch).rounded()) : 0
        return (min(max(0, column), columns - 1), max(0, row))
    }

    /// Where a move drag of `origin` by `translation` lands: the nearest cell to the dragged top-left, clamped to
    /// the grid by `GridLayout.clamped` (minimum 2×2, inside the columns).
    func moveTarget(from origin: GridFrame, translation: CGSize) -> GridFrame {
        let start = rect(for: origin).origin
        let cell = nearestCell(to: CGPoint(x: start.x + translation.width, y: start.y + translation.height))
        let target = GridFrame(x: cell.column, y: cell.row, width: origin.width, height: origin.height)
        return GridLayout.clamped(target, columns: columns)
    }

    /// The size a resize drag of `origin` by `translation` asks for, in whole columns and rows, at least 2×2 and
    /// no wider than the columns right of `origin.x`.
    func resizeTarget(from origin: GridFrame, translation: CGSize) -> (width: Int, height: Int) {
        let dw = columnPitch > 0 ? Int((translation.width / columnPitch).rounded()) : 0
        let dh = rowPitch > 0 ? Int((translation.height / rowPitch).rounded()) : 0
        let available = max(GridLayout.minimumWidth, columns - origin.x)
        return (
            max(GridLayout.minimumWidth, min(origin.width + dw, available)),
            max(GridLayout.minimumHeight, origin.height + dh)
        )
    }

    /// The live rectangle of a panel under the pointer: a move follows the pointer, a resize follows it from the
    /// fixed top-left, never smaller than the 2×2 minimum.
    func liveRect(for session: GridDragSession) -> CGRect {
        let base = rect(for: session.origin)
        switch session.kind {
        case .move:
            return base.offsetBy(dx: session.translation.width, dy: session.translation.height)
        case .resize:
            let minimum = rect(for: GridFrame(
                x: 0,
                y: 0,
                width: GridLayout.minimumWidth,
                height: GridLayout.minimumHeight
            ))
            return CGRect(
                x: base.minX,
                y: base.minY,
                width: min(
                    max(minimum.width, base.width + session.translation.width),
                    max(minimum.width, width - base.minX)
                ),
                height: max(minimum.height, base.height + session.translation.height)
            )
        }
    }

    private func span(_ cells: Int, cell: CGFloat) -> CGFloat {
        guard cells > 0 else { return 0 }
        return CGFloat(cells) * cell + CGFloat(cells - 1) * gutter
    }
}

/// What a finished drag writes to the document: one call, one undo entry.
enum GridCommit: Equatable {
    case move(Panel.ID, GridFrame)
    case resize(Panel.ID, width: Int, height: Int)
}

/// One drag of a panel's grip (move) or corner handle (resize), from the first pointer event to the drop.
struct GridDragSession: Equatable {
    enum Kind: Equatable {
        case move
        case resize
    }

    let id: Panel.ID
    let kind: Kind
    /// The panel's frame when the drag began.
    let origin: GridFrame
    /// The pointer's translation since the drag began, in points.
    private(set) var translation: CGSize = .zero
    /// The frame the pointer asks for (move: the snapped cell; resize: the origin with the snapped size).
    private(set) var target: GridFrame
    /// Every panel's frame if the drag ended now: `GridLayout.place` / `GridLayout.resize` on a copy.
    private(set) var preview: [Panel.ID: GridFrame]

    init?(id: Panel.ID, kind: Kind, panels: [Panel]) {
        guard let frame = panels.first(where: { $0.id == id })?.frame else { return nil }
        self.id = id
        self.kind = kind
        origin = frame
        target = frame
        preview = Dictionary(uniqueKeysWithValues: panels.map { ($0.id, $0.frame) })
    }

    /// Follows the pointer. The layout is recomputed only when the target cell changes, so a pointer event inside
    /// the same cell costs nothing beyond the translation; returns whether the target changed.
    @discardableResult
    mutating func update(translation: CGSize, panels: [Panel], geometry: GridGeometry) -> Bool {
        self.translation = translation
        let next: GridFrame
        switch kind {
        case .move:
            next = geometry.moveTarget(from: origin, translation: translation)
        case .resize:
            let size = geometry.resizeTarget(from: origin, translation: translation)
            next = GridFrame(x: origin.x, y: origin.y, width: size.width, height: size.height)
        }
        guard next != target else { return false }
        target = next
        preview = layout(for: next, panels: panels, columns: geometry.columns)
        return true
    }

    /// Where the dragged panel lands (the ghost): its frame in the preview, after float-up.
    var landing: GridFrame {
        preview[id] ?? target
    }

    /// The document call for the drop, or `nil` when the target is where the panel started.
    var commit: GridCommit? {
        guard target != origin else { return nil }
        switch kind {
        case .move: return .move(id, target)
        case .resize: return .resize(id, width: target.width, height: target.height)
        }
    }

    /// The layout the document would produce for a drop at `target` (`DashboardDocument.movePanel` /
    /// `resizePanel`), computed on a copy of `panels`.
    func layout(for target: GridFrame, panels: [Panel], columns: Int) -> [Panel.ID: GridFrame] {
        let placed: [Panel] = if target == origin {
            panels
        } else if kind == .move {
            GridLayout.place(id, at: target, in: panels, columns: columns)
        } else {
            GridLayout.resize(id, width: target.width, height: target.height, in: panels, columns: columns)
        }
        return Dictionary(uniqueKeysWithValues: placed.map { ($0.id, $0.frame) })
    }
}

/// The keys the focused grid handles (D-64).
enum GridKey: Equatable {
    case left, right, up, down, returnKey, delete, escape
    /// ⌘D (D-120).
    case duplicate
}

/// What a key does to the grid: arrows move and ⇧-arrows resize the selected panel by one cell in Edit layout,
/// ↩ opens its editor, ⌫ asks to delete it, ⎋ clears the selection, ⌘D duplicates it (D-120; the copy becomes the
/// selection, in either mode).
enum GridKeyCommand: Equatable {
    case nudge(dx: Int, dy: Int)
    case grow(dw: Int, dh: Int)
    case open
    case requestDelete
    case deselect
    case duplicate

    /// `nil` when the key does nothing (no selection, or an arrow outside Edit layout); the press then passes on.
    static func resolve(_ key: GridKey, shift: Bool, isEditingLayout: Bool, hasSelection: Bool) -> GridKeyCommand? {
        guard hasSelection else { return nil }
        switch key {
        case .returnKey: return .open
        case .delete: return .requestDelete
        case .escape: return .deselect
        case .duplicate: return .duplicate
        case .left, .right, .up, .down:
            guard isEditingLayout else { return nil }
            let (dx, dy) = delta(key)
            return shift ? .grow(dw: dx, dh: dy) : .nudge(dx: dx, dy: dy)
        }
    }

    static func delta(_ key: GridKey) -> (Int, Int) {
        switch key {
        case .left: (-1, 0)
        case .right: (1, 0)
        case .up: (0, -1)
        case .down: (0, 1)
        case .returnKey, .delete, .escape, .duplicate: (0, 0)
        }
    }
}

/// The pending "Delete panel “Title”?" alert (D-64).
struct GridDeleteConfirmation: Identifiable, Equatable {
    let id: Panel.ID
    let title: String

    @MainActor
    init?(_ id: Panel.ID, in panels: [Panel]) {
        guard let panel = panels.first(where: { $0.id == id }) else { return nil }
        self.id = id
        title = "Delete panel “\(GridAccessibility.displayTitle(panel))”?"
    }
}

/// A VoiceOver "Move …" action and the nudge it sends.
struct GridMoveAction: Equatable {
    let name: String
    let dx: Int
    let dy: Int
}

/// VoiceOver wording for a grid cell.
@MainActor
enum GridAccessibility {
    /// "Move left/right/up/down" actions in Edit layout, with the nudge each one sends.
    static let moveActions: [GridMoveAction] = [
        GridMoveAction(name: "Move left", dx: -1, dy: 0), GridMoveAction(name: "Move right", dx: 1, dy: 0),
        GridMoveAction(name: "Move up", dx: 0, dy: -1), GridMoveAction(name: "Move down", dx: 0, dy: 1),
    ]

    static func displayTitle(_ panel: Panel) -> String {
        panel.title.isEmpty ? DashboardDocument.untitledPanel : panel.title
    }

    /// "Title, columns 1 to 6" (one-based, inclusive).
    static func label(_ panel: Panel) -> String {
        "\(displayTitle(panel)), columns \(panel.frame.x + 1) to \(panel.frame.maxX)"
    }
}
