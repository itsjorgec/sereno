// RuntimeStatus — what AppRuntime reports to the diagnostics strip and, later, the health pill (ADR 0026 §6).

import DeviceKit
import FlowEngine
import Foundation

/// A backend that can re-subscribe every notification after a wake (ADR 0025 §2, ADR 0026 §6). The App makes
/// `HomeKitAdapter` conform; FlowServices never imports HomeKit (ADR 0016).
public protocol ResubscribingBackend: DeviceBackend {
    func resubscribeAll() async
}

/// A backend that reports HomeKit-style health for Settings › HomeKit and the health pill (DESIGN §10).
public protocol HealthReporting: DeviceBackend {
    func healthSnapshot() async -> HomeKitHealth
}

/// A trigger `AppRuntime` could not register — shown, never thrown (ADR 0026 §6).
public struct TriggerIssue: Sendable, Hashable {
    public var flowID: FlowID
    public var flowSlug: String
    public var actionSlug: String
    /// `invalid_config`, a solar schedule with no location, a duplicate webhook path, …; never a context value.
    public var message: String

    public init(flowID: FlowID, flowSlug: String, actionSlug: String, message: String) {
        self.flowID = flowID
        self.flowSlug = flowSlug
        self.actionSlug = actionSlug
        self.message = message
    }
}

/// The most recent run event the runtime observed (ADR 0026 §6 "last run").
public struct LastRun: Sendable, Hashable {
    public var runID: RunID
    public var status: RunStatus
    /// The run's `finishedAt` once it ended, else its `startedAt`.
    public var at: Date

    public init(runID: RunID, status: RunStatus, at: Date) {
        self.runID = runID
        self.status = status
        self.at = at
    }
}

/// A snapshot of the running system (ADR 0026 §6).
public struct RuntimeStatus: Sendable, Hashable {
    public enum State: Sendable, Hashable {
        case starting
        case running
        case stopped
        /// `start()` could not open the database or build the system; the message is for the diagnostics strip.
        case failed(String)
    }

    public var state: State = .stopped
    /// Every registered backend's connection state, by backend id.
    public var backendStates: [String: BackendState] = [:]
    /// The first backend that reports health (the HomeKit adapter in the app), if any.
    public var homeKitHealth: HomeKitHealth?
    /// Devices in the hub's cache.
    public var deviceCount = 0
    public var flowCount = 0
    public var enabledFlowCount = 0
    /// Registered triggers by action type raw value (`schedule`, `device_event`, `webhook`).
    public var registeredTriggers: [String: Int] = [:]
    public var runningRuns = 0
    /// Runs paused at an Approval (ADR 0040 §3); not counted in ``runningRuns``.
    public var waitingRuns = 0
    public var lastRun: LastRun?
    /// `RunStore` writes that threw; the runner keeps going, the count makes the fault visible (PLAN slice 3).
    public var storeWriteFailures = 0
    public var webhook: WebhookServerState = .stopped
    public var triggerIssues: [TriggerIssue] = []
    /// The MCP server (ADR 0039 §5): off, listening or failed, and its call counters.
    public var mcp = MCPStatus()
    /// Approval counts, the listener and the channel kinds (ADR 0040 §8): numbers and kinds only.
    public var approvals = ApprovalsStatus()
    /// Every home Sereno knows, removed ones too, with per-home counts (ADR 0041 §8, open question 3). The other
    /// counts here stay totals over all homes. Empty without homes.
    public var homes: [HomeStatus] = []

    public init() {}
}

/// `RuntimeStatus.approvals` (ADR 0040 §8): counts, the listener state and each channel's kind with its enabled flag.
/// No names, ids, hostnames or tokens.
public struct ApprovalsStatus: Sendable, Hashable {
    /// One channel, as its kind and whether it is on.
    public struct Channel: Sendable, Hashable {
        public var kind: String
        public var enabled: Bool

        public init(kind: String, enabled: Bool) {
            self.kind = kind
            self.enabled = enabled
        }
    }

    public var activity = ApprovalsActivity()
    public var listener: ApprovalServerState = .off
    public var channels: [Channel] = []

    public init(
        activity: ApprovalsActivity = ApprovalsActivity(),
        listener: ApprovalServerState = .off,
        channels: [Channel] = []
    ) {
        self.activity = activity
        self.listener = listener
        self.channels = channels
    }
}

public extension RuntimeStatus.State {
    /// `starting`, `running`, `stopped` or `failed: <message>`.
    var label: String {
        switch self {
        case .starting: "starting"
        case .running: "running"
        case .stopped: "stopped"
        case let .failed(message): "failed: \(message)"
        }
    }
}

public extension BackendState {
    /// The console and diagnostics spelling.
    var label: String {
        switch self {
        case .disconnected: "disconnected"
        case .connecting: "connecting"
        case .connected: "connected"
        case .reconnecting: "reconnecting"
        case .notAuthorized: "not authorized"
        }
    }
}

public extension WebhookServerState {
    /// `stopped`, `listening on 127.0.0.1:<port>` style text for diagnostics.
    var label: String {
        switch self {
        case .stopped: "stopped"
        case let .listening(port): "listening on port \(port)"
        case let .failed(message): "failed: \(message)"
        }
    }
}

public extension RuntimeStatus {
    /// The status as `runtime:` console lines (`--runtime-console`, `--run-fixture`).
    var consoleLines: [String] {
        var lines = ["state=\(state.label)"]
        for (backend, state) in backendStates.sorted(by: { $0.key < $1.key }) {
            lines.append("backend \(backend)=\(state.label) devices=\(deviceCount)")
        }
        if let health = homeKitHealth {
            lines.append(
                "homekit state=\(health.state.label) reachable=\(health.reachableCount) "
                    + "unreachable=\(health.unreachableCount) subscriptions=\(health.subscriptionCount)"
                    + (health.lastError.map { " error=\($0)" } ?? "")
            )
        }
        let triggers = registeredTriggers.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
        lines
            .append("flows enabled=\(enabledFlowCount) total=\(flowCount) triggers[\(triggers.joined(separator: ","))]")
        lines.append("webhook \(webhook.label); store_write_failures=\(storeWriteFailures)")
        lines.append(mcp.state.consoleLine)
        if !homes.isEmpty {
            // A count only: home names and ids are user data (ADR 0041 §11).
            lines.append("homes count=\(homes.count)")
        }
        lines.append(
            "approvals pending=\(approvals.activity.pending) waiting_runs=\(waitingRuns) "
                + "listener=\(approvals.listener.label)"
        )
        for issue in triggerIssues {
            lines.append("trigger issue \(issue.flowSlug).\(issue.actionSlug): \(issue.message)")
        }
        return lines
    }
}
