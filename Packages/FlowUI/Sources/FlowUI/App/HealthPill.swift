// HealthPill — the sidebar's HomeKit health pill (DESIGN §10: green "Connected · N devices", amber
// "Reconnecting…", red "Not authorized") and the first-launch permission trigger (#33), from RuntimeStatus.

import DeviceKit
import FlowServices

/// What the health pill shows.
public struct HealthPill: Sendable, Hashable {
    public enum Tone: Sendable, Hashable {
        case good
        case pending
        case bad
    }

    public var tone: Tone
    public var label: String

    public init(tone: Tone, label: String) {
        self.tone = tone
        self.label = label
    }

    /// The pill for `status`, reading the HomeKit backend (`DeviceKit.homeKitBackendID`).
    public init(status: RuntimeStatus) {
        if case .failed = status.state {
            self.init(tone: .bad, label: "Runtime stopped")
            return
        }
        switch status.backendStates[DeviceKit.homeKitBackendID] {
        case .connected:
            let noun = status.deviceCount == 1 ? "device" : "devices"
            self.init(tone: .good, label: "Connected · \(status.deviceCount) \(noun)")
        case .notAuthorized:
            self.init(tone: .bad, label: "Not authorized")
        case .connecting, .none:
            self.init(tone: .pending, label: "Connecting…")
        case .reconnecting, .disconnected:
            self.init(tone: .pending, label: "Reconnecting…")
        }
    }

    /// Whether the first-launch HomeKit permission sheet applies (#33).
    public static func needsHomeKitPermission(_ status: RuntimeStatus) -> Bool {
        status.backendStates[DeviceKit.homeKitBackendID] == .notAuthorized
    }
}
