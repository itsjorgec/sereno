// RuntimeStatusReport — a Codable projection of `RuntimeStatus` for the diagnostics `runtime` section
// (ADR 0029 §3). Labels, counts and messages only: the Webhook state is its port, never a secret.

import DeviceKit
import FlowEngine
import Foundation

/// `RuntimeStatus` as JSON (ADR 0026 §6, ADR 0029 §3).
public struct RuntimeStatusReport: Sendable, Hashable, Codable {
    /// `starting`, `running`, `stopped` or `failed`.
    public var state: String
    /// The `failed` message, if any.
    public var stateMessage: String?
    /// Backend id → `connected`, `connecting`, …
    public var backendStates: [String: String]
    public var deviceCount: Int
    public var flowCount: Int
    public var enabledFlowCount: Int
    /// Action type raw value → registered triggers.
    public var registeredTriggers: [String: Int]
    public var runningRuns: Int
    public var lastRun: LastRunReport?
    public var storeWriteFailures: Int
    /// `stopped`, `listening on port 8642` or `failed: …`.
    public var webhook: String
    public var homeKit: HomeKitReport?
    public var triggerIssues: [TriggerIssueReport]
    /// The MCP server's state and call counters (ADR 0039 §5); never the token. Optional so a report written before
    /// it existed still decodes.
    public var mcp: MCPReport?

    public init(_ status: RuntimeStatus) {
        switch status.state {
        case .starting: state = "starting"
        case .running: state = "running"
        case .stopped: state = "stopped"
        case .failed: state = "failed"
        }
        if case let .failed(message) = status.state {
            stateMessage = message
        }
        backendStates = status.backendStates.mapValues(\.label)
        deviceCount = status.deviceCount
        flowCount = status.flowCount
        enabledFlowCount = status.enabledFlowCount
        registeredTriggers = status.registeredTriggers
        runningRuns = status.runningRuns
        lastRun = status.lastRun.map(LastRunReport.init)
        storeWriteFailures = status.storeWriteFailures
        webhook = status.webhook.label
        homeKit = status.homeKitHealth.map(HomeKitReport.init)
        triggerIssues = status.triggerIssues.map(TriggerIssueReport.init)
        mcp = MCPReport(status.mcp)
    }

    enum CodingKeys: String, CodingKey {
        case state, webhook, mcp
        case stateMessage = "state_message"
        case backendStates = "backend_states"
        case deviceCount = "device_count"
        case flowCount = "flow_count"
        case enabledFlowCount = "enabled_flow_count"
        case registeredTriggers = "registered_triggers"
        case runningRuns = "running_runs"
        case lastRun = "last_run"
        case storeWriteFailures = "store_write_failures"
        case homeKit = "homekit"
        case triggerIssues = "trigger_issues"
    }
}

public extension RuntimeStatusReport {
    struct LastRunReport: Sendable, Hashable, Codable {
        public var runID: String
        public var status: String
        public var at: Date

        init(_ lastRun: LastRun) {
            runID = lastRun.runID.description
            status = lastRun.status.rawValue
            at = lastRun.at
        }

        enum CodingKeys: String, CodingKey {
            case status, at
            case runID = "run_id"
        }
    }

    struct HomeKitReport: Sendable, Hashable, Codable {
        public var state: String
        /// `authorized`, `not_determined`, `denied` or `restricted`.
        public var authorization: String
        public var homeName: String?
        public var lastEventAt: Date?
        public var subscriptionCount: Int
        public var reachableCount: Int
        public var unreachableCount: Int
        public var lastError: String?

        init(_ health: HomeKitHealth) {
            state = health.state.label
            authorization = switch health.authorization {
            case .authorized: "authorized"
            case .notDetermined: "not_determined"
            case let .denied(restricted): restricted ? "restricted" : "denied"
            }
            homeName = health.homeName
            lastEventAt = health.lastEventAt
            subscriptionCount = health.subscriptionCount
            reachableCount = health.reachableCount
            unreachableCount = health.unreachableCount
            lastError = health.lastError
        }

        enum CodingKeys: String, CodingKey {
            case state, authorization
            case homeName = "home_name"
            case lastEventAt = "last_event_at"
            case subscriptionCount = "subscription_count"
            case reachableCount = "reachable_count"
            case unreachableCount = "unreachable_count"
            case lastError = "last_error"
        }
    }

    struct TriggerIssueReport: Sendable, Hashable, Codable {
        public var flowSlug: String
        public var actionSlug: String
        public var message: String

        init(_ issue: TriggerIssue) {
            flowSlug = issue.flowSlug
            actionSlug = issue.actionSlug
            message = issue.message
        }

        enum CodingKeys: String, CodingKey {
            case message
            case flowSlug = "flow_slug"
            case actionSlug = "action_slug"
        }
    }

    /// `RuntimeStatus.mcp` as JSON (ADR 0039 §5).
    struct MCPReport: Sendable, Hashable, Codable {
        /// `off`, `listening on 127.0.0.1:<port>` or `failed: <reason>`.
        public var state: String
        public var calls: Int
        public var lastTool: String?
        public var lastCallAt: Date?

        init(_ status: MCPStatus) {
            state = status.state.label
            calls = status.calls
            lastTool = status.lastTool
            lastCallAt = status.lastCallAt
        }

        enum CodingKeys: String, CodingKey {
            case state, calls
            case lastTool = "last_tool"
            case lastCallAt = "last_call_at"
        }
    }
}
