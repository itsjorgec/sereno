// Dashboard — SQL panels on a 12-column grid (ADR 0031 §1; ADR 0032 §4; D-63 to D-67).
//
// The pure model behind the Dashboards section: `Dashboard` (this file), `Panel`, `GridFrame`,
// `Visualization` and `PanelOptions` (`Panel.swift`), the grid math (`GridLayout.swift`), value checks
// (`Dashboard+Validation.swift`) and the humidity sample panels (`Dashboard+Samples.swift`).
// FlowStore persists it (`dashboards.definition`, ADR 0031 §1), FlowFormat wraps it in
// `sereno.dashboard` (§2) and FlowUI draws it (§4–§6). D-63 (one "Home" dashboard in wave 1), D-64 (grid,
// 2×2 minimum, 6×4 default, float up, keyboard steps), D-65/D-66 (panel card and editor) and D-67
// (series colours) are the UI rows this model serves.

import Foundation

/// A dashboard: a slug, a name, a grid and its panels (ADR 0031 §1).
///
/// `created_at` and `updated_at` are not part of the value: they are columns of the `dashboards` row
/// that FlowStore owns (ADR 0031 §1), as they would otherwise make two saves of the same layout differ.
/// The wire form is `{ id, slug, name, description?, grid, time_range?, panels }`; FlowStore keeps
/// ``definition`` (`{ grid, time_range?, panels }`) in its `definition` JSON column. ``homeID`` is a row column
/// (`dashboards.home_id`, ADR 0041 §7) and, like the timestamps, not part of the wire form: a document never
/// carries a HomeKit id (§9).
public struct Dashboard: Identifiable, Sendable, Hashable {
    /// The row identity, stable across renames.
    public var id: UUID
    /// The dashboard's identifier, unique across dashboards (`dashboards.slug UNIQUE`).
    public var slug: Slug
    /// The display name shown in the breadcrumb (D-63).
    public var name: String
    /// An optional one-line description.
    public var description: String?
    /// The grid configuration (12 columns).
    public var grid: GridLayout.Config
    /// The dashboard time range. Wave 2 (task 8.13, D-70) gives it a type; until then it is kept as
    /// opaque JSON so a document written by a later version round-trips unchanged.
    public var timeRange: JSONValue?
    /// The panels, in declaration order (not necessarily grid order).
    public var panels: [Panel]
    /// The home the dashboard shows (ADR 0041 §7): its panels' `:home` binds this id. `nil` is **All homes**
    /// (`:home` is `NULL`), what every dashboard was before homes existed.
    public var homeID: HomeID?

    /// How long one panel query may run before it fails with "took longer than 2 s" (ADR 0031 §3).
    public static let panelDeadline: Duration = .seconds(2)
    /// The slug of the single wave-1 dashboard (D-63).
    public static let homeSlug: Slug = "home"
    /// The name of the single wave-1 dashboard (D-63).
    public static let homeName = "Home"

    /// Creates a dashboard.
    public init(
        id: UUID = UUID(),
        slug: Slug,
        name: String,
        description: String? = nil,
        grid: GridLayout.Config = GridLayout.Config(),
        timeRange: JSONValue? = nil,
        panels: [Panel] = [],
        homeID: HomeID? = nil
    ) {
        self.id = id
        self.slug = slug
        self.name = name
        self.description = description
        self.grid = grid
        self.timeRange = timeRange
        self.panels = panels
        self.homeID = homeID
    }

    /// A dashboard with no panels on the default 12-column grid.
    public static func makeEmpty(id: UUID = UUID(), slug: Slug, name: String) -> Dashboard {
        Dashboard(id: id, slug: slug, name: name)
    }

    /// The empty wave-1 dashboard, "Home" (`home`) (D-63).
    public static func makeHome(id: UUID = UUID()) -> Dashboard {
        makeEmpty(id: id, slug: homeSlug, name: homeName)
    }

    /// The panel with `id`, or `nil`.
    public func panel(_ id: Panel.ID) -> Panel? {
        panels.first { $0.id == id }
    }
}

// MARK: - Definition

public extension Dashboard {
    /// The part of a dashboard stored in `dashboards.definition` (ADR 0031 §1): everything except the
    /// columns the row already has (`id`, `slug`, `name`, `description`).
    struct Definition: Sendable, Hashable, Codable {
        /// The grid configuration.
        public var grid: GridLayout.Config
        /// The opaque wave-2 time range (see ``Dashboard/timeRange``).
        public var timeRange: JSONValue?
        /// The panels.
        public var panels: [Panel]

        /// Creates a definition.
        public init(grid: GridLayout.Config = GridLayout.Config(), timeRange: JSONValue? = nil, panels: [Panel] = []) {
            self.grid = grid
            self.timeRange = timeRange
            self.panels = panels
        }

        enum CodingKeys: String, CodingKey {
            case grid, panels
            case timeRange = "time_range"
        }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            grid = try container.decodeIfPresent(GridLayout.Config.self, forKey: .grid) ?? GridLayout.Config()
            timeRange = try container.decodeIfPresent(JSONValue.self, forKey: .timeRange)
            panels = try container.decodeIfPresent([Panel].self, forKey: .panels) ?? []
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(grid, forKey: .grid)
            try container.encodeIfPresent(timeRange, forKey: .timeRange)
            try container.encode(panels, forKey: .panels)
        }
    }

    /// Creates a dashboard from its row columns and stored definition.
    init(
        id: UUID, slug: Slug, name: String, description: String?, definition: Definition, homeID: HomeID? = nil
    ) {
        self.init(
            id: id, slug: slug, name: name, description: description, grid: definition.grid,
            timeRange: definition.timeRange, panels: definition.panels, homeID: homeID
        )
    }

    /// The stored part of the dashboard (`dashboards.definition`).
    var definition: Definition {
        get { Definition(grid: grid, timeRange: timeRange, panels: panels) }
        set {
            grid = newValue.grid
            timeRange = newValue.timeRange
            panels = newValue.panels
        }
    }
}

// MARK: - Codable

extension Dashboard: Codable {
    enum CodingKeys: String, CodingKey {
        case id, slug, name, description, grid, panels
        case timeRange = "time_range"
    }

    /// Decodes a dashboard; `grid` defaults to 12 columns and `panels` to none. ``homeID`` is never read or
    /// written here (a row column, ADR 0041 §9), so a decoded dashboard is All homes until its row says otherwise.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            slug: container.decode(Slug.self, forKey: .slug),
            name: container.decode(String.self, forKey: .name),
            description: container.decodeIfPresent(String.self, forKey: .description),
            grid: container.decodeIfPresent(GridLayout.Config.self, forKey: .grid) ?? GridLayout.Config(),
            timeRange: container.decodeIfPresent(JSONValue.self, forKey: .timeRange),
            panels: container.decodeIfPresent([Panel].self, forKey: .panels) ?? []
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(slug, forKey: .slug)
        try container.encode(name, forKey: .name)
        try container.encodeIfPresent(description, forKey: .description)
        try container.encode(grid, forKey: .grid)
        try container.encodeIfPresent(timeRange, forKey: .timeRange)
        try container.encode(panels, forKey: .panels)
    }
}
