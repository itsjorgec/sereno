// DashboardListSortTests — the Dashboards list's order and its header mapping (D-72, D-102).

import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Dashboards list sort")
struct DashboardListSortTests {
    private typealias Column = DashboardListModel.Column

    private static func summary(
        _ slug: Slug, _ name: String, panels: Int, updated: TimeInterval, _ text: String?
    ) -> DashboardSummary {
        DashboardSummary(
            slug: slug, name: name, description: text, panelCount: panels,
            updatedAt: Date(timeIntervalSince1970: updated)
        )
    }

    /// `energy` and `home` tie on Panels and Last updated; `zeta` has a blank description.
    private let summaries = [
        summary("zeta", "Zeta", panels: 1, updated: 30, "  "),
        summary("home", "Home", panels: 4, updated: 20, "Humidity"),
        summary("energy", "energy", panels: 4, updated: 20, "Plugs"),
        summary("attic", "Attic", panels: 0, updated: 10, nil),
    ]

    private func slugs(_ column: Column, ascending: Bool) -> [String] {
        DashboardListModel.sorted(summaries, by: .init(column: column, ascending: ascending)).map(\.slug.rawValue)
    }

    @Test("Name: case-insensitive, both directions")
    func name() {
        #expect(slugs(.name, ascending: true) == ["attic", "energy", "home", "zeta"])
        #expect(slugs(.name, ascending: false) == ["zeta", "home", "energy", "attic"])
    }

    @Test("Panels and Last updated: ties by name in both directions")
    func panelsAndUpdated() {
        #expect(slugs(.panels, ascending: true) == ["attic", "zeta", "energy", "home"])
        #expect(slugs(.panels, ascending: false) == ["energy", "home", "zeta", "attic"])
        #expect(slugs(.updated, ascending: true) == ["attic", "energy", "home", "zeta"])
        #expect(slugs(.updated, ascending: false) == ["zeta", "energy", "home", "attic"])
    }

    @Test("Description: written ones in order, empty and blank last when ascending")
    func description() {
        #expect(slugs(.description, ascending: true) == ["home", "energy", "attic", "zeta"])
        #expect(slugs(.description, ascending: false) == ["attic", "zeta", "energy", "home"])
    }

    @Test("every column id maps to the model's sort and its filter column and back, in both directions")
    @MainActor func gridSortMapping() {
        for column in Column.allCases {
            for ascending in [true, false] {
                let sort = DashboardListModel.Sort(column: column, ascending: ascending)
                let grid = DashboardListGrid.gridSort(sort)
                #expect(grid == SectionGridSort(column: column.rawValue, ascending: ascending))
                #expect(DashboardListGrid.listSort(grid) == sort)
            }
            #expect(DashboardListGrid.filterColumn(for: column.rawValue)?.title == column.title)
        }
        #expect(DashboardListGrid.listSort(SectionGridSort(column: "slug")) == nil)
        #expect(DashboardListGrid.columns.map(\.id) == Column.allCases.map(\.rawValue))
        #expect(DashboardListGrid.columns.filter { $0.alignment == .numeric }.map(\.id) == [Column.panels.rawValue])
    }

    @Test("a row is a complete value: panels, last updated at the list's clock, a blank description as —")
    func rowValues() {
        let now = Date(timeIntervalSince1970: 30 + 120)
        let rows = summaries.map { DashboardListRow($0, now: now) }
        #expect(rows.map(\.descriptionText) == ["—", "Humidity", "Plugs", "—"])
        #expect(rows[1].panelsText == "4")
        #expect(rows[0].updatedText == DataFormat.relative(Date(timeIntervalSince1970: 30), now: now))
        #expect(rows[1].id == "home")
        #expect(summaries.map { DashboardListRow($0, now: now) } == rows)
        #expect(DashboardListRow(summaries[0], now: now.addingTimeInterval(7200)) != rows[0])
    }
}
