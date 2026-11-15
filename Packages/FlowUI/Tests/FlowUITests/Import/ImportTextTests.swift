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

    @Test("device rows draw at most eight capability chips, then +N, each a fragment (security review 2026-11-15)")
    func capabilityChips() {
        #expect(ImportText.capabilityChips(["on_off", "brightness", "on_off"]) == ["on_off", "brightness"])
        let many = (1 ... 500).map { "cap_\($0)" }
        let chips = ImportText.capabilityChips(many)
        #expect(chips.count == ImportText.maxCapabilityChips + 1)
        #expect(chips.last == "+492")
        let long = String(repeating: "c", count: 5000)
        #expect(ImportText.capabilityChips([long]) == [String(repeating: "c", count: 64) + "…"])
    }

    @Test("a device row's type and title are fragments")
    func deviceRowText() {
        let long = String(repeating: "t", count: 5000)
        let row = ImportDeviceRow(
            ref: "lamp",
            device: FlowDocument.DeviceRef(type: long, capabilities: [], hint: long),
            devices: []
        )
        #expect(ImportText.deviceType(row).count == FlowFormat.displayFragmentLimit + 1)
        #expect(ImportText.deviceTitle(row).count == FlowFormat.displayFragmentLimit + 1)
    }
}
