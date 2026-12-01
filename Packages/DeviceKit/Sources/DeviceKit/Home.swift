import FlowEngine
import Foundation

// Homes (ADR 0041 §1). A home's key is its `HomeID` (HomeKit's `HMHome.uniqueIdentifier`); its name is display data
// only: two homes may share a name and a home can be renamed. Home ids and names are user data: log them `.private`.

/// The home a device belongs to: its id and its name as last reported (`Device.home`).
public struct HomeRef: Sendable, Hashable, Codable, Identifiable {
    public var id: HomeID
    public var name: String

    public init(id: HomeID, name: String) {
        self.id = id
        self.name = name
    }
}

/// One home as a backend reports it (`DeviceBackend.homes()`) and as `DeviceHub.homes` publishes it.
public struct HomeInfo: Sendable, Hashable, Codable, Identifiable {
    public var id: HomeID
    public var name: String
    /// HomeKit's primary flag (`HMHome.isPrimary`). At most one home should have it; ``HomeInfo/primary(of:)``
    /// falls back to the first home by name when none (or several) does.
    public var isPrimary: Bool
    /// Whether the current user administers the home (`HMHomeAccessControl.isAdministrator`); `nil` when the
    /// backend cannot tell. `false` is a shared home (ADR 0041 open question 2: a "Shared" tag, no blocking).
    public var isAdministrator: Bool?
    /// The devices the hub knows in this home. A backend may report 0; `DeviceHub.homes` fills it from its cache.
    public var deviceCount: Int

    public init(id: HomeID, name: String, isPrimary: Bool = false, isAdministrator: Bool? = nil, deviceCount: Int = 0) {
        self.id = id
        self.name = name
        self.isPrimary = isPrimary
        self.isAdministrator = isAdministrator
        self.deviceCount = deviceCount
    }

    public var ref: HomeRef {
        HomeRef(id: id, name: name)
    }

    enum CodingKeys: String, CodingKey {
        case id, name
        case isPrimary = "is_primary"
        case isAdministrator = "is_administrator"
        case deviceCount = "device_count"
    }

    /// Only `id` and `name` are required (fixtures list homes as `{ "id", "name", "is_primary" }`).
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(HomeID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isPrimary = try container.decodeIfPresent(Bool.self, forKey: .isPrimary) ?? false
        isAdministrator = try container.decodeIfPresent(Bool.self, forKey: .isAdministrator)
        deviceCount = try container.decodeIfPresent(Int.self, forKey: .deviceCount) ?? 0
    }

    /// The display order everywhere: by name (case-insensitive, localized), then id, so equal names stay stable.
    public static func sorted(_ homes: [HomeInfo]) -> [HomeInfo] {
        homes.sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    /// "The primary home" (ADR 0041 §1): the one home flagged primary, else the first by name (``sorted(_:)``);
    /// `nil` when there are no homes. Several flagged homes count as none flagged.
    public static func primary(of homes: [HomeInfo]) -> HomeInfo? {
        let flagged = homes.filter(\.isPrimary)
        return flagged.count == 1 ? flagged[0] : sorted(homes).first
    }
}

/// A change of the hub's home list (`DeviceHub.homeChanges()`): the full list after it, the homes that appeared and
/// the homes that are gone. A home in `removed` vanished from its backend's report (ADR 0041 open question 5); it may
/// come back with the same id after an iCloud hiccup, which is then an `added` home again.
public struct HomeChange: Sendable, Hashable {
    public var homes: [HomeInfo]
    public var added: [HomeRef]
    public var removed: [HomeRef]

    public init(homes: [HomeInfo], added: [HomeRef] = [], removed: [HomeRef] = []) {
        self.homes = homes
        self.added = added
        self.removed = removed
    }

    /// Whether the change only renamed or re-counted homes, without any appearing or disappearing.
    public var isMembershipUnchanged: Bool {
        added.isEmpty && removed.isEmpty
    }
}
