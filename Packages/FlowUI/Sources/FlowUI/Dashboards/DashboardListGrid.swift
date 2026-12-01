// DashboardListGrid — the Dashboards list's row value and columns on `SectionGrid` (D-106), and the one mapping between
// a column id, the model's sort (`DashboardListModel.Sort`) and the D-103 filter column of the same id
// (`DashboardListModel.Column.rawValue` is all three).

import FlowEngine
import FlowServices
import SwiftUI

/// One row of the Dashboards list: the summary and the text its cells show, "Last updated" worked out at the list's
/// `now`. A complete value: `SectionGrid` skips a row while it is equal.
struct DashboardListRow: Identifiable, Equatable {
    let summary: DashboardSummary
    let panelsText: String
    let updatedText: String
    /// The description, or "—" when it is blank.
    let descriptionText: String
    /// Whether the name is followed by the "All homes" tag (D-160): an All-homes dashboard while homes show.
    let tagsAllHomes: Bool

    var id: Slug {
        summary.slug
    }

    init(_ summary: DashboardSummary, now: Date, tagsAllHomes: Bool = false) {
        self.summary = summary
        self.tagsAllHomes = tagsAllHomes && summary.homeID == nil
        panelsText = DataFormat.count(summary.panelCount)
        updatedText = DataFormat.relative(summary.updatedAt, now: now)
        descriptionText = summary.descriptionKey.isEmpty ? "—" : summary.descriptionKey
    }
}

enum DashboardListGrid {
    typealias Column = DashboardListModel.Column

    // MARK: Column mapping (column id = sort column = `TableFilterColumn.id`)

    /// The header's sort for the model's sort.
    static func gridSort(_ sort: DashboardListModel.Sort) -> SectionGridSort {
        SectionGridSort(column: sort.column.rawValue, ascending: sort.ascending)
    }

    /// The model's sort for a header click; `nil` for a column id the list does not have.
    static func listSort(_ grid: SectionGridSort) -> DashboardListModel.Sort? {
        guard let column = Column(rawValue: grid.column) else { return nil }
        return DashboardListModel.Sort(column: column, ascending: grid.ascending)
    }

    /// The D-103 filter column behind a header (D-106's header menu filters through it).
    static func filterColumn(for columnID: String) -> TableFilterColumn? {
        DashboardListModel.filterColumns.first { $0.id == columnID }
    }

    // MARK: Columns

    private typealias Widths = DesignTokens.Metrics.DashboardListColumns

    /// Name · Panels · Last updated · Description (DESIGN §14.1). Every cell reads its row only.
    @MainActor static let columns: [SectionGridColumn<DashboardListRow>] = [
        SectionGridColumn(
            Column.name.title, id: Column.name.rawValue, width: (Widths.nameMin, Widths.nameIdeal)
        ) { row in
            if row.tagsAllHomes {
                HStack(spacing: DesignTokens.Spacing.sp1) {
                    SectionGridText(row.summary.name, style: .primary)
                    BadgePill(DashboardListModel.allHomesTitle)
                        .accessibilityLabel(DashboardListModel.allHomesTitle)
                }
            } else {
                SectionGridText(row.summary.name, style: .primary)
            }
        },
        SectionGridColumn(
            Column.panels.title, id: Column.panels.rawValue, width: (Widths.panelsMin, Widths.panelsIdeal),
            alignment: .numeric
        ) { row in
            SectionGridText(row.panelsText, isNumeric: true)
        },
        SectionGridColumn(
            Column.updated.title, id: Column.updated.rawValue, width: (Widths.updatedMin, Widths.updatedIdeal)
        ) { row in
            SectionGridText(row.updatedText)
        },
        SectionGridColumn(
            Column.description.title, id: Column.description.rawValue,
            width: (Widths.descriptionMin, Widths.descriptionIdeal)
        ) { row in
            SectionGridText(row.descriptionText)
        },
    ]
}
