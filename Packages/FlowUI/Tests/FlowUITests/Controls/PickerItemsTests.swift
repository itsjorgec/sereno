import DeviceKit
@testable import FlowUI
import Testing

struct PickerItemsTests {
    private let vendor = "23B88013-D5E2-5300-9DF1-D51D90CADED9"

    @Test func standardCapabilitiesShowNamesWithTheSlugAsDetail() {
        let items = CapabilityPickerItems.items([.onOff, .colorTemperature])
        #expect(items.map(\.title) == ["On / off", "Color temperature"])
        #expect(items.map(\.detail) == ["on_off", "color_temperature"])
        #expect(items.allSatisfy { $0.section == nil })
    }

    @Test func standardCapabilitiesFollowTheStandardOrder() {
        let items = CapabilityPickerItems.items([.battery, .onOff, .brightness])
        #expect(items.map(\.value) == ["on_off", "brightness", "battery"])
    }

    @Test func vendorCharacteristicsComeLastUnderVendor() {
        let items = CapabilityPickerItems.items([.custom(vendor), .battery, .onOff])
        #expect(items.map(\.value) == ["on_off", "battery", "custom(\(vendor))"])
        let last = items[2]
        #expect(last.section == "Vendor")
        #expect(last.title == DeviceLabels.name(of: .custom(vendor)))
        #expect(last.detail == vendor)
    }

    @Test func noChosenDeviceOffersStandardOnly() {
        let items = CapabilityPickerItems.items(CapabilityFilter.options(chosen: []))
        #expect(items.count == Capability.standard.count)
        #expect(items.allSatisfy { $0.section == nil })
    }

    @Test func nameForStoredFallsBackToTheString() {
        #expect(CapabilityPickerItems.name(for: "on_off") == "On / off")
        #expect(CapabilityPickerItems.name(for: "bogus") == "bogus")
    }

    @Test func sectionsPutUngroupedFirstThenSectionsInOrder() {
        let items = CapabilityPickerItems.items([.custom(vendor), .onOff])
        let groups = PopupSections.groups(items)
        #expect(groups.map(\.title) == [nil, "Vendor"])
        #expect(groups[0].items.count == 1)
        #expect(groups[1].items.count == 1)
    }

    @Test func popupItemDefaultsKeepOldCallSitesWorking() {
        let item = PopupItem("a", title: "Alpha")
        #expect(item.detail == nil)
        #expect(item.section == nil)
    }
}
