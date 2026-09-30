import FlowEngine
import Testing

@Suite("Flow editing")
struct FlowEditingTests {
    private let flow = SampleFlow.eveningMotionLights

    @Test("⌫ deletes and reconnects through (D-04)")
    func removeReconnecting() {
        let result = flow.removingAction("wait_10m", reconnecting: true)
        #expect(result.action("wait_10m") == nil)
        #expect(result.actions.count == 9)
        #expect(result.edges.contains(Edge(from: "lamp_on", port: .default, to: "lamp_off")))
        #expect(!result.edges.contains { $0.from == "wait_10m" || $0.to == "wait_10m" })
        #expect(result.edges.count == 8)
        #expect(result.validate().map(\.code) == SampleFlow.expectedIssueCodes)
    }

    @Test("⇧⌫ leaves the gap (D-04)")
    func removeKeepingGap() {
        let result = flow.removingAction("wait_10m", reconnecting: false)
        #expect(result.actions.count == 9)
        #expect(!result.edges.contains(Edge(from: "lamp_on", port: .default, to: "lamp_off")))
        #expect(result.edges.count == 7)
        #expect(result.validate().contains { $0.code == .unreachableAction && $0.action == "lamp_off" })
    }

    @Test("Reconnecting carries the incoming port and skips the error branch")
    func reconnectionRules() {
        var wired = flow
        wired.actions.append(Action(slug: "on_failure", type: .notify, name: "On failure"))
        wired = wired.addingEdge(Edge(from: "fetch_weather", port: .error, to: "on_failure"))
        let result = wired.removingAction("fetch_weather", reconnecting: true)
        // after_sunset —true→ fetch_weather —default→ build_reading  becomes  after_sunset —true→ build_reading
        #expect(result.edges.contains(Edge(from: "after_sunset", port: .true, to: "build_reading")))
        // the error branch is dropped, not rewired
        #expect(!result.edges.contains(Edge(from: "after_sunset", port: .true, to: "on_failure")))
        #expect(!result.edges.contains { $0.to == "on_failure" })
    }

    @Test("Removing an action clears a Flow return that pointed at it (D-06)")
    func removeClearsReturnAction() {
        let result = flow.removingAction("store_reading", reconnecting: true)
        #expect(result.returnAction == nil)
        #expect(result.edges.contains(Edge(from: "build_reading", port: .default, to: "log_to_sheet")))
        #expect(flow.removingAction("lamp_off", reconnecting: true).returnAction == "store_reading")
        #expect(flow.removingAction("nope", reconnecting: true) == flow)
    }

    @Test("Reconnection never invents a self-edge or an edge into a trigger")
    func reconnectionStaysLegal() {
        var looped = flow
        looped = looped.addingEdge(Edge(from: "lamp_off", port: .default, to: "wait_10m"))
        let result = looped.removingAction("wait_10m", reconnecting: true)
        #expect(!result.edges.contains { $0.from == $0.to })
        #expect(result.validate().allSatisfy { $0.severity == .warning })
    }

    @Test("Renaming rewrites edges, the Flow return and {{ }} references (D-12)")
    func rename() throws {
        let result = flow.renamingAction("fetch_weather", to: "weather")
        #expect(result.action("fetch_weather") == nil)
        #expect(result.action("weather")?.name == "Fetch weather")
        #expect(result.edges.contains(Edge(from: "after_sunset", port: .true, to: "weather")))
        #expect(result.edges.contains(Edge(from: "weather", port: .default, to: "build_reading")))
        #expect(!result.edges.contains { $0.from == "fetch_weather" || $0.to == "fetch_weather" })

        let template = try #require(result.action("build_reading")?.config["template"])
        #expect(template["temperature_c"]?.stringValue == "{{ weather.body.main.temp | round: 1 }}")
        #expect(template["humidity"]?.stringValue == "{{ weather.body.main.humidity }}")
        #expect(template["conditions"]?.stringValue == "{{ weather.body.weather[0].description }}")
        #expect(template["room"]?.stringValue == "{{ trigger.device.room }}")

        let body = try #require(result.action("notify_arrival")?.config["body"]?.stringValue)
        let expectedBody =
            "Living room at {{ lamp_on.confirmed_value }}% · {{ weather.body.main.temp | round: 0 }}°C outside"
        #expect(body == expectedBody)
        let issues = result.validate()
        #expect(issues.map(\.code) == SampleFlow.expectedIssueCodes)
        #expect(issues.first?.message.contains("'weather'") == true)
    }

    @Test("Renaming rewrites the Flow return marker")
    func renameReturnAction() {
        let result = flow.renamingAction("store_reading", to: "persist")
        #expect(result.returnAction == "persist")
        let row = result.action("log_to_sheet")?.config["payload"]?["row"]?.stringValue
        #expect(row == "{{ build_reading }}")
    }

    @Test("Renaming only touches references, never lookalikes")
    func renameIsConservative() {
        var local = Flow(slug: "t", name: "T")
        local.actions = [
            Action(slug: "weather", type: .httpRequest, name: "Weather"),
            Action(
                slug: "uses",
                type: .transform,
                name: "Uses",
                config: [
                    "bare": "{{ weather }}",
                    "spaced": "{{   weather.body }}",
                    "tight": "{{weather|json}}",
                    "bracket": "{{ weather[0] }}",
                    "prefix": "{{ weather_2.x }}",
                    "midword": "{{ my_weather.x }}",
                    "plain": "weather is nice",
                    "filterArgument": "{{ items | filter: \"weather.x == 1\" }}",
                    "number": 42,
                ]
            ),
        ]
        let config = local.renamingAction("weather", to: "forecast").action("uses")?.config
        #expect(config?["bare"]?.stringValue == "{{ forecast }}")
        #expect(config?["spaced"]?.stringValue == "{{   forecast.body }}")
        #expect(config?["tight"]?.stringValue == "{{forecast|json}}")
        #expect(config?["bracket"]?.stringValue == "{{ forecast[0] }}")
        #expect(config?["prefix"]?.stringValue == "{{ weather_2.x }}")
        #expect(config?["midword"]?.stringValue == "{{ my_weather.x }}")
        #expect(config?["plain"]?.stringValue == "weather is nice")
        // Intended (ADR 0022 §5): `filter:`'s argument is an inner expression whose roots are elements,
        // not a reference to the action, so rename leaves it alone.
        #expect(config?["filterArgument"]?.stringValue == "{{ items | filter: \"weather.x == 1\" }}")
        #expect(config?["number"] == 42)
    }

    @Test("Renaming to the same slug, or an absent slug, is a no-op")
    func renameNoOp() {
        #expect(flow.renamingAction("lamp_on", to: "lamp_on") == flow)
        #expect(flow.renamingAction("ghost", to: "phantom") == flow)
    }

    @Test("addingEdge ignores duplicates (DESIGN §5)")
    func addingEdgeIgnoresDuplicates() {
        let existing = Edge(from: "lamp_on", port: .default, to: "wait_10m")
        #expect(flow.addingEdge(existing) == flow)
        let added = flow.addingEdge(Edge(from: "notify_arrival", port: .default, to: "wait_10m"))
        #expect(added.edges.count == flow.edges.count + 1)
        #expect(added.addingEdge(Edge(from: "notify_arrival", port: .default, to: "wait_10m")) == added)
    }

    @Test("normalized() drops duplicate edges and keeps the original order")
    func normalize() {
        var doubled = flow
        doubled.edges.append(Edge(from: "lamp_on", port: .default, to: "wait_10m"))
        doubled.edges.append(Edge(from: "motion_detected", port: .default, to: "after_sunset"))
        #expect(doubled.edges.count == 11)
        #expect(doubled.normalized().edges == flow.edges)
        #expect(flow.normalized() == flow)
    }

    @Test("canConnect enforces the DESIGN §5 connection rules")
    func connectionRules() {
        #expect(flow.canConnect(Edge(from: "lamp_off", port: .default, to: "store_reading")))
        #expect(flow.canConnect(Edge(from: "lamp_off", port: .error, to: "store_reading")))
        #expect(!flow.canConnect(Edge(from: "lamp_off", port: .default, to: "lamp_off")))
        #expect(!flow.canConnect(Edge(from: "lamp_off", port: .default, to: "motion_detected")))
        #expect(!flow.canConnect(Edge(from: "motion_detected", port: .error, to: "lamp_off")))
        #expect(!flow.canConnect(Edge(from: "lamp_off", port: .true, to: "store_reading")))
        #expect(!flow.canConnect(Edge(from: "ghost", port: .default, to: "lamp_off")))
    }
}
