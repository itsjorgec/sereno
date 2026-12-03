// DataGridLiveState — the grid state that changes many times a second, kept out of `DataGrid.body` so a change
// rebuilds only the views that draw it (2026-11-06: with it in `@State` on the grid, every pointer move across a
// row and every horizontal scroll tick re-evaluated all the materialised rows of a 500-row page).
//
// - `DataGridScrollX`: how far the grid is scrolled sideways. Read only by the frozen column's slots
//   (`DataGridFrozenSlot`) and the empty-state line (`DataGridScrollFollower`).
// - `DataGridHeaderHover`: the header cell under the pointer, one flag per column, read only by that column's menu
//   button (D-106).
// - `DataGridHover`: the row under the pointer, as one `DataGridHotFlag` per row (the device picker's pattern,
//   `Controls/Fields/DevicePickerHighlight.swift`). A row reads its own flag, and only when it has a JSON cell (the
//   hover shows that cell's Copy JSON), so a hover change touches at most the two rows it moves between.

import Observation
import SwiftUI

/// How far the grid is scrolled sideways; written by the scroll view, read by the frozen column only.
@MainActor
@Observable
final class DataGridScrollX {
    private(set) var x: CGFloat = 0

    func set(_ value: CGFloat) {
        if value != x {
            x = value
        }
    }
}

/// One row's "pointer is over me" flag.
@MainActor
@Observable
final class DataGridHotFlag {
    fileprivate(set) var isHot = false
}

/// The row under the pointer, published per row so only the rows it leaves and enters redraw.
@MainActor
final class DataGridHover {
    private(set) var current: DataGridRowKey?
    private var flags: [DataGridRowKey: DataGridHotFlag] = [:]
    /// Flags of rows no longer shown are dropped past this many (a long session paging through a big table).
    private static let flagLimit = 4000

    func flag(_ key: DataGridRowKey) -> DataGridHotFlag {
        if let flag = flags[key] {
            return flag
        }
        if flags.count >= Self.flagLimit {
            flags = flags.filter { $0.key == current }
        }
        let flag = DataGridHotFlag()
        flag.isHot = key == current
        flags[key] = flag
        return flag
    }

    /// The pointer entered (`inside`) or left the row `key`.
    func pointer(_ inside: Bool, over key: DataGridRowKey) {
        if inside {
            set(key)
        } else if current == key {
            set(nil)
        }
    }

    func set(_ key: DataGridRowKey?) {
        guard key != current else { return }
        if let old = current {
            flags[old]?.isHot = false
        }
        current = key
        if let key {
            flags[key]?.isHot = true
        }
    }
}

/// The header cell under the pointer (D-106: its menu button shows), one `DataGridHotFlag` per column, so a hover
/// redraws the two header buttons it moves between and nothing else.
@MainActor
final class DataGridHeaderHover {
    private(set) var current: String?
    private var flags: [String: DataGridHotFlag] = [:]

    func flag(_ column: String) -> DataGridHotFlag {
        if let flag = flags[column] {
            return flag
        }
        let flag = DataGridHotFlag()
        flag.isHot = column == current
        flags[column] = flag
        return flag
    }

    /// The pointer entered (`inside`) or left the header cell of `column`.
    func pointer(_ inside: Bool, over column: String) {
        if inside {
            set(column)
        } else if current == column {
            set(nil)
        }
    }

    func set(_ column: String?) {
        guard column != current else { return }
        if let old = current {
            flags[old]?.isHot = false
        }
        current = column
        if let column {
            flags[column]?.isHot = true
        }
    }
}

/// A frozen cell (the pinned `id`): opaque, offset by the horizontal scroll so it stays at the leading edge, its
/// trailing edge drawn while the grid is scrolled sideways. Only this slot reads the scroll position.
struct DataGridFrozenSlot<Content: View>: View {
    let scroll: DataGridScrollX
    let isFirst: Bool
    let isLast: Bool
    var isSelected = false
    var showsSeparator = true
    let content: Content

    var body: some View {
        #if DEBUG
            let _ = DataGridProbe.frozenSlot() // swiftlint:disable:this redundant_discardable_let
        #endif
        let x = scroll.x
        content
            .dataGridCellChrome(
                isFirst: isFirst, isLast: isLast, isSelected: isSelected, isFrozen: true,
                showsFrozenEdge: x > 0, showsSeparator: showsSeparator
            )
            // The whole cell takes a right-click (D-141 note 2026-12-02); set before the offset so the shape moves
            // with the cell and never covers the column scrolled under its resting place.
            .contentShape(Rectangle())
            .offset(x: x)
    }
}

/// Keeps its content at the viewport's leading edge while the grid scrolls sideways (the empty-state line).
struct DataGridScrollFollower<Content: View>: View {
    let scroll: DataGridScrollX
    let content: Content

    var body: some View {
        content.offset(x: scroll.x)
    }
}
