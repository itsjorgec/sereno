@testable import FlowUI
import Foundation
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

    /// D-61: dismissed × keepAwake × policy (nil / sleeps / timer 0 / sleep disabled).
    @Test(arguments: [false, true], [false, true])
    func shouldShowWithPolicy(dismissed: Bool, keepAwake: Bool) {
        let policies: [(SleepPolicy?, Bool)] = [
            (nil, true),
            (SleepPolicy(source: .battery, sleepMinutes: 10), true),
            (SleepPolicy(source: .ac, sleepMinutes: 0), false),
            (SleepPolicy(source: .ac, sleepMinutes: 30, sleepDisabled: true), false),
        ]
        for (policy, showsWhenOtherwiseVisible) in policies {
            let status = HostStatus(keepAwake: keepAwake, sleepPolicy: policy)
            let expected = !dismissed && !keepAwake && showsWhenOtherwiseVisible
            #expect(SleepBanner.shouldShow(dismissed: dismissed, status: status) == expected)
        }
    }

    @Test func sourceFlipBringsTheBannerBack() {
        var status = HostStatus(sleepPolicy: SleepPolicy(source: .ac, sleepMinutes: 0))
        #expect(!SleepBanner.shouldShow(dismissed: false, status: status))
        status.sleepPolicy = SleepPolicy(source: .battery, sleepMinutes: 1)
        #expect(SleepBanner.shouldShow(dismissed: false, status: status))
    }

    @Test func titleWithoutPolicyIsUnchanged() {
        #expect(SleepBanner.title(for: nil) == "Your Mac is allowed to sleep")
    }

    @Test(arguments: [
        (PowerSource.battery, 10, "Your Mac sleeps after 10 min on battery"),
        (PowerSource.ac, 180, "Your Mac sleeps after 180 min on power adapter"),
        (PowerSource.ups, 5, "Your Mac sleeps after 5 min on UPS power"),
        (PowerSource.unknown, 1, "Your Mac sleeps after 1 min"),
    ])
    func titleWithSleepingPolicy(source: PowerSource, minutes: Int, expected: String) {
        #expect(SleepBanner.title(for: SleepPolicy(source: source, sleepMinutes: minutes)) == expected)
    }

    @Test func titleWithPreventedPolicyFallsBack() {
        #expect(SleepBanner.title(for: SleepPolicy(source: .ac, sleepMinutes: 0)) == SleepBanner.fallbackTitle)
    }

    @Test func subtitleIsEvidenceOrAdvice() {
        #expect(SleepBanner.subtitle(evidence: nil)
            == "Flows only run while the Mac is awake. Prevent automatic sleep in Energy settings.")
        #expect(SleepBanner.subtitle(evidence: "Your Mac slept 2:14 → 7:03") == "Your Mac slept 2:14 → 7:03")
    }
}

@Suite("Sleep policy")
struct SleepPolicyTests {
    @Test(arguments: [
        (0, false, true),
        (0, true, true),
        (10, true, true),
        (10, false, false),
        (1, false, false),
    ])
    func idleSleepPrevented(minutes: Int, disabled: Bool, expected: Bool) {
        let policy = SleepPolicy(source: .ac, sleepMinutes: minutes, sleepDisabled: disabled)
        #expect(policy.idleSleepPrevented == expected)
    }

    @Test func parsesBridgeDictionary() {
        let dictionary: [String: Any] = ["source": "battery", "sleepMinutes": 10, "sleepDisabled": false]
        #expect(SleepPolicy(bridgeDictionary: dictionary) == SleepPolicy(source: .battery, sleepMinutes: 10))
        let ac: [String: Any] = [
            "source": "ac",
            "sleepMinutes": NSNumber(value: 0),
            "sleepDisabled": NSNumber(value: true),
        ]
        #expect(SleepPolicy(bridgeDictionary: ac) == SleepPolicy(source: .ac, sleepMinutes: 0, sleepDisabled: true))
    }

    @Test func parsingIsLenient() {
        #expect(SleepPolicy(bridgeDictionary: nil) == nil)
        #expect(SleepPolicy(bridgeDictionary: ["source": "ac"]) == nil)
        let odd = SleepPolicy(bridgeDictionary: ["source": "solar", "sleepMinutes": -3])
        #expect(odd == SleepPolicy(source: .unknown, sleepMinutes: 0))
    }

    @Test func hostStatusEqualityIncludesPolicy() {
        let base = HostStatus(bridgeLoaded: true)
        var other = base
        #expect(base == other)
        other.sleepPolicy = SleepPolicy(source: .ac, sleepMinutes: 0)
        #expect(base != other)
        var same = base
        same.sleepPolicy = SleepPolicy(source: .ac, sleepMinutes: 0)
        #expect(other == same)
        same.sleepPolicy?.source = .battery
        #expect(other != same)
    }
}
