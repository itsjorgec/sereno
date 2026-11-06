// DeviceLogPrivacyTests — the recorder's log lines carry an error's type and code, never its description, which can
// hold a stored value or a table name (project rule: no table names, ids or user data in logs).

@testable import FlowServices
import FlowStore
import Foundation
import Testing

@Suite("Device log privacy")
struct DeviceLogPrivacyTests {
    @Test("a stored value in an error's description never reaches the log summary")
    func storedValueNotLogged() {
        let error = FlowStoreError.invalidStoredValue(
            table: "device_state_log",
            column: "value",
            value: "Front Door 42"
        )
        #expect(String(describing: error).contains("Front Door 42"), "the description does carry the value")
        let summary = DeviceEventRecorder.logSummary(of: error)
        #expect(!summary.contains("Front Door"))
        #expect(!summary.contains("42"))
        #expect(!summary.contains("device_state_log"))
        #expect(summary.hasPrefix("FlowStoreError"))
    }
}
