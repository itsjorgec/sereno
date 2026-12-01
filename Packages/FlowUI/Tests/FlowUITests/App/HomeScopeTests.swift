// HomeScopeTests — the pure rules of the home picker and the selected home's scope (D-157, D-158, D-161; ADR 0041
// §2, open questions 1, 2, 3, 5), the picker's and Settings' words, and the template shapes (§5).

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import Testing

@Suite("Home scope (ADR 0041)")
struct HomeScopeTests {
    let homeA = HomeStatus(id: HomeID("A"), name: "Home A", isPrimary: true, isAdministrator: true, isSelected: true)
    let beach = HomeStatus(id: HomeID("B"), name: "Beach House", isAdministrator: false)
    let cabin = HomeStatus(id: HomeID("C"), name: "Cabin", isRemoved: true)

    @Test("picker order: HomeKit's homes by name, then the missing ones")
    func order() {
        #expect(HomeScope.sorted([cabin, homeA, beach]).map(\.name) == ["Beach House", "Home A", "Cabin"])
    }

    @Test("the notice's Review groups are one per home, even when two homes share a name")
    func noticeGroupsBySameName() {
        let first = HomeStatus(id: HomeID("H1"), name: "Home")
        let second = HomeStatus(id: HomeID("H2"), name: "Home")
        var one = Flow(slug: "porch", name: "Porch")
        one.homeID = first.id
        var two = Flow(slug: "porch", name: "Porch")
        two.homeID = second.id
        let groups = HomeNoticeGroup.groups(
            notice: HomeAssignmentNotice(narrowed: [one.id, two.id]), flows: [one, two], homes: [first, second]
        )
        #expect(groups.count == 2)
        #expect(Set(groups.map(\.id)).count == 2, "ForEach needs distinct ids")
    }

    @Test("the picker shows only with more than one home")
    func showsPicker() {
        #expect(!HomeScope.showsPicker([]))
        #expect(!HomeScope.showsPicker([homeA]))
        #expect(HomeScope.showsPicker([homeA, beach]))
        #expect(HomeScope.showsPicker([homeA, cabin]), "a missing home keeps its Flows reachable")
    }

    @Test("selection: the window's choice while known, else the runtime's, else the first live home")
    func selection() {
        #expect(HomeScope.selection(local: beach.id, homes: [homeA, beach]) == beach.id)
        #expect(HomeScope.selection(local: HomeID("gone"), homes: [homeA, beach]) == homeA.id)
        var unselected = homeA
        unselected.isSelected = false
        #expect(HomeScope.selection(local: nil, homes: [unselected, beach]) == beach.id)
        #expect(HomeScope.selection(local: nil, homes: []) == nil)
    }

    @Test("a scope shows its own things and those without a home; no scope shows everything")
    func contains() {
        #expect(HomeScope.contains(homeA.id, scope: homeA.id))
        #expect(!HomeScope.contains(beach.id, scope: homeA.id))
        #expect(HomeScope.contains(nil, scope: homeA.id))
        #expect(HomeScope.contains(beach.id, scope: nil))
    }

    @Test("a new Flow goes to the selected home, or to the primary while a missing home is shown")
    func newFlowHome() {
        #expect(HomeScope.homeForNewFlow(selected: beach.id, homes: [homeA, beach]) == beach.id)
        #expect(HomeScope.homeForNewFlow(selected: cabin.id, homes: [homeA, beach, cabin]) == homeA.id)
        #expect(HomeScope.homeForNewFlow(selected: nil, homes: []) == nil)
    }

    @Test("⌃⌘<digit> selects the home at that place in the picker")
    func digits() {
        let homes = [homeA, beach, cabin]
        #expect(HomeScope.home(forDigit: 1, in: homes) == beach.id)
        #expect(HomeScope.home(forDigit: 3, in: homes) == cabin.id)
        #expect(HomeScope.home(forDigit: 4, in: homes) == nil)
        #expect(HomeScope.home(forDigit: 0, in: homes) == nil)
    }

    @Test("device_in_other_home reads D-161's sentence, naming both homes")
    func reworded() {
        let flow = Flow(slug: "deck", name: "Deck", actions: [
            Action(slug: "lamp", type: .deviceAction, name: "Lamp", config: [
                "device_id": "homekit:B1:S1", "capability": "on_off", "value": true,
            ]),
        ])
        let issue = FlowIssue(
            severity: .warning, code: .deviceInOtherHome, message: "engine text", action: "lamp", field: "device_id"
        )
        let other = FlowIssue(severity: .warning, code: .unknownFlow, message: "kept", action: "lamp")
        let result = HomeScope.reworded(
            [issue, other], flow: flow, deviceHomes: ["homekit:B1:S1": "Beach House"], flowHome: "Home A"
        )
        #expect(result[0].message == "This device is in Beach House, not in this Flow's home. It still works; "
            + "pick a device in Home A to fix it.")
        #expect(result[1].message == "kept")
        let unknown = HomeScope.reworded([issue], flow: flow, deviceHomes: [:], flowHome: "Home A")
        #expect(unknown[0].message == "engine text", "an unknown device home keeps the engine's words")
    }

    @Test("picker words: Shared for a home the user does not administer, Missing for a removed one")
    func pickerText() {
        #expect(HomePickerText.tag(homeA) == nil)
        #expect(HomePickerText.tag(beach) == "Shared")
        #expect(HomePickerText.tag(cabin) == "Missing")
        #expect(HomePickerText.menuTitle(beach) == "Beach House — Shared")
        #expect(HomePickerText.menuTitle(cabin) == "Cabin")
        #expect(HomePickerText.spoken(beach) == "Beach House, shared")
        #expect(HomePickerText
            .emptyFlows(home: "Beach House") == "No Flows in Beach House yet. Press ⌘N to create one.")
        #expect(HomePickerText.emptyFlows(home: nil) == "No Flows yet. Press ⌘N to create one.")
    }

    @Test("Settings › HomeKit lists per-home counts and tags")
    func homeKitText() {
        var home = beach
        home.deviceCount = 2
        home.flowCount = 3
        home.enabledFlowCount = 1
        #expect(HomeKitHomesText.counts(home) == "2 devices · 3 Flows, 1 on")
        #expect(HomeKitHomesText.tags(home) == ["Shared"])
        #expect(HomeKitHomesText.tags(homeA) == ["Primary"])
        #expect(HomeKitHomesText.tags(cabin) == ["Missing"])
    }

    @Test("per-home location rows: none with one home; a stored location means 'its own'")
    func locationRows() {
        let now = UITest.t0
        let one = [HomeRecord(id: HomeID("A"), name: "Home A", isPrimary: true, updatedAt: now)]
        #expect(HomeLocationsModel.rows(from: one).isEmpty)
        let two = one + [HomeRecord(
            id: HomeID("B"), name: "Beach House", isPrimary: false, updatedAt: now, latitude: 30.5, longitude: -87.25
        )]
        let rows = HomeLocationsModel.rows(from: two)
        #expect(rows.map(\.name) == ["Beach House", "Home A"])
        #expect(rows[0].usesOwn)
        #expect(rows[0].note == "Uses 30.5000, -87.2500.")
        #expect(!rows[1].usesOwn)
        #expect(rows[1].note == "Uses the location above.")
    }

    @Test("templates know flow.home and flow.home_id")
    func templateShapes() {
        let flow = TemplateContext.builtinShapes(credentialNames: [])["flow"]
        #expect(flow?["home"] == "string")
        #expect(flow?["home_id"] == "string")
    }

    @Test("the palette offers Switch to <home> for the other homes")
    func paletteHomes() {
        let context = PaletteContext(otherHomes: [(id: HomeID("B"), name: "Beach House")])
        let items = PaletteSearch.sections(mode: .commands, query: "beach", context: context)
            .flatMap(\.items)
        #expect(items.contains { $0.title == "Switch to Beach House" && $0.choice == .switchHome(HomeID("B")) })
    }

    @Test("a home's all-Flows run scope keeps its runs and runs of Flows without a home")
    func runsScope() {
        let mine = FlowID()
        let theirs = FlowID()
        let homes: [FlowID: HomeID] = [mine: HomeID("A"), theirs: HomeID("B")]
        let scope = RunsScope.allFlows(home: HomeID("A"))
        func run(_ flow: FlowID) -> Run {
            Run(flowID: flow, flowVersion: 1, status: .succeeded, startedAt: UITest.t0)
        }
        #expect(scope.contains(run(mine)) { homes[$0] })
        #expect(!scope.contains(run(theirs)) { homes[$0] })
        #expect(scope.contains(run(FlowID())) { homes[$0] })
        #expect(RunsScope.allFlows.contains(run(theirs)) { homes[$0] })
    }

    @Test("built-in views carry Home after Device / Flow, with home_id hidden (D-158)")
    func builtInHomeColumn() {
        #expect(BuiltInTable.columns(of: BuiltInTable.deviceEvents).map(\.name).prefix(3) == [
            "observed_at",
            "device",
            "home",
        ])
        #expect(BuiltInTable.columns(of: BuiltInTable.flowRuns).map(\.name).prefix(3) == [
            "started_at",
            "flow_name",
            "home",
        ])
        #expect(BuiltInTable.columns(of: BuiltInTable.flows).map(\.name).prefix(2) == ["name", "home"])
        #expect(BuiltInTable.hiddenByDefault.contains("home_id"))
        #expect(!BuiltInTable.hiddenByDefault.contains(BuiltInTable.homeColumn))
    }
}
