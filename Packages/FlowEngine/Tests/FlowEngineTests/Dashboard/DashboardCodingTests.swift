import FlowEngine
import Foundation
import Testing

@Suite("Dashboard coding (ADR 0031 §1 wire format)")
struct DashboardCodingTests {
    /// The wire-format lock: sorted keys, compact, slashes unescaped (the FlowFormat convention).
    static let fixture = #"""
    {"description":"Humidity","grid":{"columns":12},"id":"00000000-0000-0000-0000-0000000000AA","name":"Home",\#
    "panels":[\#
    {"h":4,"id":"00000000-0000-0000-0000-000000000001","options":{"decimals":1,"unit":"%"},"refresh_seconds":60,\#
    "sql":"SELECT round(avg(value), 1) FROM user_humidity","title":"Average","visualization":"stat",\#
    "w":4,"x":0,"y":0},\#
    {"h":4,"id":"00000000-0000-0000-0000-000000000002","options":{},"refresh_seconds":null,\#
    "sql":"WITH t AS (SELECT 1) SELECT * FROM t","title":"","visualization":"table","w":8,"x":4,"y":0},\#
    {"h":4,"id":"00000000-0000-0000-0000-000000000003","options":{"x":"room","y":"humidity"},"refresh_seconds":5,\#
    "sql":"SELECT room, 1 AS humidity FROM user_humidity","title":"By room","visualization":"bar","w":6,"x":0,"y":4},\#
    {"h":6,"id":"00000000-0000-0000-0000-000000000004","options":{"series":["humidity","temp"],"x":"hour"},\#
    "refresh_seconds":3600,"sql":"SELECT 1","title":"Hourly","visualization":"line","w":6,"x":6,"y":4}\#
    ],"slug":"home","time_range":{"preset":"7d"}}
    """#

    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    static func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(type, from: Data(json.utf8))
    }

    static func encode(_ value: some Encodable) throws -> String {
        try #require(String(bytes: encoder().encode(value), encoding: .utf8))
    }

    @Test("The fixture decodes to the expected value and re-encodes byte for byte")
    func roundTrip() throws {
        let dashboard = try Self.decode(Dashboard.self, Self.fixture)
        #expect(dashboard.id == UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xAA)))
        #expect(dashboard.slug == "home")
        #expect(dashboard.name == "Home")
        #expect(dashboard.description == "Humidity")
        #expect(dashboard.grid.columns == 12)
        #expect(dashboard.timeRange == .object(["preset": .string("7d")]))
        #expect(dashboard.panels.map(\.visualization) == [.stat, .table, .bar, .line])
        #expect(dashboard.panels.map(\.refreshSeconds) == [60, nil, 5, 3600])
        #expect(dashboard.panels[0].options == .stat(StatOptions(unit: "%", decimals: 1)))
        #expect(dashboard.panels[1].options == .table)
        #expect(dashboard.panels[2].options == .bar(BarOptions(x: "room", y: "humidity")))
        #expect(dashboard.panels[3].options == .line(LineOptions(x: "hour", series: ["humidity", "temp"])))
        #expect(dashboard.panels[3].frame == frame(6, 4, 6, 6))
        #expect(dashboard.validationIssues().isEmpty)
        #expect(try Self.encode(dashboard) == Self.fixture)
    }

    @Test("Optional dashboard keys are omitted when nil and default when missing")
    func dashboardDefaults() throws {
        let minimal = try Self.decode(
            Dashboard.self, #"{"id":"00000000-0000-0000-0000-0000000000AA","name":"Home","slug":"home"}"#
        )
        #expect(minimal.grid == GridLayout.Config())
        #expect(minimal.panels.isEmpty)
        #expect(minimal.description == nil)
        #expect(minimal.timeRange == nil)
        let minimalJSON = #"{"grid":{"columns":12},"id":"00000000-0000-0000-0000-0000000000AA","name":"Home","#
            + #""panels":[],"slug":"home"}"#
        #expect(try Self.encode(minimal) == minimalJSON)
        let nullRange = try Self.decode(
            Dashboard.self,
            #"{"id":"00000000-0000-0000-0000-0000000000AA","name":"H","slug":"home","time_range":null,"grid":{}}"#
        )
        #expect(nullRange.timeRange == nil)
        #expect(nullRange.grid.columns == 12)
    }

    @Test("Panel defaults: title empty, refresh 60 when missing, nil when null, options from visualization")
    func panelDefaults() throws {
        let base = #""id":"00000000-0000-0000-0000-000000000001","x":0,"y":0,"w":2,"h":2,"sql":"SELECT 1""#
        let missing = try Self.decode(Panel.self, "{\(base),\"visualization\":\"line\"}")
        #expect(missing.title.isEmpty)
        #expect(missing.refreshSeconds == 60)
        #expect(missing.options == .line(LineOptions()))
        let null = try Self.decode(
            Panel.self, "{\(base),\"visualization\":\"stat\",\"refresh_seconds\":null,\"options\":null}"
        )
        #expect(null.refreshSeconds == nil)
        #expect(null.options == .stat(StatOptions()))
        let extra = try Self.decode(
            Panel.self, "{\(base),\"visualization\":\"table\",\"options\":{\"unit\":\"%\"}}"
        )
        #expect(extra.options == .table)
        let lineNoSeries = try Self.decode(
            Panel.self, "{\(base),\"visualization\":\"line\",\"options\":{\"x\":\"t\"}}"
        )
        #expect(lineNoSeries.options == .line(LineOptions(x: "t")))
        let bar = try Self.decode(Panel.self, "{\(base),\"visualization\":\"bar\",\"options\":{}}")
        #expect(bar.options == .bar(BarOptions()))
    }

    @Test("series_by round-trips on line and bar options and is absent when nil (D-120)")
    func seriesByCoding() throws {
        let base = #""id":"00000000-0000-0000-0000-000000000001","x":0,"y":0,"w":2,"h":2,"sql":"SELECT 1""#
        let line = try Self.decode(
            Panel.self,
            "{\(base),\"visualization\":\"line\",\"options\":{\"x\":\"t\",\"series\":[\"v\"],\"series_by\":\"room\"}}"
        )
        #expect(line.options == .line(LineOptions(x: "t", series: ["v"], seriesBy: "room")))
        #expect(try Self.encode(line).contains(#""series_by":"room""#))
        #expect(try Self.decode(Panel.self, Self.encode(line)) == line)
        let bar = try Self.decode(
            Panel.self, "{\(base),\"visualization\":\"bar\",\"options\":{\"series_by\":\"room\"}}"
        )
        #expect(bar.options == .bar(BarOptions(seriesBy: "room")))
        #expect(try Self.decode(Panel.self, Self.encode(bar)) == bar)
        // Absent in old documents, and not written when nil.
        let old = try Self.decode(Panel.self, "{\(base),\"visualization\":\"line\",\"options\":{\"x\":\"t\"}}")
        guard case let .line(options) = old.options else {
            Issue.record("expected line options")
            return
        }
        #expect(options.seriesBy == nil)
        #expect(try !Self.encode(old).contains("series_by"))
        let plainBar = Panel(frame: frame(0, 0, 2, 2), options: .bar(BarOptions(x: "a")), sql: "SELECT 1")
        #expect(try !Self.encode(plainBar).contains("series_by"))
    }

    @Test("Unknown and reserved visualizations fail to decode", arguments: ["gauge", "pie", "", "STAT"])
    func unknownVisualization(raw: String) {
        let json = #"{"id":"00000000-0000-0000-0000-000000000001","x":0,"y":0,"w":2,"h":2,"sql":"SELECT 1","#
            + #""visualization":"\#(raw)"}"#
        #expect(throws: DecodingError.self) { try Self.decode(Panel.self, json) }
        #expect(Visualization.reserved.contains("gauge"))
        #expect(Visualization(rawValue: raw) == nil)
    }

    @Test("Bad slugs, ids and missing frames fail to decode")
    func malformed() {
        #expect(throws: DecodingError.self) {
            try Self.decode(Dashboard.self, #"{"id":"00000000-0000-0000-0000-0000000000AA","name":"H","slug":"Home"}"#)
        }
        #expect(throws: DecodingError.self) {
            try Self.decode(Dashboard.self, #"{"id":"nope","name":"H","slug":"home"}"#)
        }
        #expect(throws: DecodingError.self) {
            try Self.decode(
                Panel.self,
                #"{"id":"00000000-0000-0000-0000-000000000001","x":0,"y":0,"w":2,"sql":"","visualization":"bar"}"#
            )
        }
    }

    @Test("Definition holds grid, time range and panels, and round-trips through Dashboard")
    func definition() throws {
        var dashboard = try Self.decode(Dashboard.self, Self.fixture)
        let definition = dashboard.definition
        let json = try Self.encode(definition)
        #expect(json.hasPrefix(#"{"grid":{"columns":12},"panels":[{"#))
        #expect(json.hasSuffix(#""time_range":{"preset":"7d"}}"#))
        let decoded = try Self.decode(Dashboard.Definition.self, json)
        #expect(decoded == definition)
        let rebuilt = Dashboard(
            id: dashboard.id, slug: dashboard.slug, name: dashboard.name, description: dashboard.description,
            definition: decoded
        )
        #expect(rebuilt == dashboard)
        #expect(try Self.decode(Dashboard.Definition.self, "{}") == Dashboard.Definition())
        #expect(try Self.encode(Dashboard.Definition()) == #"{"grid":{"columns":12},"panels":[]}"#)
        dashboard.definition = Dashboard.Definition(grid: GridLayout.Config(columns: 6))
        #expect(dashboard.panels.isEmpty)
        #expect(dashboard.grid.columns == 6)
        #expect(dashboard.timeRange == nil)
    }

    @Test("Setting a different visualization resets the options; the same one keeps them")
    func visualizationSetter() {
        var panel = Panel(frame: frame(0, 0, 2, 2), options: .stat(StatOptions(unit: "%")), sql: "SELECT 1")
        #expect(panel.visualization == .stat)
        panel.visualization = .stat
        #expect(panel.options == .stat(StatOptions(unit: "%")))
        panel.visualization = .bar
        #expect(panel.options == .bar(BarOptions()))
        for kind in Visualization.allCases {
            #expect(PanelOptions.defaults(for: kind).visualization == kind)
        }
        #expect(Visualization.allCases.map(\.rawValue) == ["stat", "table", "bar", "line"])
    }

    @Test("Panel and frame basics")
    func basics() {
        let panel = Panel(frame: frame(1, 2, 3, 4), visualization: .table, sql: "SELECT 1")
        #expect(panel.refreshSeconds == Panel.defaultRefreshSeconds)
        #expect(panel.frame.maxX == 4)
        #expect(panel.frame.maxY == 6)
        #expect(panel.frame.description == "(1, 2, 3×4)")
        #expect(Panel.refreshPresets == [nil, 5, 30, 60, 300, 900, 3600])
        #expect(frame(0, 0, 2, 2).intersects(frame(1, 1, 2, 2)))
        #expect(!frame(0, 0, 2, 2).intersects(frame(2, 0, 2, 2)))
        #expect(!frame(0, 0, 2, 2).intersects(frame(0, 2, 2, 2)))
    }

    @Test("Home is an empty 12-column dashboard named Home with slug home (D-63)")
    func home() {
        let id = panelID(9)
        let home = Dashboard.makeHome(id: id)
        #expect(home.id == id)
        #expect(home.slug == "home")
        #expect(home.name == "Home")
        #expect(home.panels.isEmpty)
        #expect(home.grid.columns == 12)
        #expect(home.validationIssues().isEmpty)
        #expect(home.panel(id) == nil)
        let other = Dashboard.makeEmpty(slug: "lab", name: "Lab")
        #expect(other.slug == "lab")
        #expect(Dashboard.panelDeadline == .seconds(2))
    }

    @Test("Humidity panels: stat, bar, line over the chosen source, valid and laid out (ADR 0032 §4)")
    func humidity() {
        for source in Dashboard.HumiditySource.allCases {
            var next: UInt8 = 0
            let panels = Dashboard.humidityPanels(source: source) {
                next += 1
                return panelID(next)
            }
            #expect(panels.map(\.id) == [panelID(1), panelID(2), panelID(3)])
            #expect(panels.map(\.visualization) == [.stat, .bar, .line])
            #expect(panels.frames == [frame(0, 0, 4, 4), frame(4, 0, 8, 4), frame(0, 4, 12, 6)])
            let table = source == .userTable ? "FROM user_humidity" : "FROM builtin_device_events"
            #expect(panels.allSatisfy { $0.sql.contains(table) && Panel.isReadQueryShaped($0.sql) })
            // They follow the dashboard's time range (D-119); only the line groups by :bucket_seconds.
            #expect(panels.allSatisfy { $0.sql.contains("observed_at BETWEEN :from AND :to") })
            #expect(panels.allSatisfy { !$0.sql.contains("'now'") })
            #expect(panels.map { $0.sql.contains(":bucket_seconds") } == [false, false, true])
            #expect(panels[2].sql.contains("GROUP BY (strftime('%s', observed_at) / :bucket_seconds), room"))
            #expect(panels[2].options == .line(LineOptions(x: "bucket", series: ["humidity"], seriesBy: "room")))
            let dashboard = Dashboard(slug: "home", name: "Home", panels: panels)
            #expect(dashboard.validationIssues().isEmpty)
            #expect(GridLayout.isValid(panels, columns: 12))
        }
        let log = Dashboard.humidityPanels(source: .deviceLog)
        #expect(log.allSatisfy { $0.sql.contains("capability = 'humidity' AND kind = 'state'") })
        #expect(log[1].sql.contains("count(*) AS samples"))
        #expect(Set(Dashboard.humidityPanels().map(\.id)).count == 3)
    }
}
