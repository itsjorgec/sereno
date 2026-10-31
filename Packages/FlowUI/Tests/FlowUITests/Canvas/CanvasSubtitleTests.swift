// CanvasSubtitleTests — node subtitles per type (DESIGN §3; `mockups/shared/sample-flow.js` `summary`) and
// the footer line (D-06, DESIGN §9).

import FlowEngine
@testable import FlowUI
import Testing

@Suite("Canvas subtitles and footers")
struct CanvasSubtitleTests {
    private func summary(_ type: ActionType, _ config: [String: JSONValue]) -> String {
        CanvasSubtitles.summary(for: Action(slug: "a", type: type, name: "A", config: config))
    }

    @Test("Device Event: device · capability condition, the value only when not `changed`")
    func deviceEvent() {
        #expect(summary(.deviceEvent, ["device_id": "hall", "capability": "motion", "condition": "changed"])
            == "hall · motion changed")
        #expect(summary(.deviceEvent, [
            "device_id": "t",
            "capability": "temperature",
            "condition": "greater_than",
            "value": 24,
        ]) == "t · temperature greater_than 24")
        #expect(summary(.deviceEvent, ["device_ids": ["a", "b", "c"], "capability": "on_off"])
            == "3 devices · on_off changed")
        #expect(summary(.deviceEvent, [:]) == "No device · changed")
    }

    @Test("Device Event on \"any\": Any device · the capability by name (ADR 0032 §2)")
    func deviceEventAnyDevice() {
        #expect(summary(.deviceEvent, ["device_id": "any", "capability": "humidity"]) == "Any device · Humidity")
        #expect(summary(.deviceEvent, ["device_id": "any", "capability": "on_off", "condition": "changed"])
            == "Any device · On / off")
        #expect(summary(.deviceEvent, [
            "device_id": "any", "capability": "humidity", "condition": "greater_than", "value": 70,
        ]) == "Any device · Humidity greater_than 70")
        #expect(summary(.deviceEvent, ["device_id": "any"]) == "Any device")
        #expect(summary(.deviceEvent, ["device_id": "any", "capability": "custom(sentinel)"])
            == "Any device · " + DeviceLabels.name(of: .custom("sentinel")))
    }

    @Test("Schedule: solar with signed offset, else mode · expression")
    func schedule() {
        #expect(summary(.schedule, ["mode": "sunset", "offset_minutes": -15]) == "sunset -15m")
        #expect(summary(.schedule, ["mode": "sunrise", "offset_minutes": 10]) == "sunrise +10m")
        #expect(summary(.schedule, ["mode": "sunrise"]) == "sunrise")
        #expect(summary(.schedule, ["mode": "cron", "expression": "0 */1 * * *"]) == "cron · 0 */1 * * *")
        #expect(summary(.schedule, ["expression": "07:30"]) == "daily_at · 07:30")
    }

    @Test("Webhook: methods joined with / and the local path")
    func webhook() {
        #expect(summary(.webhook, ["path": "doorbell"]) == "POST /hooks/doorbell")
        #expect(summary(.webhook, ["path": "x", "methods": ["GET", "PUT"]]) == "GET/PUT /hooks/x")
    }

    @Test("HTTP Request: method and host/path; templates stay raw")
    func httpRequest() {
        #expect(summary(.httpRequest, ["method": "POST", "url": "https://api.example.com/v1/items?x=1"])
            == "POST api.example.com/v1/items")
        #expect(summary(.httpRequest, ["url": "https://example.com/"]) == "GET example.com")
        #expect(summary(.httpRequest, ["method": "GET", "url": "{{ build.url }}"]) == "GET {{ build.url }}")
        #expect(summary(.httpRequest, [:]) == "GET")
    }

    @Test("Device Action: device · capability → value (JSON for non-strings)")
    func deviceAction() {
        #expect(summary(.deviceAction, ["device_id": "lamp", "capability": "on_off", "value": true])
            == "lamp · on_off → true")
        #expect(summary(.deviceAction, ["device_id": "lamp", "capability": "brightness", "value": 42.5])
            == "lamp · brightness → 42.5")
        #expect(summary(.deviceAction, ["device_id": "lamp", "capability": "color", "value": ["h": 10]])
            == "lamp · color → {\"h\":10}")
    }

    @Test("Condition, Transform, Delay, Store, Notify, Send to Flow")
    func logicAndData() {
        #expect(summary(.condition, ["rules": [[:]], "match": "any"]) == "1 rule · any")
        #expect(summary(.condition, [:]) == "0 rules · all")
        #expect(summary(.transform, ["mode": "build", "template": ["a": 1, "b": 2]]) == "build · 2 fields")
        #expect(summary(.transform, ["mode": "extract", "template": "{{ x }}"]) == "extract")
        #expect(summary(.delay, ["duration": "10m"]) == "10m")
        #expect(summary(.delay, ["duration": 30]) == "30s")
        #expect(summary(.delay, ["until": "{{ event.at }}", "duration": "5m"]) == "until {{ event.at }}")
        #expect(summary(.store, ["mode": "upsert", "table": "readings"]) == "upsert → readings")
        #expect(summary(.store, [:]) == "insert")
        #expect(summary(.notify, ["title": "Someone's home"]) == "macos · “Someone's home”")
        #expect(summary(.sendToFlow, ["target_flow": "lights_off", "mode": "fire_and_forget"])
            == "lights_off · fire & forget")
        #expect(summary(.sendToFlow, [:]) == "No Flow · wait")
    }

    @Test("An empty summary falls back to the type label")
    func fallback() {
        #expect(summary(.delay, [:]) == "Delay")
    }

    @Test("Footer: error first, then the note, then Flow return (D-06); nil when empty")
    func footer() {
        #expect(CanvasSubtitles.footer(notes: "", isReturn: false) == nil)
        #expect(CanvasSubtitles.footer(notes: "  ", isReturn: true) == "Flow return")
        #expect(CanvasSubtitles.footer(notes: "Line one\nline two", isReturn: false) == "Line one line two")
        #expect(CanvasSubtitles.footer(notes: "n", isReturn: true, errorMessage: "timed out")
            == "timed out · n · Flow return")
    }

    @Test("The scene uses the summaries and the footer rules")
    func scene() {
        let flow = Flow(
            slug: "f", name: "F",
            actions: [
                Action(slug: "a", type: .delay, name: "A", config: ["duration": "5m"], notes: "wait"),
                Action(slug: "b", type: .notify, name: "B", position: Point(x: 0, y: 200)),
            ],
            edges: [Edge(from: "a", to: "b")],
            returnAction: "b"
        )
        let scene = CanvasScene(flow: flow)
        #expect(scene.node("a")?.subtitle == "5m")
        #expect(scene.node("a")?.footer == "wait")
        #expect(scene.node("b")?.footer == "Flow return")
        #expect(scene.node("b")?.isReturn == true)
    }
}
