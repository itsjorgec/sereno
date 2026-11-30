// ApprovalServerConfiguration — the approvals listener's settings, limits and state (ADR 0040 §5).

import FlowStore
import Foundation

/// The listener on `127.0.0.1:<port>` (default 8645, `0` for tests) with ADR 0026 "Hardening" caps and ADR 0040 §5's
/// rate limits. There is no LAN option.
public struct ApprovalServerConfiguration: Sendable, Hashable {
    public static let defaultPort = UInt16(SettingsDefault.approvalsPort)

    public var port: UInt16
    public var maxBodyBytes: Int
    public var maxHeaderBytes: Int
    public var maxHeaderCount: Int
    public var maxConnections: Int
    /// Seconds a connection has to deliver one whole request.
    public var readTimeout: TimeInterval
    /// Requests a minute over the whole port; beyond it every request is `429` with `Retry-After: 60`.
    public var requestsPerMinute: Int
    /// Requests a minute on `/approvals/health`.
    public var healthRequestsPerMinute: Int

    public init(
        port: UInt16 = ApprovalServerConfiguration.defaultPort,
        maxBodyBytes: Int = 1 << 20,
        maxHeaderBytes: Int = 16 << 10,
        maxHeaderCount: Int = 100,
        maxConnections: Int = 32,
        readTimeout: TimeInterval = 10,
        requestsPerMinute: Int = 120,
        healthRequestsPerMinute: Int = 10
    ) {
        self.port = port
        self.maxBodyBytes = maxBodyBytes
        self.maxHeaderBytes = maxHeaderBytes
        self.maxHeaderCount = maxHeaderCount
        self.maxConnections = maxConnections
        self.readTimeout = readTimeout
        self.requestsPerMinute = requestsPerMinute
        self.healthRequestsPerMinute = healthRequestsPerMinute
    }
}

/// What the approvals listener is doing (D-146 "Listener").
public enum ApprovalServerState: Sendable, Hashable {
    /// No enabled Slack, Discord or Teams channel, or the runtime is stopped.
    case off
    case listening(port: UInt16)
    case failed(String)

    /// "off", "listening on 127.0.0.1:8645", "failed: <reason>".
    public var label: String {
        switch self {
        case .off: "off"
        case let .listening(port): "listening on 127.0.0.1:\(port)"
        case let .failed(message): "failed: \(message)"
        }
    }

    /// The bound port while listening.
    public var port: UInt16? {
        if case let .listening(port) = self {
            return port
        }
        return nil
    }
}

/// A sliding one-minute window over the whole port (every request arrives from loopback, so per-address windows mean
/// nothing and no forwarded-for header is trusted, ADR 0040 §5).
struct ApprovalRateWindow: Sendable {
    let limit: Int
    private var stamps: [Date] = []

    init(limit: Int) {
        self.limit = limit
    }

    /// Counts one request at `now` and answers whether it is within the limit.
    mutating func admit(at now: Date) -> Bool {
        // A stamp "from the future" means the clock was set back: dropped, or it would hold the window shut until the
        // clock caught up again (hours or days of `429`).
        stamps.removeAll { now.timeIntervalSince($0) >= 60 || $0 > now }
        guard stamps.count < limit else { return false }
        stamps.append(now)
        return true
    }
}
