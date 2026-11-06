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

    @Test("every column maps to its header comparator and back, in both directions")
    func comparatorMapping() {
        for column in Column.allCases {
            for ascending in [true, false] {
                let comparator = DashboardListView.comparator(for: column, ascending: ascending)
                #expect(DashboardListView.column(for: comparator.keyPath) == column)
                #expect(comparator.order == (ascending ? .forward : .reverse))
            }
        }
        #expect(DashboardListView.column(for: \DashboardSummary.slug) == nil)
    }
}
