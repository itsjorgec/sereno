import DeviceKit
import FlowEngine
@testable import FlowUI
import Foundation
import Testing

@Suite("DeviceReadings (D-80, D-81, D-83)")
struct DeviceReadingsTests {
    private func device(
        _ capabilities: [Capability], state: [String: JSONValue] = [:], names: [String: String] = [:]
    ) -> Device {
        Device(
            id: DeviceFixtures.id(90), backend: "homekit", name: "Test", room: "Office", type: .sensor,
            capabilities: capabilities, reachable: true, lastSeen: nil, state: state, capabilityNames: names
        )
    }

    @Test func controlsAreTheWritableCapabilitiesInStandardOrder() {
        let light = device(
            [.colorHSB, .battery, .brightness, .onOff, .temperature],
            state: ["on_off": true, "brightness": 75, "battery": 40, "temperature": 21.34]
        )
        let controls = DeviceReadings.controls(of: light)
        #expect(controls.readings.map(\.capability) == [.onOff, .brightness, .colorHSB])
        #expect(controls.readings.map(\.text) == ["On", "75%", "—"])
        #expect(controls.unnamedOthers.isEmpty)
        let readings = DeviceReadings.readings(of: light)
        #expect(readings.readings.map(\.capability) == [.temperature, .battery])
        #expect(readings.readings.map(\.text) == ["21.3 °C", "40%"])
    }

    @Test func batteryClosesTheReadings() {
        let sensor = device([.battery, .co2, .temperature, .humidity])
        #expect(DeviceReadings.readings(of: sensor).readings.map(\.capability)
            == [.temperature, .humidity, .co2, .battery])
    }

    @Test func namedOtherCharacteristicsReadNameValueAndTheRestAreCounted() {
        let fan = device(
            [.onOff, .custom("29"), .custom("1B1515F2-AAAA"), .battery],
            state: ["on_off": false, "custom(29)": 66, "custom(1B1515F2-AAAA)": 0, "battery": 90],
            names: ["custom(29)": "Rotation Speed", "custom(1B1515F2-AAAA)": "  "]
        )
        let cell = DeviceReadings.readings(of: fan)
        #expect(cell.readings.map(\.label) == ["Battery 90%", "Rotation Speed 66"])
        #expect(cell.readings.last?.isOther == true)
        #expect(cell.unnamedOthers == ["Vendor characteristic · 1B1515F2 0"])
        #expect(cell.tooltip == "Battery 90%\nRotation Speed 66\nVendor characteristic · 1B1515F2 0")
        #expect(!DeviceReadings.controls(of: fan).readings.contains { $0.isOther })
    }

    @Test func tooltipsNameTheReadingAndWhatAFlowCanDo() {
        let lamp = DeviceFixtures.lamp
        let brightness = DeviceReadings.reading(.brightness, on: lamp)
        #expect(brightness.tooltip == "Brightness · 60% · A Flow can set it")
        #expect(brightness.label == "Brightness 60%")
        let motion = DeviceReadings.reading(.motion, on: DeviceFixtures.motion)
        #expect(motion.tooltip == "Motion · Clear · Read only")
        var named = DeviceFixtures.climate
        named.capabilityNames = ["custom(vendor.x)": "Air Pressure"]
        #expect(DeviceReadings.reading(.custom("vendor.x"), on: named).tooltip
            == "Air Pressure · — · Not a standard capability, shown as HomeKit sends it")
    }

    @Test func emptyCells() {
        let hub = device([.custom("a")])
        #expect(DeviceReadings.controls(of: hub).isEmpty)
        #expect(!DeviceReadings.readings(of: hub).isEmpty)
        #expect(DeviceReadings.hasNoStandardCapability(hub))
        #expect(!DeviceReadings.hasNoStandardCapability(DeviceFixtures.lamp))
    }

    @Test func aFilteredCapabilityLeadsItsCell() {
        let sensor = device([.temperature, .humidity, .battery, .custom("x")], names: ["custom(x)": "Volume"])
        let lead = DeviceReadings.readings(of: sensor, lead: .capability(.battery))
        #expect(lead.readings.map(\.capability) == [.battery, .temperature, .humidity, .custom("x")])
        let other = DeviceReadings.readings(of: sensor, lead: .other)
        #expect(other.readings.first?.capability == .custom("x"))
        let absent = DeviceReadings.readings(of: sensor, lead: .capability(.co2))
        #expect(absent.readings.map(\.capability) == [.temperature, .humidity, .battery, .custom("x")])
    }
}

@Suite("ReadingFitPlan (D-81)")
struct ReadingFitPlanTests {
    private let air = Device(
        id: DeviceFixtures.id(91), backend: "homekit", name: "Air", room: nil, type: .sensor,
        capabilities: [.temperature, .humidity, .custom("named"), .custom("a"), .custom("b")],
        reachable: true, lastSeen: nil, state: ["temperature": 22.8, "humidity": 41],
        capabilityNames: ["custom(named)": "Volume"]
    )

    private var cell: DeviceReadingCell {
        DeviceReadings.readings(of: air)
    }

    @Test func candidatesAreWidestFirst() {
        #expect(ReadingFitPlan.candidates(for: cell) == [3, 2, 1, 0])
        #expect(ReadingFitPlan.candidates(for: DeviceReadingCell(readings: [], unnamedOthers: [])) == [0])
    }

    @Test func everythingShownLeavesOnlyTheUnnamedCount() {
        let plan = ReadingFitPlan.plan(cell, visible: 3)
        #expect(plan.shown.count == 3)
        #expect(plan.overflow == .init(label: "+2 other", isOtherOnly: true))
    }

    @Test func foldingANamedOtherKeepsTheOtherWording() {
        let plan = ReadingFitPlan.plan(cell, visible: 2)
        #expect(plan.shown.map(\.capability) == [.temperature, .humidity])
        #expect(plan.overflow == .init(label: "+3 other", isOtherOnly: true))
    }

    @Test func foldingAStandardReadingCountsEverything() {
        let plan = ReadingFitPlan.plan(cell, visible: 1)
        #expect(plan.shown.map(\.capability) == [.temperature])
        #expect(plan.overflow == .init(label: "+4", isOtherOnly: false))
        let none = ReadingFitPlan.plan(cell, visible: 0)
        #expect(none.shown.isEmpty)
        #expect(none.overflow?.label == "+5")
    }

    @Test func onlyOtherCharacteristicsReadAsACount() {
        let hub = DeviceReadingCell(readings: [], unnamedOthers: ["a", "b", "c"])
        #expect(ReadingFitPlan.plan(hub, visible: 0).overflow?.label == "3 other")
    }

    @Test func aCellThatFitsHasNoOverflowAndVisibleIsClamped() {
        let lamp = DeviceReadings.controls(of: DeviceFixtures.lamp)
        let plan = ReadingFitPlan.plan(lamp, visible: 9)
        #expect(plan.shown.count == 3 && plan.overflow == nil)
        #expect(ReadingFitPlan.plan(lamp, visible: -1).overflow?.label == "+3")
    }
}
