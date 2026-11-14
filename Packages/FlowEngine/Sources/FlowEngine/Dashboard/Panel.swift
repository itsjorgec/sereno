// Panel — one SQL query and one visualization on the dashboard grid (ADR 0031 §1, §4; D-64 to D-66).

import Foundation

/// A cell rectangle on the dashboard grid, in columns and rows (ADR 0031 §1, D-64).
///
/// `x` and `width` count columns (0 ≤ x, x + width ≤ ``GridLayout/Config/columns``); `y` and `height`
/// count rows of `dashboard.rowH`. On the wire the four are a panel's flat `x`, `y`, `w`, `h` keys. The
/// value itself is unconstrained so a decoded document can be reported on; ``GridLayout`` keeps every
/// frame it produces in bounds.
public struct GridFrame: Sendable, Hashable, Codable, CustomStringConvertible {
    enum CodingKeys: String, CodingKey {
        case x, y
        case width = "w"
        case height = "h"
    }

    /// The first column, from 0.
    public var x: Int
    /// The first row, from 0.
    public var y: Int
    /// The width in columns.
    public var width: Int
    /// The height in rows.
    public var height: Int

    /// Creates a frame.
    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    /// One past the last column (`x + width`).
    public var maxX: Int {
        x + width
    }

    /// One past the last row (`y + height`).
    public var maxY: Int {
        y + height
    }

    /// Whether the two frames share at least one cell. Frames that only touch along an edge do not.
    public func intersects(_ other: GridFrame) -> Bool {
        x < other.maxX && other.x < maxX && y < other.maxY && other.y < maxY
    }

    public var description: String {
        "(\(x), \(y), \(width)×\(height))"
    }
}

/// How a panel draws its query result (ADR 0031 §4). Wave 1 ships these four; `gauge` is reserved for
/// wave 2, and any other raw value fails to decode so a validator can report it (ADR 0031 §2).
public enum Visualization: String, CaseIterable, Sendable, Hashable, Codable {
    /// One big number: the first column of the first row.
    case stat
    /// The result grid (`DataGrid`).
    case table
    /// A bar chart (Swift Charts).
    case bar
    /// A line chart (Swift Charts).
    case line

    /// Raw values a later version will add; still a decoding failure in this one (ADR 0031 §1).
    public static let reserved: Set<String> = ["gauge"]

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        guard let value = Visualization(rawValue: raw) else {
            let known = Visualization.allCases.map(\.rawValue).joined(separator: ", ")
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown visualization \"\(raw)\"; expected one of \(known)"
            )
        }
        self = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Options for a ``Visualization/stat`` panel (ADR 0031 §1, D-66).
public struct StatOptions: Sendable, Hashable, Codable {
    /// A suffix shown after the value, such as `%`.
    public var unit: String?
    /// Fraction digits; `nil` lets the panel choose.
    public var decimals: Int?

    /// Creates stat options.
    public init(unit: String? = nil, decimals: Int? = nil) {
        self.unit = unit
        self.decimals = decimals
    }
}

/// Options for a ``Visualization/bar`` panel: the category and value columns (ADR 0031 §1, D-66) and an optional
/// text column that splits each category into side-by-side bars (D-120). `nil` lets the panel default from the
/// result's column types; a `nil` `seriesBy` draws one bar per row.
public struct BarOptions: Sendable, Hashable, Codable {
    enum CodingKeys: String, CodingKey {
        case x, y
        case seriesBy = "series_by"
    }

    /// The category column.
    public var x: String?
    /// The value column.
    public var y: String?
    /// The column whose values name the series (`series_by`, D-120); absent in older documents.
    public var seriesBy: String?

    /// Creates bar options.
    public init(x: String? = nil, y: String? = nil, seriesBy: String? = nil) {
        self.x = x
        self.y = y
        self.seriesBy = seriesBy
    }
}

/// Options for a ``Visualization/line`` panel: the x column, the value columns drawn as series (ADR 0031 §1, D-66)
/// and the column that splits them into one line per value (D-120). An empty `series` lets the panel default from
/// the result's column types; a `nil` `seriesBy` keeps the inferred split (the first other text column).
public struct LineOptions: Sendable, Hashable, Codable {
    enum CodingKeys: String, CodingKey {
        case x, series
        case seriesBy = "series_by"
    }

    /// The x (usually time) column.
    public var x: String?
    /// The value columns, one line each, in legend order.
    public var series: [String]
    /// The column whose values name the lines (`series_by`, D-120); absent in older documents.
    public var seriesBy: String?

    /// Creates line options.
    public init(x: String? = nil, series: [String] = [], seriesBy: String? = nil) {
        self.x = x
        self.series = series
        self.seriesBy = seriesBy
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        x = try container.decodeIfPresent(String.self, forKey: .x)
        series = try container.decodeIfPresent([String].self, forKey: .series) ?? []
        seriesBy = try container.decodeIfPresent(String.self, forKey: .seriesBy)
    }
}

/// The visualization-specific options of a panel, keyed by visualization so the two cannot disagree
/// (ADR 0031 §1). On the wire it is the plain `options` object; its shape follows `visualization`.
public enum PanelOptions: Sendable, Hashable {
    /// Options of a stat panel.
    case stat(StatOptions)
    /// A table panel has no options (`{}`).
    case table
    /// Options of a bar panel.
    case bar(BarOptions)
    /// Options of a line panel.
    case line(LineOptions)

    /// The visualization these options belong to.
    public var visualization: Visualization {
        switch self {
        case .stat: .stat
        case .table: .table
        case .bar: .bar
        case .line: .line
        }
    }

    /// Empty options for `visualization`.
    public static func defaults(for visualization: Visualization) -> PanelOptions {
        switch visualization {
        case .stat: .stat(StatOptions())
        case .table: .table
        case .bar: .bar(BarOptions())
        case .line: .line(LineOptions())
        }
    }

    /// Decodes the `options` object for `visualization`; unknown keys are ignored.
    static func decode(
        _ visualization: Visualization,
        from container: KeyedDecodingContainer<Panel.CodingKeys>,
        forKey key: Panel.CodingKeys
    ) throws -> PanelOptions {
        guard container.contains(key), try !container.decodeNil(forKey: key) else {
            return defaults(for: visualization)
        }
        switch visualization {
        case .stat: return try .stat(container.decode(StatOptions.self, forKey: key))
        case .table: return .table
        case .bar: return try .bar(container.decode(BarOptions.self, forKey: key))
        case .line: return try .line(container.decode(LineOptions.self, forKey: key))
        }
    }

    /// Encodes the `options` object; a table encodes `{}`.
    func encode(to container: inout KeyedEncodingContainer<Panel.CodingKeys>, forKey key: Panel.CodingKeys) throws {
        switch self {
        case let .stat(options): try container.encode(options, forKey: key)
        case .table: try container.encode([String: String](), forKey: key)
        case let .bar(options): try container.encode(options, forKey: key)
        case let .line(options): try container.encode(options, forKey: key)
        }
    }
}

/// One dashboard panel: a title, a grid frame, one read-only SQL query and one visualization
/// (ADR 0031 §1, D-65).
///
/// The wire form is flat: `{ id, title, x, y, w, h, visualization, sql, refresh_seconds, options }`.
/// `refresh_seconds` is always written, `null` meaning manual, because a missing key decodes to the
/// default of 60 s.
public struct Panel: Identifiable, Sendable, Hashable {
    /// The panel identity, stable across edits and moves.
    public var id: UUID
    /// The header title; the card shows "Untitled panel" when it is empty (D-65).
    public var title: String
    /// Where the panel sits on the grid.
    public var frame: GridFrame
    /// The query; one `SELECT`/`WITH`, run through `UserTables.query` (ADR 0031 §3).
    public var sql: String
    /// Seconds between automatic refreshes; `nil` is manual, otherwise at least ``minimumRefreshSeconds``.
    public var refreshSeconds: Int?
    /// The visualization-specific options; they also decide ``visualization``.
    public var options: PanelOptions

    /// The default auto-refresh interval (ADR 0031 §1).
    public static let defaultRefreshSeconds = 60
    /// The shortest auto-refresh interval (ADR 0031 §1, §7).
    public static let minimumRefreshSeconds = 5
    /// The choices of the editor's Refresh popup, `nil` first for Manual (D-66).
    public static let refreshPresets: [Int?] = [nil, 5, 30, 60, 300, 900, 3600]

    /// Creates a panel.
    public init(
        id: UUID = UUID(),
        title: String = "",
        frame: GridFrame,
        options: PanelOptions,
        sql: String,
        refreshSeconds: Int? = Panel.defaultRefreshSeconds
    ) {
        self.id = id
        self.title = title
        self.frame = frame
        self.options = options
        self.sql = sql
        self.refreshSeconds = refreshSeconds
    }

    /// Creates a panel with empty options for `visualization`.
    public init(
        id: UUID = UUID(),
        title: String = "",
        frame: GridFrame,
        visualization: Visualization,
        sql: String,
        refreshSeconds: Int? = Panel.defaultRefreshSeconds
    ) {
        self.init(
            id: id, title: title, frame: frame, options: .defaults(for: visualization), sql: sql,
            refreshSeconds: refreshSeconds
        )
    }

    /// How the panel draws. Setting a different visualization resets ``options`` to that
    /// visualization's defaults; setting the same one keeps them.
    public var visualization: Visualization {
        get { options.visualization }
        set {
            guard newValue != options.visualization else { return }
            options = .defaults(for: newValue)
        }
    }
}

// MARK: - Codable

extension Panel: Codable {
    enum CodingKeys: String, CodingKey {
        case id, title, x, y, visualization, sql, options
        case width = "w"
        case height = "h"
        case refreshSeconds = "refresh_seconds"
    }

    /// Decodes a panel. `title` defaults to empty, a missing `refresh_seconds` to 60 and a missing
    /// `options` to the visualization's defaults; an unknown visualization throws.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let visualization = try container.decode(Visualization.self, forKey: .visualization)
        let refresh: Int? = if container.contains(.refreshSeconds) {
            try container.decodeNil(forKey: .refreshSeconds)
                ? nil : container.decode(Int.self, forKey: .refreshSeconds)
        } else {
            Panel.defaultRefreshSeconds
        }
        try self.init(
            id: container.decode(UUID.self, forKey: .id),
            title: container.decodeIfPresent(String.self, forKey: .title) ?? "",
            frame: GridFrame(
                x: container.decode(Int.self, forKey: .x),
                y: container.decode(Int.self, forKey: .y),
                width: container.decode(Int.self, forKey: .width),
                height: container.decode(Int.self, forKey: .height)
            ),
            options: PanelOptions.decode(visualization, from: container, forKey: .options),
            sql: container.decode(String.self, forKey: .sql),
            refreshSeconds: refresh
        )
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(title, forKey: .title)
        try container.encode(frame.x, forKey: .x)
        try container.encode(frame.y, forKey: .y)
        try container.encode(frame.width, forKey: .width)
        try container.encode(frame.height, forKey: .height)
        try container.encode(visualization, forKey: .visualization)
        try container.encode(sql, forKey: .sql)
        if let refreshSeconds {
            try container.encode(refreshSeconds, forKey: .refreshSeconds)
        } else {
            try container.encodeNil(forKey: .refreshSeconds)
        }
        try options.encode(to: &container, forKey: .options)
    }
}
