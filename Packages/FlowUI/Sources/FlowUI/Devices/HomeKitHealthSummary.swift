// HomeKitHealthSummary — the health pill's text and tone (DESIGN §10: green "Connected · N devices", amber
// "Connecting…" / "Reconnecting…", red "Not authorized") plus the detail lines Settings › HomeKit shows. Pure,
// built from `RuntimeStatus`; the sidebar and Settings share it.

import DeviceKit
import FlowServices
import Foundation

public struct HomeKitHealthSummary: Sendable, Hashable {
    public enum Tone: Sendable, Hashable {
        case good
        case pending
        case bad
    }

    public var tone: Tone
    public var label: String
    /// The HomeKit backend's state; `nil` before the runtime reports it.
    public var state: BackendState?
    public var homeName: String?
    public var lastEventAt: Date?
    public var subscriptionCount: Int
    public var reachableCount: Int
    public var unreachableCount: Int
    public var lastError: String?

    public init(
        tone: Tone, label: String, state: BackendState? = nil, homeName: String? = nil, lastEventAt: Date? = nil,
        subscriptionCount: Int = 0, reachableCount: Int = 0, unreachableCount: Int = 0, lastError: String? = nil
    ) {
        self.tone = tone
        self.label = label
        self.state = state
        self.homeName = homeName
        self.lastEventAt = lastEventAt
        self.subscriptionCount = subscriptionCount
        self.reachableCount = reachableCount
        self.unreachableCount = unreachableCount
        self.lastError = lastError
    }

    /// Whether the first-launch HomeKit permission sheet applies (#33).
    public static func needsHomeKitPermission(_ status: RuntimeStatus) -> Bool {
        status.backendStates[DeviceKit.homeKitBackendID] == .notAuthorized
    }

    public init(status: RuntimeStatus) {
        let health = status.homeKitHealth
        let state = status.backendStates[DeviceKit.homeKitBackendID] ?? health?.state
        self.state = state
        homeName = health?.homeName
        lastEventAt = health?.lastEventAt
        subscriptionCount = health?.subscriptionCount ?? 0
        reachableCount = health?.reachableCount ?? 0
        unreachableCount = health?.unreachableCount ?? 0
        lastError = health?.lastError
        if case .failed = status.state {
            tone = .bad
            label = "Runtime stopped"
            return
        }
        switch state {
        case .connected:
            tone = .good
            label = "Connected · \(status.deviceCount) \(status.deviceCount == 1 ? "device" : "devices")"
        case .notAuthorized:
            tone = .bad
            label = "Not authorized"
        case .reconnecting, .disconnected:
            tone = .pending
            label = "Reconnecting…"
        case .connecting, .none:
            tone = .pending
            label = "Connecting…"
        }
    }

    /// "Connected", "Reconnecting", … for a state row.
    public var stateLabel: String {
        switch state {
        case .connected: "Connected"
        case .connecting, .none: "Connecting"
        case .reconnecting: "Reconnecting"
        case .disconnected: "Disconnected"
        case .notAuthorized: "Not authorized"
        }
    }
}
