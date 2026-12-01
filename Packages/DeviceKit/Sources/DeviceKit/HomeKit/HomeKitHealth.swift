import Foundation

/// What the sidebar's HomeKit health pill and Settings › HomeKit show (DESIGN §10; PRD §12 "a HomeKit
/// health panel in Settings with last event time and subscription counts"; ADR 0025 §1). Produced by
/// `HomeKitSession.health`; connection state and per-device reachability are independent signals (D-31).
public struct HomeKitHealth: Sendable, Hashable, Codable {
    public var state: BackendState
    public var authorization: HomeKitSession.Authorization
    /// Every enumerated home, in display order (`HomeInfo.sorted`; ADR 0041 §1). Settings › HomeKit lists them.
    public var homes: [HomeRef]
    /// The homes' names joined with ", " (ADR 0025 §2), `nil` with no home: the one-line form older callers show.
    /// Derived from ``homes`` unless an explicit name was given to the initializer.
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
        homes: [HomeRef] = [],
        homeName: String? = nil,
        lastEventAt: Date? = nil,
        subscriptionCount: Int = 0,
        reachableCount: Int = 0,
        unreachableCount: Int = 0,
        lastError: String? = nil
    ) {
        self.state = state
        self.authorization = authorization
        self.homes = homes
        self.homeName = homeName ?? Self.joinedName(homes)
        self.lastEventAt = lastEventAt
        self.subscriptionCount = subscriptionCount
        self.reachableCount = reachableCount
        self.unreachableCount = unreachableCount
        self.lastError = lastError
    }

    /// `homes`' names joined with ", ", `nil` when there are none.
    public static func joinedName(_ homes: [HomeRef]) -> String? {
        homes.isEmpty ? nil : homes.map(\.name).joined(separator: ", ")
    }

    enum CodingKeys: String, CodingKey {
        case state, authorization, homes, homeName, lastEventAt, subscriptionCount, reachableCount, unreachableCount
        case lastError
    }

    /// `homes` is optional on decode, so a health value coded before ADR 0041 still decodes.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = try container.decode(BackendState.self, forKey: .state)
        authorization = try container.decode(HomeKitSession.Authorization.self, forKey: .authorization)
        homes = try container.decodeIfPresent([HomeRef].self, forKey: .homes) ?? []
        homeName = try container.decodeIfPresent(String.self, forKey: .homeName)
        lastEventAt = try container.decodeIfPresent(Date.self, forKey: .lastEventAt)
        subscriptionCount = try container.decode(Int.self, forKey: .subscriptionCount)
        reachableCount = try container.decode(Int.self, forKey: .reachableCount)
        unreachableCount = try container.decode(Int.self, forKey: .unreachableCount)
        lastError = try container.decodeIfPresent(String.self, forKey: .lastError)
    }
}
