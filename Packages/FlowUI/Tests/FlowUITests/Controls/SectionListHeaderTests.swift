// SectionListHeaderTests — the count wording of D-78 and the Dashboards search filter.

import FlowEngine
import FlowServices
@testable import FlowUI
import Foundation
import Testing

@Suite("Section header")
struct SectionListHeaderTests {
    private func text(_ shown: Int, _ total: Int, filtered: Bool = false) -> String {
        SectionCount.text(shown: shown, total: total, singular: "table", plural: "tables", filtered: filtered)
    }

    @Test("count wording: none, one, many")
    func plain() {
        #expect(text(0, 0) == "No tables")
        #expect(text(1, 1) == "1 table")
        #expect(text(5, 5) == "5 tables")
    }

    @Test("M of N only while narrowed")
    func narrowed() {
        #expect(text(2, 5, filtered: true) == "2 of 5 tables")
        #expect(text(0, 5, filtered: true) == "0 of 5 tables")
        #expect(text(1, 1, filtered: true) == "1 of 1 table")
    }

    @Test("a blank search does not narrow")
    func searching() {
        #expect(!SectionCount.isSearching(""))
        #expect(!SectionCount.isSearching("  "))
        #expect(SectionCount.isSearching(" a "))
    }

    private func summary(_ slug: Slug, _ name: String, _ description: String?) -> DashboardSummary {
        DashboardSummary(slug: slug, name: name, description: description, panelCount: 1, updatedAt: Date())
    }

    @Test("Dashboards search matches name or description, case-insensitively")
    func dashboardFilter() {
        let all = [
            summary("home", "Home", nil), summary("energy", "Energy", "Plugs and the heat pump"),
            summary("garden", "Garden", "Humidity outside"),
        ]
        #expect(DashboardListModel.filter(all, search: "").count == 3)
        #expect(DashboardListModel.filter(all, search: "  ").count == 3)
        #expect(DashboardListModel.filter(all, search: "HOME").map(\.slug) == ["home"])
        #expect(DashboardListModel.filter(all, search: "heat").map(\.slug) == ["energy"])
        #expect(DashboardListModel.filter(all, search: "zzz").isEmpty)
    }
}
