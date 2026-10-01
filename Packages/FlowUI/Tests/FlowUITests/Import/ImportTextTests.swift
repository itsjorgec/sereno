// ImportTextTests — the import sheet's data-dependent strings.

import FlowEngine
import FlowFormat
@testable import FlowUI
import Testing

@Suite("Import text")
struct ImportTextTests {
    @Test("an empty diff says so")
    func empty() {
        #expect(ImportText.diffSummary(FlowDiff()) == ["No changes to actions, edges or details."])
    }

    @Test("the diff summary has one line per kind of change")
    func summary() {
        let diff = FlowDiff(
            actionsAdded: ["a", "b", "c", "d", "e"],
            actionsRemoved: ["old"],
            actionsChanged: [.init(slug: "lamp", changedKeys: ["name"])],
            edgesAdded: [Edge(from: "a", to: "b")],
            headerChanges: ["name", "return_action"]
        )
        #expect(ImportText.diffSummary(diff) == [
            "Actions: 5 added (a, b, c, +2) · 1 removed (old) · 1 changed (lamp)",
            "Connections: 1 added · 0 removed",
            "Details: name, return action",
        ])
    }

    @Test("backup notice, conflict title and toast")
    func messages() {
        #expect(ImportText.backupMessage(flowCount: 1).contains("containing 1 Flow."))
        #expect(ImportText.conflictTitle(slug: "evening") == "A Flow with slug `evening` exists")
        #expect(ImportText.importedMessage(name: "Evening") == "Imported 'Evening' (disabled)")
    }
}
