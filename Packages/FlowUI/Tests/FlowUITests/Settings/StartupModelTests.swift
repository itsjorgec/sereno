@testable import FlowUI
import Foundation
import Testing

@MainActor
final class StubHostServices: HostServices {
    var status = HostStatus() {
        didSet { onStatusChange?(status) }
    }

    var onStatusChange: (@MainActor (HostStatus) -> Void)?
    var onSettingsRequested: (@MainActor () -> Void)?
    var calls: [String] = []
    var loginItemError: (any Error)?

    struct Failure: LocalizedError {
        var errorDescription: String? {
            "Operation not permitted"
        }
    }

    func refreshLoginItem() {
        calls.append("refresh")
    }

    func setLoginItem(_ enabled: Bool) throws {
        calls.append("login:\(enabled)")
        if let loginItemError {
            throw loginItemError
        }
        status.loginItem = enabled ? .enabled : .notRegistered
    }

    func openLoginItemsSettings() {
        calls.append("openLoginItems")
    }

    func setMenuBarMode(_ on: Bool) {
        calls.append("menuBar:\(on)")
        status.menuBarMode = on
    }

    func setShowInDock(_ visible: Bool) {
        calls.append("dock:\(visible)")
    }

    func setKeepAwake(_ on: Bool) {
        calls.append("keepAwake:\(on)")
        status.keepAwake = on
    }

    // MARK: Touch ID confirmation (ADR 0038): records the reasons, never prompts.

    /// Every reason a prompt was asked with, in order.
    var reasons: [String] = []
    /// What the next prompts answer.
    var answer = true
    /// While true, a prompt waits until `release()` (a second gesture while one is up).
    var holdsPrompt = false
    private var held: [CheckedContinuation<Void, Never>] = []

    func setConfirmSensitiveActions(_ on: Bool) {
        calls.append("sensitive:\(on)")
        status.sensitiveConfirmation = on ? .on : .off
    }

    func refreshSensitiveConfirmation() {
        calls.append("refreshSensitive")
    }

    func confirmSensitiveAction(reason: String) async -> Bool {
        reasons.append(reason)
        if holdsPrompt {
            await withCheckedContinuation { held.append($0) }
        }
        return answer
    }

    /// Every reason `authenticateOwner` was asked with (ADR 0042 §7, ADR 0047: asks whatever the setting says).
    var ownerReasons: [String] = []

    func authenticateOwner(reason: String) async -> Bool {
        ownerReasons.append(reason)
        return answer
    }

    func release() {
        let waiting = held
        held = []
        for continuation in waiting {
            continuation.resume()
        }
    }
}

@Suite("Startup model")
@MainActor
struct StartupModelTests {
    let stub = StubHostServices()
    let app: AppModel
    let startup: StartupModel

    init() throws {
        app = try AppModel(
            runtime: UITest.runtime(), services: stub, defaults: UITest.defaults(), autosaveDelay: nil,
            pollInterval: .milliseconds(5)
        )
        startup = StartupModel(
            app: app, locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "UTC") ?? .gmt
        )
    }

    func date(_ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var parts = DateComponents(year: 2026, month: 10, day: day, hour: hour, minute: minute)
        parts.timeZone = .gmt
        return Calendar(identifier: .gregorian).date(from: parts) ?? .distantPast
    }

    @Test func refreshForwards() {
        startup.refresh()
        #expect(stub.calls == ["refresh", "refreshSensitive"])
    }

    // MARK: Security (ADR 0038 §3, D-133)

    @Test("unavailable: the switch is hidden and the one note stands in for it")
    func sensitiveSwitchHiddenWhenUnavailable() {
        #expect(stub.status.sensitiveConfirmation == .unavailable)
        #expect(!startup.showsSensitiveSwitch)
        #expect(startup.sensitiveNote == "This Mac cannot confirm with Touch ID or a password. "
            + "Sensitive actions ask the usual confirmation only.")
        stub.status.sensitiveConfirmation = .on
        #expect(startup.showsSensitiveSwitch)
        #expect(startup.sensitiveConfirmationOn)
        #expect(startup.sensitiveNote.hasPrefix("Asks for Touch ID, or your password, before a Flow that controls"))
        stub.status.sensitiveConfirmation = .off
        #expect(startup.showsSensitiveSwitch)
        #expect(!startup.sensitiveConfirmationOn)
    }

    @Test("turning the setting off asks first and the setter gets the switch's value; on does not ask")
    func sensitiveSwitchOffAsks() async {
        stub.status.sensitiveConfirmation = .on
        stub.answer = false
        await startup.setConfirmSensitiveActions(false)
        #expect(stub.reasons == ["stop asking for Touch ID before sensitive actions"])
        #expect(stub.calls.isEmpty, "refused: the setter is not called")
        #expect(app.hostStatus.sensitiveConfirmation == .on)

        stub.answer = true
        await startup.setConfirmSensitiveActions(false)
        #expect(stub.reasons.count == 2)
        #expect(stub.calls == ["sensitive:false"])
        #expect(app.hostStatus.sensitiveConfirmation == .off)

        await startup.setConfirmSensitiveActions(true)
        #expect(stub.reasons.count == 2, "turning it on never asks")
        #expect(stub.calls == ["sensitive:false", "sensitive:true"])
        #expect(app.hostStatus.sensitiveConfirmation == .on)
    }

    @Test func loginItemToggleSuccessClearsMessage() {
        startup.loginItemMessage = "old"
        startup.setLoginItem(true)
        #expect(stub.calls == ["login:true"])
        #expect(startup.loginItemMessage == nil)
        #expect(app.hostStatus.loginItem == .enabled)
    }

    @Test func loginItemFailureSetsMessage() {
        stub.loginItemError = StubHostServices.Failure()
        startup.setLoginItem(true)
        #expect(startup.loginItemMessage == "Operation not permitted")
    }

    @Test func openLoginItemsForwards() {
        startup.openLoginItems()
        #expect(stub.calls == ["openLoginItems"])
    }

    @Test func notesPerLoginItemState() {
        let expected: [LoginItemStatus: String?] = [
            .enabled: nil, .notRegistered: nil,
            .requiresApproval: "Approve Sereno in System Settings › General › Login Items.",
            .notFound: "macOS can’t find this copy of Sereno at its registered path. "
                + "Turn it off and on again after moving the app.",
            .unsupported: "Not available in this build.",
        ]
        for (state, note) in expected {
            stub.status.loginItem = state
            #expect(startup.loginItemNote == note, "\(state)")
        }
    }

    @Test func loginItemAvailability() {
        #expect(!startup.loginItemAvailable)
        stub.status.loginItem = .notRegistered
        #expect(startup.loginItemAvailable)
    }

    @Test func menuBarNeedsBridge() {
        #expect(!startup.menuBarAvailable)
        stub.status.bridgeLoaded = true
        #expect(startup.menuBarAvailable)
    }

    @Test func showInDockGatedByMenuBarMode() {
        #expect(!startup.showInDockEnabled)
        startup.setMenuBarMode(true)
        #expect(startup.showInDockEnabled)
        startup.setShowInDock(false)
        #expect(stub.calls == ["menuBar:true", "dock:false"])
    }

    @Test func keepAwakeForwardsAndReflects() {
        stub.status.keepAwakeAvailable = true
        #expect(startup.keepAwakeAvailable)
        startup.setKeepAwake(true)
        #expect(app.hostStatus.keepAwake)
        startup.setKeepAwake(false)
        #expect(stub.calls == ["keepAwake:true", "keepAwake:false"])
    }

    @Test func evidenceNilWithoutSleep() {
        #expect(startup.sleepEvidence == nil)
        stub.status.lastWake = date(1, 7, 3)
        #expect(startup.sleepEvidence == nil)
    }

    @Test func evidenceSleepOnly() {
        stub.status.lastSleep = date(1, 2, 14)
        #expect(startup.sleepEvidence == "Your Mac went to sleep at 2:14")
    }

    @Test func evidenceSameDay() {
        stub.status.lastSleep = date(1, 2, 14)
        stub.status.lastWake = date(1, 7, 3)
        #expect(startup.sleepEvidence == "Your Mac slept 2:14 → 7:03")
    }

    @Test func evidenceCrossDayIncludesDates() throws {
        stub.status.lastSleep = date(1, 23, 40)
        stub.status.lastWake = date(2, 6, 5)
        let text = try #require(startup.sleepEvidence)
        #expect(text.hasPrefix("Your Mac slept "))
        #expect(text.contains("1 Oct"))
        #expect(text.contains("2 Oct"))
        #expect(text.contains("23:40"))
        #expect(text.contains("6:05"))
    }

    @Test func evidenceRespectsTimeZone() {
        let chicago = StartupModel(
            app: app, locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "America/Chicago") ?? .gmt
        )
        stub.status.lastSleep = date(1, 7, 14)
        #expect(chicago.sleepEvidence == "Your Mac went to sleep at 2:14")
    }

    @Test func policyLineNilWithoutPolicy() {
        #expect(startup.sleepPolicyLine == nil)
    }

    @Test func policyLineReflectsTheActiveSource() {
        stub.status.sleepPolicy = SleepPolicy(source: .battery, sleepMinutes: 10)
        #expect(startup.sleepPolicyLine == "Energy settings: this Mac sleeps after 10 min idle on battery.")
        stub.status.sleepPolicy = SleepPolicy(source: .ac, sleepMinutes: 0)
        #expect(startup.sleepPolicyLine == "Energy settings: this Mac never sleeps automatically on power adapter.")
        stub.status.sleepPolicy = SleepPolicy(source: .unknown, sleepMinutes: 0)
        #expect(startup.sleepPolicyLine == "Energy settings: this Mac never sleeps automatically.")
        stub.status.sleepPolicy = SleepPolicy(source: .ac, sleepMinutes: 10, sleepDisabled: true)
        #expect(startup.sleepPolicyLine == "Energy settings: sleep is disabled on this Mac.")
    }

    @Test func policyDoesNotLeakIntoTheEvidenceLine() {
        stub.status.sleepPolicy = SleepPolicy(source: .battery, sleepMinutes: 10)
        #expect(startup.sleepEvidence == nil)
    }
}
