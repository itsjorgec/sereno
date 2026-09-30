import Foundation

/// What the sidebar's HomeKit health pill and Settings › HomeKit show (DESIGN §10; PRD §12 "a HomeKit
/// health panel in Settings with last event time and subscription counts"; ADR 0025 §1). Produced by
/// `HomeKitSession.health`; connection state and per-device reachability are independent signals (D-31).
public struct HomeKitHealth: Sendable, Hashable, Codable {
    public var state: BackendState
    public var authorization: HomeKitSession.Authorization
    /// The enumerated homes' names, joined with ", " when there are several (ADR 0025 §2: all homes).
    public var homeName: String?
    public var lastEventAt: Date?
    /// Characteristics with notifications enabled, as last reported by the adapter.
    public var subscriptionCount: Int
    public var reachableCount: Int
    public var unreachableCount: Int
    public var lastError: String?

    public init(
        state: BackendState,
        authorization: HomeKitSession.Authorization,
        homeName: String? = nil,
        lastEventAt: Date? = nil,
        subscriptionCount: Int = 0,
        reachableCount: Int = 0,
        unreachableCount: Int = 0,
        lastError: String? = nil
    ) {
        self.state = state
        self.authorization = authorization
        self.homeName = homeName
        self.lastEventAt = lastEventAt
        self.subscriptionCount = subscriptionCount
        self.reachableCount = reachableCount
        self.unreachableCount = unreachableCount
        self.lastError = lastError
    }
}
