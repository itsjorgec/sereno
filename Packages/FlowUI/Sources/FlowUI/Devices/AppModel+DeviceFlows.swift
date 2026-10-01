// AppModel+DeviceFlows — "Create Flow from this device" (DESIGN §10): a new Flow with one Device Event trigger,
// opened in the editor.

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
}
