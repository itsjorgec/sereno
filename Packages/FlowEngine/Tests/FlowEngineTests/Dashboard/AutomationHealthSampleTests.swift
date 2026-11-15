// AutomationHealthSampleTests — the five "Automation health" sample panels (ADR 0031 §3 note 2026-11-15): ids,
// visualizations, frames, options and the SQL idioms. FlowStore's `AutomationHealthQueryTests` runs the SQL.

import FlowEngine
import Foundation
import Testing

@Suite("Automation health sample panels")
struct AutomationHealthSampleTests {
    @Test("five panels in order, laid out on the 12-column grid, valid as a dashboard")
    func panels() {
        var next: UInt8 = 0
        let panels = Dashboard.automationHealthPanels {
            next += 1
            return panelID(next)
        }
        #expect(panels.map(\.id) == (1 ... 5).map(panelID))
        #expect(panels.map(\.title) == [
            "Failure rate", "Runs per day by Flow", "Run duration by Flow", "Last failures", "Flows silent for a day",
        ])
        #expect(panels.map(\.visualization) == [.stat, .bar, .line, .table, .table])
        // D-124: Failure rate and Flows silent on the first row, the two charts on the second, Last failures below.
        #expect(panels.frames == [
            frame(0, 0, 4, 4), frame(0, 4, 6, 6), frame(6, 4, 6, 6), frame(0, 10, 12, 6), frame(4, 0, 8, 4),
        ])
        #expect(GridLayout.isValid(panels, columns: 12))
        #expect(GridLayout.floatUp(panels) == panels, "already floated up")
        #expect(Dashboard(slug: "health", name: "Automation health", panels: panels).validationIssues().isEmpty)
        #expect(panels.allSatisfy { Panel.isReadQueryShaped($0.sql) })
        #expect(Set(Dashboard.automationHealthPanels().map(\.id)).count == 5)
    }

    @Test("the seeded dashboard: slug, name, Last 7 days, the five panels, valid; ids from makeID in order")
    func dashboard() {
        var next: UInt8 = 0
        let dashboard = Dashboard.automationHealth {
            next += 1
            return panelID(next)
        }
        #expect(dashboard.id == panelID(1))
        #expect(dashboard.panels.map(\.id) == (2 ... 6).map(panelID))
        #expect(dashboard.slug == Dashboard.automationHealthSlug)
        #expect(dashboard.slug.rawValue == "automation_health")
        #expect(dashboard.name == "Automation health")
        #expect(dashboard.description?.isEmpty == false)
        #expect(dashboard.timeRange == .object(["preset": .string("7d")]))
        #expect(dashboard.grid == GridLayout.Config())
        #expect(dashboard.panels.map(\.title) == Dashboard.automationHealthPanels().map(\.title))
        #expect(dashboard.validationIssues().isEmpty)
        #expect(Dashboard.automationHealth().id != Dashboard.automationHealth().id, "a fresh row id per seed")
    }

    @Test("options: a % stat with one decimal, the charts split by Flow")
    func options() {
        let panels = Dashboard.automationHealthPanels()
        #expect(panels[0].options == .stat(StatOptions(unit: "%", decimals: 1)))
        #expect(panels[1].options == .bar(BarOptions(x: "day", y: "runs", seriesBy: "flow")))
        #expect(panels[2].options == .line(LineOptions(x: "bucket", series: ["duration_ms"], seriesBy: "flow")))
        #expect(panels[3].options == .table && panels[4].options == .table)
    }

    @Test("SQL: the run views only; the time range on all but the silent Flows; buckets on the two charts")
    func sql() {
        let panels = Dashboard.automationHealthPanels()
        #expect(panels.prefix(4).allSatisfy { $0.sql.contains("FROM builtin_flow_runs") })
        #expect(panels[4].sql.contains("FROM builtin_flows"))
        #expect(panels.prefix(4).allSatisfy { $0.sql.contains("started_at BETWEEN :from AND :to") })
        #expect(!panels[4].sql.contains(":from") && !panels[4].sql.contains(":to"), "shows No time range")
        #expect(panels.map { $0.sql.contains(":bucket_seconds") } == [false, true, true, false, false])
        #expect(panels[1].sql.contains("max(:bucket_seconds, 86400)"), "never finer than a day")
        #expect(panels[0].sql.contains("status = 'failed'") && panels[0].sql.contains("status <> 'running'"))
        #expect(panels[3].sql.contains("ORDER BY started_at DESC LIMIT 20"))
        #expect(panels[4].sql.contains("trigger_type = 'schedule'") && panels[4].sql.contains("enabled = 1"))
        let names = ["runs ", "action_executions", "FROM flows", "FROM actions"]
        #expect(panels.allSatisfy { panel in names.allSatisfy { !panel.sql.contains($0) } })
    }
}
