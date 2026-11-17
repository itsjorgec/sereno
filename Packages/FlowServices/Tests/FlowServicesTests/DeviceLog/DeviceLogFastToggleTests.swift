// DeviceLogFastToggleTests — a light switched on and off within a second (owner, 2026-11-16 21:42) is two log rows,
// even when both changes reach the recorder in the same tick with the same timestamp.

import DeviceKit
import FlowEngine
import FlowServices
import FlowStore
import Foundation
import SimulatedBackend
import Testing

@Suite("Device log: fast on/off")
struct DeviceLogFastToggleTests {
    typealias Fix = DeviceLogFixture

    @Test("on then off in the same tick and instant: two state rows, on then off")
    func onThenOffIsTwoRows() async throws {
        let harness = try await RecorderHarness.make()
        await harness.recorder.start()
        try await harness.waitForStats("the start-time refresh") { $0.buffered == 0 }
        let at = Fix.t0.addingTimeInterval(5)
        await harness.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .onOff, value: true, previous: false, at: at
        ))
        await harness.backend.simulate(.stateChanged(
            device: Fix.lampID, capability: .onOff, value: false, previous: true, at: at
        ))
        try await harness.waitForStats("two buffered rows") { $0.buffered == 2 }
        await harness.recorder.stop()

        let rows = try await harness.entries().filter { $0.kind == .state && $0.capability == "on_off" }
        #expect(rows.count == 2)
        #expect(Set(rows.map(\.value)) == [.bool(true), .bool(false)])
        let off = try #require(rows.first { $0.value == .bool(false) })
        #expect(off.previous == .bool(true))
        #expect(off.observedAt == at)
    }
}
