// DeviceEventRecorder+LegacyRewrite — which stored Flows the per-device ADR 0034 §7 rewrite changed. FlowStore's
// `AppDatabase.rewriteLegacyCapabilities` returns counts only, so the recorder reads the Flows that name the device
// before the rewrite and compares their capabilities after it.

import FlowEngine
import FlowStore
import Foundation

extension DeviceEventRecorder {
    /// Each Device Event / Device Action's stored `capability`, by action, of the Flows with a step naming one of
    /// `devices` (`device_id` or `device_ids`). A failed read is logged and yields nothing.
    static func capabilities(
        naming devices: Set<String>, in repository: FlowRepository
    ) async -> [FlowID: [ActionID: String]] {
        let all: [Flow]
        switch await Task(operation: { try await repository.allFlows() }).result {
        case let .success(flows):
            all = flows
        case let .failure(error):
            logger.error("flows not read for the legacy rewrite: \(logSummary(of: error), privacy: .public)")
            return [:]
        }
        var result: [FlowID: [ActionID: String]] = [:]
        for flow in all where flow.actions.contains(where: { names($0, devices) }) {
            result[flow.id] = capabilities(of: flow)
        }
        return result
    }

    /// ``capabilities(of:)`` of the stored Flows `ids`, read again; a Flow that is gone or fails to read is absent.
    static func capabilities(
        of ids: [FlowID], in repository: FlowRepository
    ) async -> [FlowID: [ActionID: String]] {
        var result: [FlowID: [ActionID: String]] = [:]
        for id in ids {
            if case let .success(flow?) = await Task(operation: { try await repository.flow(id: id) }).result {
                result[id] = capabilities(of: flow)
            }
        }
        return result
    }

    static func capabilities(of flow: Flow) -> [ActionID: String] {
        var result: [ActionID: String] = [:]
        for action in flow.actions where action.type == .deviceEvent || action.type == .deviceAction {
            if let capability = action.config["capability"]?.stringValue {
                result[action.id] = capability
            }
        }
        return result
    }

    static func names(_ action: Action, _ devices: Set<String>) -> Bool {
        guard action.type == .deviceEvent || action.type == .deviceAction else { return false }
        if let id = action.config["device_id"]?.stringValue, devices.contains(id) {
            return true
        }
        return action.config["device_ids"]?.arrayValue?.contains { $0.stringValue.map(devices.contains) ?? false }
            ?? false
    }
}
