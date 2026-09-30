// RuntimeFactsView.swift — the "Runtime" block under the launch-diagnostics strip (ADR 0026 §6): state, HomeKit
// health, Flows, triggers, runs, store write failures, the Webhook listener and trigger issues.

import DeviceKit
import FlowEngine
import FlowServices
import SwiftUI

struct RuntimeFactsView: View {
    let observer: RuntimeObserver

    private var status: RuntimeStatus {
        observer.status
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Runtime")
                .font(.headline)
                .foregroundStyle(.secondary)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 20, verticalSpacing: 8) {
                row("State", status.state.label, healthy: status.state == .running)
                row("HomeKit", homeKit, healthy: status.backendStates[DeviceKit.homeKitBackendID] == .connected)
                row("Flows", "\(status.enabledFlowCount) enabled / \(status.flowCount) total")
                row("Triggers", triggers)
                row("Running runs", "\(status.runningRuns)")
                row("Last run", lastRun)
                row("Store write failures", "\(status.storeWriteFailures)", healthy: status.storeWriteFailures == 0)
                row("Webhook", status.webhook.label)
                row(
                    "Trigger issues",
                    status.triggerIssues.isEmpty ? "none" : "\(status.triggerIssues.count)",
                    healthy: status.triggerIssues.isEmpty
                )
            }
            ForEach(status.triggerIssues, id: \.self) { issue in
                Text("\(issue.flowSlug).\(issue.actionSlug): \(issue.message)")
                    .font(.caption.monospaced())
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
        }
    }

    private var homeKit: String {
        let state = status.backendStates[DeviceKit.homeKitBackendID]?.label ?? "—"
        var parts = ["\(state) · \(status.deviceCount) devices"]
        if let health = status.homeKitHealth {
            parts.append("\(health.reachableCount) reachable · \(health.unreachableCount) unreachable")
            parts.append("\(health.subscriptionCount) subscriptions")
            if let error = health.lastError {
                parts.append(error)
            }
        }
        return parts.joined(separator: " · ")
    }

    private var triggers: String {
        let types = [ActionType.schedule, .deviceEvent, .webhook]
        return types.map { "\($0.label) \(status.registeredTriggers[$0.rawValue] ?? 0)" }.joined(separator: " · ")
    }

    private var lastRun: String {
        guard let run = status.lastRun else { return "—" }
        let time = run.at.formatted(date: .omitted, time: .standard)
        return "\(run.status.rawValue) at \(time) · \(run.runID.description.prefix(8))"
    }

    private func row(_ label: String, _ value: String, healthy: Bool? = nil) -> some View {
        GridRow {
            Text(label)
                .foregroundStyle(.secondary)
                .gridColumnAlignment(.trailing)
            Text(value)
                .fontDesign(.monospaced)
                .textSelection(.enabled)
            Text(healthy.map { $0 ? "OK" : "FAIL" } ?? "")
                .font(.caption.weight(.bold))
                .foregroundStyle(healthy == true ? Color.green : Color.red)
        }
    }
}
