// DashboardListHostedTests — the Dashboards list on `SectionGrid` (D-106), hosted offscreen (`SectionTableHost`): it
// draws its rows, a selection redraws the rows whose selection changed, a sort reorders without redrawing a row, one
// dashboard changing redraws its row only, and the empty state replaces the rows.

#if canImport(AppKit) && DEBUG
    import FlowEngine
    import FlowServices
    @testable import FlowUI
    import Foundation
    import Testing

    /// Part of the serialized section-grid suite: every hosted suite counts bodies through the one global probe.
    extension SectionGridInvalidationTests {
        private func dashboardList(_ dashboards: [Dashboard]) async -> DashboardListModel {
            let model = DashboardListModel(store: InMemoryDashboardStore(dashboards: dashboards))
            // A fixed clock a day after the store's epoch: "Last updated" must not move between two measurements.
            let now = InMemoryDashboardStore.epoch.addingTimeInterval(86400)
            model.now = { now }
            await model.load()
            return model
        }

        private static let three = [
            Dashboard(slug: "attic", name: "Attic"),
            Dashboard(slug: "energy", name: "Energy", description: "Plugs"),
            Dashboard(slug: "garden", name: "Garden"),
        ]

        @Test("Dashboards list: rows draw; a selection redraws the rows it changes")
        func dashboardRowsAndSelection() async {
            let model = await dashboardList(Self.three)
            SectionGridProbe.reset()
            let hosted = SectionTableHost(DashboardListView(model: model, onOpen: { _ in }))
            defer { hosted.close() }
            await hosted.settle()
            #expect(SectionGridProbe.rows >= 3, "dashboards drew: \(SectionGridProbe.rows)")
            let selected = await hosted.count { model.selection = "energy" }
            #expect(selected == 1, "\(selected)")
            let moved = await hosted.count { model.selection = "garden" }
            #expect(moved >= 1 && moved <= 2, "\(moved)")
        }

        @Test("Dashboards list: a sort from the header binding reorders without redrawing a row")
        func dashboardSort() async {
            let model = await dashboardList(Self.three)
            let hosted = SectionTableHost(DashboardListView(model: model, onOpen: { _ in }))
            defer { hosted.close() }
            let redrawn = await hosted.count { model.sort = .init(column: .name, ascending: false) }
            #expect(redrawn == 0, "\(redrawn)")
            // Home is seeded on the first load.
            #expect(model.rows.map(\.id.rawValue) == ["home", "garden", "energy", "attic"])
        }

        @Test("Dashboards list: one dashboard renamed redraws its row only; an equal reload redraws none")
        func dashboardOneRow() async throws {
            let model = await dashboardList(Self.three)
            let hosted = SectionTableHost(DashboardListView(model: model, onOpen: { _ in }))
            defer { hosted.close() }
            let renamed = try await hosted.count { try await model.rename("energy", to: "Energy use") }
            #expect(renamed == 1, "\(renamed)")
            let unchanged = await hosted.count { await model.load() }
            #expect(unchanged == 0, "\(unchanged)")
        }

        @Test("Dashboards list: no dashboards, the empty state, no rows")
        func dashboardEmpty() async {
            let model = DashboardListModel(store: InMemoryDashboardStore(), defaults: nil)
            await model.load()
            _ = try? await model.delete(Dashboard.homeSlug)
            SectionGridProbe.reset()
            let hosted = SectionTableHost(DashboardListView(model: model, onOpen: { _ in }))
            defer { hosted.close() }
            await hosted.settle()
            #expect(model.summaries.isEmpty)
            #expect(SectionGridProbe.rows == 0)
            #expect(SectionGridProbe.grids > 0, "the grid (header and overlay) drew")
        }
    }
#endif
