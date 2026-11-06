// SectionGridWidths — how `SectionGrid` shares its width between columns, the way the system table did: each column
// starts at its ideal width (or the width the user dragged it to), the columns the user has not sized stretch or
// shrink together to fill the table, never below their minimum; when even the minimums do not fit, the table is wider
// than its pane and scrolls sideways. Pure, so the rule is tested without a view.

import CoreGraphics

enum SectionGridWidths {
    /// One column's width rule.
    struct Spec: Sendable, Hashable {
        let id: String
        let min: CGFloat
        let ideal: CGFloat
    }

    /// Widths for `columns` (visible ones only, in order) in `available` points of column space.
    /// - Parameter overrides: widths the user dragged, by column id; such a column keeps its width (never below its
    ///   minimum) and the others flex around it. When every column has one, the last absorbs what is left over.
    static func resolve(_ columns: [Spec], available: CGFloat, overrides: [String: CGFloat] = [:]) -> [CGFloat] {
        guard !columns.isEmpty else { return [] }
        let fixed: [CGFloat?] = columns.map { column in overrides[column.id].map { max(column.min, $0) } }
        let flexIndices = columns.indices.filter { fixed[$0] == nil }
        let fixedTotal = fixed.compactMap(\.self).reduce(0, +)
        var widths = columns.indices.map { fixed[$0] ?? columns[$0].ideal }
        let room = max(0, available - fixedTotal)

        guard !flexIndices.isEmpty else {
            // Every column was sized by hand: the last one fills a wider table.
            let total = widths.reduce(0, +)
            if total < available, let last = widths.indices.last {
                widths[last] += available - total
            }
            return widths
        }
        let idealTotal = flexIndices.reduce(0) { $0 + columns[$1].ideal }
        let minTotal = flexIndices.reduce(0) { $0 + columns[$1].min }
        if room >= idealTotal {
            // Wider than the ideals: every flexible column grows in proportion to its ideal.
            let scale = idealTotal > 0 ? room / idealTotal : 0
            for index in flexIndices {
                widths[index] = columns[index].ideal * scale
            }
        } else if room > minTotal {
            // Between the minimums and the ideals: each gives up its slack in proportion.
            let slack = idealTotal - minTotal
            let give = slack > 0 ? (idealTotal - room) / slack : 0
            for index in flexIndices {
                let column = columns[index]
                widths[index] = column.ideal - (column.ideal - column.min) * give
            }
        } else {
            for index in flexIndices {
                widths[index] = columns[index].min
            }
        }
        return widths
    }

    /// The width a resize drag asks for, never below the column's minimum.
    static func dragged(_ spec: Spec, to width: CGFloat) -> CGFloat {
        max(spec.min, width.rounded())
    }

    /// Points the row chrome takes outside the columns: the leading inset before the first column's cell padding and
    /// the trailing row inset (`DataGridCellChrome`).
    static var chromeWidth: CGFloat {
        DesignTokens.Metrics.TableLook.leadingInset - DesignTokens.Spacing.sp2 + DesignTokens.Metrics.TableLook.rowInset
    }
}

/// One visible column as every row lays it out; built once per grid evaluation, compared by value.
struct SectionGridColumnLayout: Equatable, Identifiable {
    let id: String
    let width: CGFloat
    let alignment: SectionGridAlignment
    let isFirst: Bool
    let isLast: Bool

    /// The layout of `columns` (hidden ones left out) in a table `tableWidth` points wide.
    static func layout(
        _ specs: [SectionGridWidths.Spec], alignments: [SectionGridAlignment], tableWidth: CGFloat,
        overrides: [String: CGFloat]
    ) -> [SectionGridColumnLayout] {
        let widths = SectionGridWidths.resolve(
            specs, available: tableWidth - SectionGridWidths.chromeWidth, overrides: overrides
        )
        return specs.indices.map { index in
            SectionGridColumnLayout(
                id: specs[index].id, width: widths[index], alignment: alignments[index],
                isFirst: index == 0, isLast: index == specs.count - 1
            )
        }
    }
}
