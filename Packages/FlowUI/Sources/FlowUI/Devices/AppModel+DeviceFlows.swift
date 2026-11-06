// AppModel+DeviceFlows — "Create Flow from this device" (DESIGN §10): a new Flow with one Device Event trigger,
// opened in the editor; and "View history in Data" (D-85), the route from a device page to Data › Device events.

import DeviceKit
import FlowEngine
import FlowServices

public extension AppModel {
    /// Creates a disabled Flow named after the draft, gives it the draft's Device Event trigger, saves and applies
    /// it, and opens it. `nil` (with a message) on failure.
    @discardableResult
    func createFlow(from draft: DeviceFlowDraft) async -> Flow? {
        guard draft.isValid else { return nil }
        do {
            let created = try await runtime.createFlow(name: draft.flowName)
            guard let saved = await persist(draft.applying(to: created), doing: "create the Flow") else { return nil }
            replace(saved)
            runSummaries[saved.id] = FlowRunSummary.never
            open(saved.id)
            return saved
        } catch {
            report(error, doing: "create the Flow")
            return nil
        }
    }

    /// "View history in Data" on a device page (D-85): Data › Device events filtered to this device (by id) and
    /// capability, newest first; the chips read the device's and the capability's names.
    internal func showHistory(of capability: Capability, on device: Device) {
        showData(.deviceHistory(
            deviceID: device.id.rawValue, deviceName: device.name, capability: capability.stringValue,
            capabilityName: DevicePageLayout.name(of: capability, on: device)
        ))
    }
}
