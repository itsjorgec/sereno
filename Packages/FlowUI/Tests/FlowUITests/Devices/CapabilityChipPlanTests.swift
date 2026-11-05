import DeviceKit
@testable import FlowUI
import Testing

@Suite("CapabilityChipPlan (D-79)")
struct CapabilityChipPlanTests {
    let names = ["On / off", "Brightness", "Color temperature", "Color"]

    @Test func threeFitWithoutUnmapped() {
        let plan = CapabilityChipPlan.plan(names: names, unmapped: false, visible: 3)
        #expect(plan.shown == ["On / off", "Brightness", "Color temperature"])
        #expect(plan.overflow == 1)
    }

    @Test func unmappedTakesTheThirdSlot() {
        #expect(CapabilityChipPlan.maxVisible(unmapped: true) == 2)
        let plan = CapabilityChipPlan.plan(names: names, unmapped: true, visible: 3)
        #expect(plan.shown == ["On / off", "Brightness"])
        #expect(plan.overflow == 2)
    }

    @Test func onlyOverflowAndClamping() {
        let none = CapabilityChipPlan.plan(names: names, unmapped: false, visible: 0)
        #expect(none.shown.isEmpty && none.overflow == 4)
        let few = CapabilityChipPlan.plan(names: ["Lock"], unmapped: false, visible: 3)
        #expect(few.shown == ["Lock"] && few.overflow == 0)
        #expect(CapabilityChipPlan.plan(names: names, unmapped: false, visible: -1).overflow == 4)
    }

    @Test func candidatesWidestFirst() {
        #expect(CapabilityChipPlan.candidates(mappedCount: 5, unmapped: false) == [3, 2, 1, 0])
        #expect(CapabilityChipPlan.candidates(mappedCount: 5, unmapped: true) == [2, 1, 0])
        #expect(CapabilityChipPlan.candidates(mappedCount: 1, unmapped: false) == [1, 0])
        #expect(CapabilityChipPlan.candidates(mappedCount: 0, unmapped: true) == [0])
    }

    @Test func tooltipListsEverythingInDeviceOrder() {
        let caps: [Capability] = [.onOff, .custom("a"), .brightness, .custom("b")]
        #expect(CapabilityChipPlan.tooltip(for: caps) == "On / off, Unmapped, Brightness")
        #expect(CapabilityChipPlan.tooltip(for: []) == "")
    }
}
