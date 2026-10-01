@testable import FlowUI
import Testing

@Suite("Sleep banner")
struct SleepBannerTests {
    @Test(arguments: [
        (false, false, true),
        (true, false, false),
        (false, true, false),
        (true, true, false),
    ])
    func shouldShowMatrix(dismissed: Bool, keepAwake: Bool, expected: Bool) {
        let status = HostStatus(keepAwake: keepAwake)
        #expect(SleepBanner.shouldShow(dismissed: dismissed, status: status) == expected)
    }
}
