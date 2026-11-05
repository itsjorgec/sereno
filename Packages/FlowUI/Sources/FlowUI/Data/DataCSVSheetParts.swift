// DataCSVSheetParts — the CSV half of Add table (D-74), split from `DataSheets.swift`: the draft (counts, the
// inferred columns with editable names and types, a 20-row preview, the cells that block Create), the columns
// list, the preview grid and the sheet heights they and the Import sheet share (`DataSheetLayout`).

import FlowStore
import SwiftUI

/// The CSV half of Add table (D-74): row and column counts, the inferred columns with editable names and types,
/// a 20-row preview and the cells that block Create.
struct DataCSVDraft: View {
    @Bindable var csv: CSVImportModel

    var body: some View {
        Text(csv.isValidating ? "\(csv.summary) · checking…" : csv.summary)
            .font(DesignTokens.Typography.subtitle)
            .foregroundStyle(DesignTokens.Colors.textSecondary)
        DataPopoverTitle("Columns")
        CSVColumnsList(csv: csv)
        DataPopoverTitle("Preview")
        DataCSVPreviewGrid(columns: csv.columns, rows: csv.previewRows)
        if csv.problemCount > 0 {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) {
                FieldMessageText(text: csv.problemCount == 1
                    ? "1 cell does not match its column type. Change the type back, or fix the file."
                    : "\(DataFormat.count(csv.problemCount)) cells do not match their column type. Change the type "
                    + "back, or fix the file.")
                ForEach(csv.problems, id: \.self) { FieldMessageText(text: $0.description) }
                if csv.problemCount > csv.problems.count {
                    FieldMessageText(text: "…and \(DataFormat.count(csv.problemCount - csv.problems.count)) more.")
                }
            }
        }
    }
}

/// Heights of the Add table and Import sheets' lists and bodies. Every list gets an explicit height from its item
/// count: a `ScrollView` or lazy stack capped only by `maxHeight` inside a sheet measures as its padding and
/// renders empty (CSV sheet, 2026-11-04; the SQL popover's `listHeight`, 2026-10-31).
enum DataSheetLayout {
    /// Column rows shown in the CSV columns list before it scrolls.
    static let maxColumnRows = 12
    /// One preview row, header or cell: `table.dgrid th { height: 26px }`.
    static let previewRowHeight = DataMetrics.headerHeight
    /// The Import preview's header: the column name over its type popup.
    static let importHeaderHeight = DataMetrics.headerHeight + DesignTokens.Metrics.rowHeight

    /// A preview grid's height: the header plus up to ``DataMetrics/importPreviewRows`` rows; hairlines are
    /// overlays and add nothing. The grid scrolls only horizontally.
    static func previewHeight(rows: Int, headerHeight: CGFloat = previewRowHeight) -> CGFloat {
        headerHeight + CGFloat(min(max(rows, 0), DataMetrics.importPreviewRows)) * previewRowHeight
    }

    /// The tallest a sheet body may be in a window `windowHeight` tall: the window less `sp6` above and below,
    /// the sheet's padding, its title and footer rows and the gaps between them; never negative.
    static func bodyMaxHeight(windowHeight: CGFloat) -> CGFloat {
        let chrome = 2 * DesignTokens.Spacing.sp6 + 2 * DesignTokens.Spacing.sp5 + 2 * DesignTokens.Spacing.sp3
            + 2 * DesignTokens.Metrics.rowHeight
        return max(0, windowHeight - chrome)
    }
}

/// The CSV file's inferred columns: name field, type popup and examples, one fixed-height row each, with a
/// one-line row under a column whose name is unusable. Up to ``DataSheetLayout/maxColumnRows`` rows show in a
/// plain stack; past that the list scrolls inside an explicit height.
struct CSVColumnsList: View {
    @Bindable var csv: CSVImportModel

    /// The height for `count` rows (columns plus name-problem lines), `sp1` apart, at most the visible maximum.
    static func height(count: Int) -> CGFloat {
        let visible = CGFloat(min(max(count, 0), DataSheetLayout.maxColumnRows))
        return visible * DesignTokens.Metrics.rowHeight + max(visible - 1, 0) * DesignTokens.Spacing.sp1
    }

    private var rowCount: Int {
        csv.columns.count + csv.columns.count { csv.nameProblem(of: $0) != nil }
    }

    var body: some View {
        if rowCount <= DataSheetLayout.maxColumnRows {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) { rows }
                .frame(height: Self.height(count: rowCount), alignment: .top)
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: DesignTokens.Spacing.sp1) { rows }
            }
            .frame(height: Self.height(count: rowCount))
        }
    }

    private var rows: some View {
        ForEach($csv.columns) { $column in
            HStack(spacing: DesignTokens.Spacing.sp2) {
                RoundedTextField("column", text: $column.name, monospaced: true)
                    .frame(width: DesignTokens.Metrics.sheetWidth * 0.45)
                PopupButton(
                    selection: Binding(get: { column.type }, set: {
                        if let type = $0 {
                            csv.setType(type, for: column.id)
                        }
                    }),
                    items: ColumnType.allCases.map { PopupItem($0, title: $0.rawValue) },
                    accessibilityLabel: "Type of \(column.name)"
                )
                .frame(width: DesignTokens.Metrics.rowHeight * 4)
                Text(Self.examples(column))
                    .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM))
                    .foregroundStyle(DesignTokens.Colors.textTertiary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: DesignTokens.Metrics.rowHeight)
            if let problem = csv.nameProblem(of: column) {
                FieldMessageText(text: problem)
                    .lineLimit(1)
                    .frame(height: DesignTokens.Metrics.rowHeight, alignment: .leading)
            }
        }
    }

    private static func examples(_ column: InferredColumn) -> String {
        var text = column.examples.isEmpty ? "all empty" : "e.g. " + column.examples.joined(separator: ", ")
        if column.nullable, !column.examples.isEmpty {
            text += " · some empty"
        }
        return text
    }
}

/// The first rows of a CSV file as written, one monospaced cell per column; empty cells read NULL.
struct DataCSVPreviewGrid: View {
    let columns: [InferredColumn]
    let rows: [[String]]

    /// The grid's height for `rows` preview rows, header included.
    static func height(rows: Int) -> CGFloat {
        DataSheetLayout.previewHeight(rows: rows)
    }

    private var cellWidth: CGFloat {
        DataMetrics.defaultWidth(for: .text, name: "")
    }

    var body: some View {
        ScrollView(.horizontal) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(columns) { column in
                        Text(column.name)
                            .font(DesignTokens.Typography.mono(DesignTokens.Typography.fsSM).weight(.semibold))
                            .lineLimit(1)
                            .padding(DesignTokens.Spacing.sp1)
                            .frame(width: cellWidth, alignment: .leading)
                    }
                }
                .frame(height: DataSheetLayout.previewRowHeight)
                .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
                ForEach(rows.prefix(DataMetrics.importPreviewRows).indices, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(columns) { column in
                            let cell = column.index < rows[row].count ? rows[row][column.index] : ""
                            let empty = cell.trimmingCharacters(in: .whitespaces).isEmpty
                            Text(empty ? "NULL" : cell.replacingOccurrences(of: "\n", with: " "))
                                .font(DesignTokens.Typography.mono(DataMetrics.monoSize))
                                .foregroundStyle(empty ? DesignTokens.Colors.textTertiary : DesignTokens.Colors
                                    .textPrimary)
                                .lineLimit(1)
                                .padding(.horizontal, DesignTokens.Spacing.sp1)
                                .padding(.vertical, DataDensity.compact.verticalPadding)
                                .frame(width: cellWidth, alignment: .leading)
                        }
                    }
                    .frame(height: DataSheetLayout.previewRowHeight)
                    .overlay(alignment: .bottom) { DesignTokens.Colors.border.frame(height: 1) }
                }
                Spacer(minLength: 0)
            }
        }
        .frame(height: Self.height(rows: rows.count))
        .background(DesignTokens.Colors.surfaceSunken, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.panel))
    }
}

#Preview("Add table — from CSV") {
    let csv = CSVImportModel()
    csv.load(text: "room,humidity,open\nattic,41.5,yes\nhall,,no\ncellar,63,no\n", fileName: "Humidity Log.csv")
    return VStack(alignment: .leading, spacing: DesignTokens.Spacing.sp3) { DataCSVDraft(csv: csv) }
        .padding(DesignTokens.Spacing.sp5)
        .frame(width: DesignTokens.Metrics.sheetWidth * 2)
        .background(DesignTokens.Colors.surface)
}
