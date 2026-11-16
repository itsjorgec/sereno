import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
@testable import FlowUI
import Foundation
import SimulatedBackend
import Testing

/// The device page (D-85): routing, previous / next, sections, Used in Flows, the reading focus (D-81), the device
/// leaving the Home, and the per-capability menu.
@MainActor
struct DevicePageTests {
    private func model(_ devices: [Device] = DeviceFixtures.all + [DeviceFixtures.hub]) async -> DevicesModel {
        let hub = DeviceHub()
        await hub.register(SimulatedBackend(id: "homekit", devices: devices))
        await hub.connectAll()
        let model = DevicesModel(
            hubProvider: { hub },
            defaults: UserDefaults(suiteName: "device-page-\(UUID().uuidString)") ?? UserDefaults(),
            pollInterval: .milliseconds(5)
        )
        model.start()
        await model.waitUntilLoaded()
        return model
    }

    private func names(_ model: DevicesModel, _ ids: [DeviceID]) -> [String] {
        ids.compactMap { id in model.devices.first { $0.id == id }?.name }
    }

    // MARK: Previous / next, N of M

    @Test func previousAndNextFollowTheTablesSortWithTheOtherAccessoriesLast() async {
        let model = await model()
        // Name ascending; the hub closes the order whether its group is open or not.
        #expect(names(model, model.pageOrder) == [
            "Bedroom Climate", "Front Door", "Hall Motion", "Living Room Lamp", "Aqara Hub",
        ])
        model.open(DeviceFixtures.motion.id)
        #expect(model.pagePosition?.index == 3 && model.pagePosition?.count == 5)
        model.showNextDevice()
        #expect(model.openedID == DeviceFixtures.lamp.id)
        #expect(model.selectedID == DeviceFixtures.lamp.id)
        model.showNextDevice()
        #expect(model.openedID == DeviceFixtures.hub.id)
        #expect(model.nextDeviceID == nil)
        model.showNextDevice()
        #expect(model.openedID == DeviceFixtures.hub.id, "no wrap at the end")

        model.open(DeviceFixtures.lamp.id)
        model.toggleSort(.name) // descending: the lamp leads, the hub still closes the order
        #expect(model.pagePosition?.index == 1 && model.pagePosition?.count == 5)
        #expect(model.previousDeviceID == nil)
        #expect(model.nextDeviceID == DeviceFixtures.motion.id)
    }

    @Test func previousAndNextFollowTheFilter() async {
        let model = await model()
        model.tableFilters = [RowFilter(column: "room", op: .equals, value: "Living Room")]
        #expect(names(model, model.pageOrder) == ["Living Room Lamp", "Aqara Hub"])
        model.open(DeviceFixtures.lamp.id)
        #expect(model.pagePosition?.index == 1 && model.pagePosition?.count == 2)
        #expect(model.previousDeviceID == nil)
        model.showNextDevice()
        #expect(model.openedID == DeviceFixtures.hub.id)
        #expect(model.pagePosition?.index == 2)
        model.showPreviousDevice()
        #expect(model.openedID == DeviceFixtures.lamp.id)

        // A device outside the current filter keeps its page, without a position or neighbours.
        model.tableFilters = [RowFilter(column: "room", op: .equals, value: "Bedroom")]
        #expect(model.openedDevice?.name == "Living Room Lamp")
        #expect(model.pagePosition == nil)
        #expect(model.previousDeviceID == nil && model.nextDeviceID == nil)
    }

    // MARK: Back

    @Test func backRestoresTheTableAsItWasLeft() async {
        let model = await model()
        model.searchText = "o"
        let sensors = RowFilter(column: "type", op: .equals, value: DeviceLabels.typeName(.sensor))
        model.tableFilters = [sensors]
        model.toggleSort(.room)
        model.otherAccessoriesExpanded = true
        let visible = model.visibleDevices.map(\.id)
        model.open(DeviceFixtures.motion.id)
        #expect(model.openedDevice?.name == "Hall Motion")
        model.closePage()
        #expect(model.openedID == nil && model.pageFocus == nil)
        #expect(model.searchText == "o" && model.tableFilters == [sensors])
        #expect(model.sortColumn == .room && model.sortAscending)
        #expect(model.otherAccessoriesExpanded)
        #expect(model.selectedID == DeviceFixtures.motion.id, "the row of the last device viewed stays selected")
        #expect(model.visibleDevices.map(\.id) == visible)
    }

    @Test func steppingSelectsTheRowTheTableReturnsTo() async {
        let model = await model()
        model.open(DeviceFixtures.climate.id)
        model.showNextDevice()
        model.closePage()
        #expect(model.selectedID == DeviceFixtures.lock.id)
    }

    // MARK: Reading click → focused capability

    @Test func aReadingClickFocusesItsCapabilityAndARowClickOpensAtTheTop() async {
        let model = await model()
        model.open(DeviceFixtures.motion.id, focusing: .battery)
        let first = model.pageFocus
        #expect(first?.capability == .battery)
        // The same reading clicked again is a new request.
        model.open(DeviceFixtures.motion.id, focusing: .battery)
        #expect(model.pageFocus?.capability == .battery && model.pageFocus != first)
        if let first {
            model.endPageFocus(first)
        }
        #expect(model.pageFocus != nil, "an older highlight ending leaves the newer one")
        if let current = model.pageFocus {
            model.endPageFocus(current)
        }
        #expect(model.pageFocus == nil)

        model.open(DeviceFixtures.lamp.id)
        #expect(model.pageFocus == nil)
        // A capability the device does not have focuses nothing.
        model.open(DeviceFixtures.lamp.id, focusing: .battery)
        #expect(model.pageFocus == nil)
    }

    // MARK: The device leaves the Home

    @Test func aDeviceRemovedWhileItsPageIsOpenReturnsToTheTableWithANotice() async {
        let model = await model()
        model.open(DeviceFixtures.motion.id)
        model.handle(.deviceRemoved(DeviceFixtures.lamp.id))
        #expect(model.openedID == DeviceFixtures.motion.id && model.notice == nil)
        model.handle(.deviceRemoved(DeviceFixtures.motion.id))
        #expect(model.openedID == nil)
        #expect(model.selectedID == nil)
        #expect(model.notice == "Hall Motion is no longer in this Home.")
    }

    @Test func homeKitNotConnectedTurnsTheControlsOff() {
        var status = RuntimeStatus()
        let model = DevicesModel(
            hubProvider: { nil }, status: { status },
            defaults: UserDefaults(suiteName: "device-page-\(UUID().uuidString)") ?? UserDefaults()
        )
        #expect(model.homeKitOffReason == nil, "no state reported: previews and tests")
        status.backendStates[DeviceKit.homeKitBackendID] = .connecting
        #expect(model.homeKitOffReason?.hasPrefix("HomeKit is connecting.") == true)
        status.backendStates[DeviceKit.homeKitBackendID] = .connected
        #expect(model.homeKitOffReason == nil)
    }

    // MARK: Sections

    @Test func sectionsAreControlsReadingsThenOtherWithBatteryLastAndEmptyOnesLeftOut() {
        let sensor = Device(
            id: DeviceFixtures.id(9), backend: "homekit", name: "Office Air", room: "Office", type: .sensor,
            capabilities: [.battery, .onOff, .humidity, .custom("1"), .temperature, .brightness, .custom("2")],
            reachable: true, lastSeen: nil, state: [:], capabilityNames: ["custom(1)": "Rotation Speed"]
        )
        let sections = DevicePageLayout.sections(of: sensor)
        #expect(sections.map(\.kind) == [.controls, .readings, .other])
        #expect(sections[0].capabilities == [.onOff, .brightness])
        #expect(sections[1].capabilities == [.temperature, .humidity, .battery])
        #expect(sections[2].capabilities == [.custom("1"), .custom("2")])

        #expect(DevicePageLayout.sections(of: DeviceFixtures.hub).map(\.kind) == [.other])
        #expect(DevicePageLayout.sections(of: DeviceFixtures.lock).map(\.kind) == [.controls])
        #expect(DevicePageLayout.sections(of: DeviceFixtures.motion).map(\.kind) == [.readings])
        #expect(DevicePageLayout.sections(of: DeviceFixtures.motion)[0].capabilities == [.motion, .battery])
    }

    @Test func sectionLinesSaySetAndStartNeverRead() {
        for kind in DevicePageSectionKind.allCases {
            #expect(kind.help.contains("start when"))
            #expect(!kind.help.lowercased().contains("read"))
        }
        #expect(DevicePageSectionKind.controls.help.contains("can set"))
        #expect(DevicePageSectionKind.other.title == "Other characteristics")
    }

    @Test func otherCharacteristicsReadHomeKitsNameOrCharacteristicAndTheirID() {
        let hub = DeviceFixtures.hub
        #expect(DevicePageLayout.name(of: .custom("66"), on: hub) == "Security System Current State")
        #expect(DevicePageLayout.unnamedLine(of: .custom("66"), on: hub) == .homeKitName)
        #expect(DevicePageLayout.name(of: .custom("9715BF53"), on: hub) == "Characteristic 9715BF53")
        #expect(DevicePageLayout.unnamedLine(of: .custom("9715BF53"), on: hub) == .identifier("9715BF53"))
        #expect(DevicePageLayout.unnamedLine(of: .brightness, on: DeviceFixtures.lamp) == nil)
        #expect(DevicePageLayout.typeAndRoom(of: hub) == "Unknown type in Living Room")
        #expect(DevicePageLayout.typeAndRoom(of: DeviceFixtures.lock) == "Lock")
        let details = DevicePageLayout.accessoryDetails(of: hub)
        #expect(details.contains("Characteristic: 66 (Security System Current State)"))
        #expect(!details.contains("lumi.gateway"), "names and types only, never values")
    }

    @Test("D-132: named and unnamed customs sit in Other, a treated one moves to Readings, a hidden one is gone")
    func aliasesOnThePage() {
        let consumption = Capability.custom(DeviceFixtures.consumptionID)
        let total = Capability.custom(DeviceFixtures.totalID)
        let plug = DeviceFixtures.aliased(DeviceFixtures.tvPlug, [DeviceFixtures.consumption])
        let sections = DevicePageLayout.sections(of: plug)
        #expect(sections.map(\.kind) == [.controls, .readings, .other])
        #expect(sections[2].capabilities == [consumption, total], "named and unnamed side by side")

        let hidden = DeviceFixtures.aliased(
            DeviceFixtures.tvPlug, [DeviceFixtures.consumption, DeviceFixtures.hiddenTotal]
        )
        #expect(DevicePageLayout.sections(of: hidden).last?.capabilities == [consumption])

        let sensor = DeviceFixtures.aliased(DeviceFixtures.ambientSensor, [DeviceFixtures.ambient])
        let treated = DevicePageLayout.sections(of: sensor)
        #expect(treated.map(\.kind) == [.readings], "the custom leaves Other")
        #expect(treated[0].capabilities == [.temperature, .battery])
    }

    @Test("D-132: the row menu offers Edit custom capability… where an alias stands behind the row")
    func editCustomInTheMenu() {
        let consumption = Capability.custom(DeviceFixtures.consumptionID)
        let plug = DeviceFixtures.aliased(DeviceFixtures.tvPlug, [DeviceFixtures.consumption])
        let log = DeviceLogMenuState()
        #expect(DeviceCapabilityMenuItem.shown(in: log, for: consumption, on: plug)
            == [.createFlow, .editCustom, .copyID])
        #expect(
            DeviceCapabilityMenuItem.shown(in: log, for: .custom(DeviceFixtures.totalID), on: plug)
                == [.createFlow, .copyID],
            "unnamed: Name this… instead"
        )
        #expect(DeviceCapabilityMenuItem.shown(in: log, for: .onOff, on: plug) == [.createFlow, .copyID])
        let sensor = DeviceFixtures.aliased(DeviceFixtures.ambientSensor, [DeviceFixtures.ambient])
        #expect(DeviceCapabilityMenuItem.shown(in: log, for: .temperature, on: sensor).contains(.editCustom))
        #expect(DeviceCapabilityMenuItem.editCustom.title(for: consumption, on: plug) == "Edit custom capability…")
        #expect(DeviceCapabilityMenuItem.copyID.title(for: consumption, on: plug) == "Copy characteristic ID")
        #expect(DeviceCapabilityMenuItem.copyText(for: consumption) == DeviceFixtures.consumptionID)
        #expect(DeviceCapabilityMenuItem.shown(in: log).contains(.editCustom) == false)
        #expect(SettingsPane(deepLink: DevicePageLayout.customCapabilitiesLink) == .customCapabilities)
    }

    // MARK: Used in Flows

    private func flow(_ name: String, enabled: Bool = true, _ actions: [Action]) -> Flow {
        Flow(
            slug: Slug(stringLiteral: name.lowercased().replacingOccurrences(of: " ", with: "_")),
            name: name,
            enabled: enabled,
            actions: actions
        )
    }

    private func trigger(_ device: String, _ capability: String) -> Action {
        Action(slug: "device_event", type: .deviceEvent, name: "Trigger", config: [
            "device_id": .string(device), "capability": .string(capability),
        ])
    }

    private func set(_ config: [String: JSONValue]) -> Action {
        Action(slug: "device_action", type: .deviceAction, name: "Set", config: config)
    }

    @Test func usedInFlowsListsTriggersActionsAndMultiDeviceActionsButNotAnyDevice() {
        let lamp = DeviceFixtures.lamp.id.rawValue
        let other = DeviceFixtures.motion.id.rawValue
        let flows = [
            flow(
                "Evening lights",
                [trigger(other, "motion"), set(["device_id": .string(lamp), "capability": "on_off"])]
            ),
            flow("Lamp watcher", [trigger(lamp, "brightness")]),
            flow("Away mode", enabled: false, [set([
                "device_ids": .array([.string(other), .string(lamp)]), "capability": "brightness",
            ])]),
            flow("Any light", [trigger(DeviceEventConfig.anyDevice, "on_off")]),
            flow("Unrelated", [trigger(other, "battery")]),
        ]
        let uses = DeviceUsage.uses(of: DeviceFixtures.lamp.id, in: flows)
        #expect(uses.map(\.name) == ["Away mode", "Evening lights", "Lamp watcher"])
        #expect(uses[0].sets == [.brightness] && !uses[0].enabled)
        #expect(uses[1].sets == [.onOff] && uses[1].startsOn.isEmpty)
        #expect(uses[2].startsOn == [.brightness])
        #expect(DeviceUsage.flowCount(using: .brightness, in: uses) == 2)
        #expect(DeviceUsage.flowCount(using: .onOff, in: uses) == 1)
        #expect(DeviceUsage.flowCount(using: .colorTemperature, in: uses) == 0)
        #expect(DeviceUsage.usedText(2) == "2 Flows" && DeviceUsage.usedText(1) == "1 Flow")
        #expect(DeviceUsage.usedText(0) == nil)

        let device = DeviceFixtures.lamp
        #expect(uses[0].summary(on: device) == "sets Brightness · Flow is off")
        #expect(uses[2].summary(on: device) == "starts on Brightness")
        let both = DeviceFlowUse(
            flowID: FlowID(), name: "Both", enabled: true, startsOn: [.onOff], sets: [.onOff, .brightness]
        )
        #expect(both.summary(on: device) == "starts on On / off, sets On / off and Brightness")
    }

    @Test func usedInFlowsIsEmptyWhenNoFlowNamesTheDevice() {
        let flows = [flow("Any light", [trigger(DeviceEventConfig.anyDevice, "on_off")])]
        #expect(DeviceUsage.uses(of: DeviceFixtures.lamp.id, in: flows).isEmpty)
        #expect(DeviceUsage.uses(of: DeviceFixtures.lamp.id, in: []).isEmpty)
    }

    // MARK: Menu

    @Test func theMenuShowsWhatAppliesInMockupOrder() {
        let on = DeviceLogMenuState(logEnabled: true)
        #expect(DeviceCapabilityMenuItem.shown(in: DeviceLogMenuState()) == [.createFlow, .copyID])
        #expect(DeviceCapabilityMenuItem.shown(in: on) == [.createFlow, .viewHistory, .leaveOutOfLog, .copyID])
        #expect(DeviceCapabilityMenuItem.shown(in: DeviceLogMenuState(hasHistory: true))
            == [.createFlow, .viewHistory, .copyID])
        #expect(DeviceCapabilityMenuItem.allCases
            == [.createFlow, .viewHistory, .leaveOutOfLog, .editCustom, .copyID])
        let lamp = DeviceFixtures.lamp
        #expect(DeviceCapabilityMenuItem.createFlow.title(for: .brightness, on: lamp)
            == "Create Flow when Brightness changes…")
        #expect(DeviceCapabilityMenuItem.copyID.title(for: .brightness, on: lamp) == "Copy slug")
        #expect(DeviceCapabilityMenuItem.copyID.title(for: .custom("66"), on: DeviceFixtures.hub)
            == "Copy characteristic ID")
        #expect(DeviceCapabilityMenuItem.copyText(for: .brightness) == "brightness")
        #expect(DeviceCapabilityMenuItem.copyText(for: .custom("9715BF53")) == "9715BF53")
    }

    @Test func createFlowFromARowIsPresetToTheDeviceAndCapability() {
        let draft = DeviceFlowDraft(device: DeviceFixtures.motion, capability: .battery)
        #expect(draft.capability == .battery)
        #expect(draft.config["device_id"] == .string(DeviceFixtures.motion.id.rawValue))
    }
}
