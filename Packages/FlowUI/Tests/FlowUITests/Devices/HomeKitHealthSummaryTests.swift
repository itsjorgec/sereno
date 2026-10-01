import DeviceKit
import FlowServices
@testable import FlowUI
import Testing

struct HomeKitHealthSummaryTests {
    private func status(
        _ state: BackendState?, devices: Int = 67, runtime: RuntimeStatus.State = .running
    ) -> RuntimeStatus {
        var status = RuntimeStatus()
        status.state = runtime
        status.deviceCount = devices
        if let state {
            status.backendStates[DeviceKit.homeKitBackendID] = state
        }
        return status
    }

    @Test(arguments: [
        (BackendState.connected, HomeKitHealthSummary.Tone.good, "Connected · 67 devices"),
        (.connecting, .pending, "Connecting…"),
        (.reconnecting, .pending, "Reconnecting…"),
        (.disconnected, .pending, "Reconnecting…"),
        (.notAuthorized, .bad, "Not authorized"),
    ])
    func pillByBackendState(state: BackendState, tone: HomeKitHealthSummary.Tone, label: String) {
        let summary = HomeKitHealthSummary(status: status(state))
        #expect(summary.tone == tone)
        #expect(summary.label == label)
    }

    @Test func noBackendYetIsConnecting() {
        #expect(HomeKitHealthSummary(status: status(nil)).label == "Connecting…")
    }

    @Test func singularDevice() {
        #expect(HomeKitHealthSummary(status: status(.connected, devices: 1)).label == "Connected · 1 device")
    }

    @Test func failedRuntimeIsRed() {
        let summary = HomeKitHealthSummary(status: status(.connected, runtime: .failed("boom")))
        #expect(summary.tone == .bad)
    }

    @Test func carriesTheHealthNumbers() {
        var current = status(.connected)
        current.homeKitHealth = HomeKitHealth(
            state: .connected, authorization: .authorized, homeName: "Home", subscriptionCount: 120,
            reachableCount: 60, unreachableCount: 7, lastError: "x"
        )
        let summary = HomeKitHealthSummary(status: current)
        #expect(summary.homeName == "Home")
        #expect(summary.subscriptionCount == 120)
        #expect(summary.unreachableCount == 7)
        #expect(summary.stateLabel == "Connected")
    }
}
