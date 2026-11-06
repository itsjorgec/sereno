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
