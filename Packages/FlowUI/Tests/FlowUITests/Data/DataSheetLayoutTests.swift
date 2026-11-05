// DataSheetLayoutTests — the Add table and Import sheets give their lists an explicit height from the item count,
// so a sheet never measures them as their padding (the CSV sheet's empty Columns and Preview, 2026-11-04).

import CoreGraphics
@testable import FlowUI
import Testing

@Suite("Data sheet layout")
@MainActor
struct DataSheetLayoutTests {
    private let row = DesignTokens.Metrics.rowHeight
    private let gap = DesignTokens.Spacing.sp1
    private let previewRow = DataSheetLayout.previewRowHeight

    @Test("no columns take no height")
    func columnsEmpty() {
        #expect(CSVColumnsList.height(count: 0) == 0)
    }

    @Test("one column is one row")
    func columnsOne() {
        #expect(CSVColumnsList.height(count: 1) == row)
    }

    @Test("twelve columns fill the visible maximum")
    func columnsTwelve() {
        #expect(CSVColumnsList.height(count: 12) == 12 * row + 11 * gap)
    }

    @Test("past twelve columns the height stays at the maximum and the list scrolls")
    func columnsMany() {
        #expect(CSVColumnsList.height(count: 13) == CSVColumnsList.height(count: 12))
        #expect(CSVColumnsList.height(count: 200) == CSVColumnsList.height(count: 12))
    }

    @Test("a negative count is treated as none")
    func columnsNegative() {
        #expect(CSVColumnsList.height(count: -1) == 0)
    }

    @Test("an empty preview is the header row")
    func previewEmpty() {
        #expect(DataCSVPreviewGrid.height(rows: 0) == DataMetrics.headerHeight)
    }

    @Test("one preview row adds one row")
    func previewOne() {
        #expect(DataCSVPreviewGrid.height(rows: 1) == DataMetrics.headerHeight + previewRow)
    }

    @Test("twenty preview rows fill the visible maximum")
    func previewTwenty() {
        #expect(DataCSVPreviewGrid.height(rows: 20) == DataMetrics.headerHeight + 20 * previewRow)
    }

    @Test("past twenty rows the preview stays at twenty")
    func previewMany() {
        #expect(DataCSVPreviewGrid.height(rows: 60) == DataCSVPreviewGrid.height(rows: 20))
    }

    @Test("the CSV model keeps exactly the rows the preview shows")
    func previewLimitsAgree() {
        #expect(CSVImportModel.previewLimit == DataMetrics.importPreviewRows)
    }

    @Test("the Import preview shares the helper with its taller header")
    func importPreview() {
        let header = DataSheetLayout.importHeaderHeight
        #expect(DataSheetLayout.previewHeight(rows: 0, headerHeight: header) == header)
        #expect(DataSheetLayout.previewHeight(rows: 1, headerHeight: header) == header + previewRow)
        #expect(DataSheetLayout.previewHeight(rows: 20, headerHeight: header) == header + 20 * previewRow)
        #expect(DataSheetLayout.previewHeight(rows: 21, headerHeight: header) == header + 20 * previewRow)
    }

    @Test("the sheet body leaves room for the window margins and the sheet chrome")
    func bodyMaxHeight() {
        let chrome = 2 * DesignTokens.Spacing.sp6 + 2 * DesignTokens.Spacing.sp5 + 2 * DesignTokens.Spacing.sp3
            + 2 * row
        #expect(DataSheetLayout.bodyMaxHeight(windowHeight: 900) == 900 - chrome)
        #expect(DataSheetLayout.bodyMaxHeight(windowHeight: DesignTokens.Metrics.minimumWindow.height) > 0)
        #expect(DataSheetLayout.bodyMaxHeight(windowHeight: 0) == 0)
    }
}
