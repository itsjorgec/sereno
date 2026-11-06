import DeviceKit
@testable import FlowUI
import Testing

struct PickerUnmappedTests {
    private let lamp = PickerPreviewData.devices[0]

    @Test func refIsTheTextAfterThePrefix() {
        #expect(UnmappedRef.ref(in: "$device.lamp") == "lamp")
        #expect(UnmappedRef.ref(in: "hk:1:a") == nil)
        #expect(UnmappedRef.chipTitle("lamp") == "Choose a device · lamp", "D-94: the word Unmapped is gone")
    }

    @Test func summaryReadsChooseADeviceForAnUnmappedSelection() {
        #expect(UnmappedRef.summaryText(selection: ["$device.lamp"], devices: [lamp]) == "Choose a device")
        #expect(UnmappedRef.summaryText(selection: ["hk:1:a"], devices: [lamp]) == "Lamp")
        #expect(UnmappedRef.summaryText(selection: ["mystery"], devices: [lamp]) == "No longer in this Home")
        #expect(UnmappedRef.summaryText(selection: ["mystery"], devices: []) == "Loading devices…")
    }

    @Test func messagesDistinguishUnmappedFromUnknown() {
        let known: Set = ["hk:1:a"]
        #expect(UnmappedRef.messages(selection: ["$device.lamp"], known: known) == [
            "This Flow was imported. Its author called this device \u{201C}lamp\u{201D}; "
                + "choose one of yours to stand in for it.",
        ])
        #expect(UnmappedRef.messages(selection: ["mystery"], known: known) == [UnmappedRef.notInHome])
        #expect(UnmappedRef.notInHome.hasPrefix("This device is no longer in this Home."))
        #expect(UnmappedRef.messages(selection: ["hk:1:a"], known: known).isEmpty)
        #expect(UnmappedRef.messages(selection: ["$device.x", "mystery"], known: known).count == 2)
    }

    @Test func choosingReplacesTheFirstUnmappedEntry() {
        let result = UnmappedRef.choosing("hk:1:a", in: ["$device.a", "$device.b"], allowsMultiple: true)
        #expect(result.selection == ["hk:1:a", "$device.b"])
        #expect(!result.dismiss)
    }

    @Test func singleSelectReplacementDismisses() {
        let result = UnmappedRef.choosing("hk:1:a", in: ["$device.lamp"], allowsMultiple: false)
        #expect(result.selection == ["hk:1:a"])
        #expect(result.dismiss)
    }

    @Test func choosingAnAlreadySelectedDeviceDropsTheUnmappedEntry() {
        let result = UnmappedRef.choosing("hk:1:a", in: ["hk:1:a", "$device.a"], allowsMultiple: true)
        #expect(result.selection == ["hk:1:a"])
    }

    @Test func plainTogglingStillWorks() {
        #expect(UnmappedRef.choosing("b", in: ["a"], allowsMultiple: true).selection == ["a", "b"])
        #expect(UnmappedRef.choosing("a", in: ["a", "b"], allowsMultiple: true).selection == ["b"])
        #expect(UnmappedRef.choosing("b", in: ["a"], allowsMultiple: false) == (["b"], true))
    }
}
