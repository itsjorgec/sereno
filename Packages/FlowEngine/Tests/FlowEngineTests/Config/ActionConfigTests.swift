// ActionConfigTests — HTTP Request, Device Action, Transform, Delay, Store, Notify and Send to Flow configs
// (PRD §7.2 A1, A2, A4–A8).

import FlowEngine
import Testing

@Suite("Action configs")
struct ActionConfigTests {
    // MARK: - HTTP Request

    @Test("HTTP Request: the sample fetch decodes")
    func httpDecodes() throws {
        let decoded = try #require(HTTPRequestConfig(config: [
            "method": "GET", "url": "https://api.openweathermap.org/data/2.5/weather",
            "query": ["q": "Chicago,US", "units": "metric", "appid": "{{ credentials.openweather_key }}", "n": 2],
            "headers": ["Accept": "application/json", "X-Key": "{{ credentials.k }}"],
            "content_type": "json", "follow_redirects": true, "fail_on_status": "5xx", "insecure_tls": false,
        ]))
        #expect(decoded.method == .get)
        #expect(!decoded.url.isTemplate)
        #expect(decoded.headers["X-Key"]?.isTemplate == true)
        #expect(decoded.query["n"] == 2)
        #expect(decoded.contentType == .json)
        #expect(decoded.failOnStatus == [.statusClass(5)])
        #expect(decoded.body == nil)
        #expect(HTTPRequestConfig.actionType == .httpRequest)
    }

    @Test("HTTP Request: defaults and templated URL")
    func httpDefaults() throws {
        let decoded = try #require(HTTPRequestConfig(config: ["url": "{{ trigger.body.callback }}"]))
        #expect(decoded.method == .get)
        #expect(decoded.url.isTemplate)
        #expect(decoded.headers.isEmpty)
        #expect(decoded.query.isEmpty)
        #expect(decoded.followRedirects)
        #expect(!decoded.insecureTLS)
        #expect(decoded.failOnStatus.isEmpty)
        #expect(HTTPRequestConfig(config: ["url": "http://x.local", "fail_on_status": ""])?.failOnStatus == [])
    }

    @Test("HTTP Request: fail_on_status classes and codes")
    func failOnStatus() throws {
        let decoded = try #require(HTTPRequestConfig(config: ["url": "http://h", "fail_on_status": "4XX, 503 ,"]))
        #expect(decoded.failOnStatus == [.statusClass(4), .code(503)])
        #expect(decoded.failOnStatus[0].matches(404))
        #expect(!decoded.failOnStatus[0].matches(503))
        #expect(decoded.failOnStatus[1].matches(503))
        #expect(!decoded.failOnStatus[1].matches(500))
        for bad in ["6xx", "0xx", "99", "600", "4x", "abc", "40４"] {
            let issue = ConfigCheck.only(HTTPRequestConfig.self, ["url": "http://h", "fail_on_status": .string(bad)])
            #expect(issue?.field == "fail_on_status", "\(bad)")
        }
    }

    @Test("HTTP Request: body per content type")
    func httpBody() {
        let url: [String: JSONValue] = ["url": "https://h/p", "method": "POST"]
        func check(_ type: JSONValue, _ body: JSONValue) -> [String] {
            ConfigCheck.fields(HTTPRequestConfig.self, url.merging(["content_type": type, "body": body]) { $1 })
        }
        #expect(check("json", [1, 2]).isEmpty)
        #expect(check("form", ["a": "b"]).isEmpty)
        #expect(check("form", "{{ x }}").isEmpty)
        #expect(check("form", "a=b") == ["body"])
        #expect(check("raw", "hello").isEmpty)
        #expect(check("raw", ["a": 1]) == ["body"])
        #expect(check("xml", "x") == ["content_type"])
    }

    @Test("HTTP Request: issues")
    func httpIssues() {
        #expect(ConfigCheck.fields(HTTPRequestConfig.self, [:]) == ["url"])
        for bad: JSONValue in ["ftp://h/x", "not a url", "https://", "mailto:a@b"] {
            let issue = ConfigCheck.only(HTTPRequestConfig.self, ["url": bad])
            #expect(issue?.message.hasPrefix("expected an http or https URL") == true, "\(bad)")
        }
        #expect(ConfigCheck.fields(HTTPRequestConfig.self, [
            "url": "https://h", "method": "FETCH", "headers": ["X-A": 1, "B": "ok"], "query": ["a": ["x"], "b": [:]],
            "follow_redirects": 1, "insecure_tls": "no", "fail_on_status": 500,
        ]) == [
            "method", "headers[\"X-A\"]", "query[\"a\"]", "query[\"b\"]", "follow_redirects", "fail_on_status",
            "insecure_tls",
        ])
        #expect(ConfigCheck.fields(HTTPRequestConfig.self, ["url": "https://h", "headers": "x", "query": 1]) == [
            "headers", "query",
        ])
    }

    @Test("HTTP Request: declared output shape (PRD §7.2 A1 Emits)")
    func httpShape() {
        #expect(ConfigCheck.keys(HTTPRequestConfig.declaredOutputShape) == ["status", "headers", "body", "duration_ms"])
    }

    // MARK: - Device Action

    @Test("Device Action: single and multiple devices")
    func deviceAction() throws {
        let lamp = try #require(DeviceActionConfig(config: [
            "device_id": .string(SampleFlow.lampDeviceID), "capability": "brightness", "value": 60,
            "transition_ms": 800, "verify": true,
        ]))
        #expect(lamp.deviceIDs == [SampleFlow.lampDeviceID])
        #expect(lamp.value == 60)
        #expect(lamp.transitionMs == 800)
        let many = try #require(DeviceActionConfig(config: [
            "device_ids": ["a", "b"], "capability": "on_off", "value": "{{ trigger.value }}",
        ]))
        #expect(many.deviceIDs == ["a", "b"])
        #expect(many.verify)
        #expect(many.transitionMs == nil)
        #expect(DeviceActionConfig.actionType == .deviceAction)
    }

    @Test("Device Action: issues")
    func deviceActionIssues() {
        #expect(ConfigCheck.fields(DeviceActionConfig.self, [:]) == ["device_id", "capability", "value"])
        #expect(DeviceActionConfig(config: [:]) == nil)
        #expect(ConfigCheck.only(DeviceActionConfig.self, ["device_ids": "a", "capability": "c", "value": 1])?.message
            == "expected an array of strings, got string.")
        let both: [String: JSONValue] = ["device_id": "a", "device_ids": ["b"], "capability": "c", "value": 1]
        #expect(ConfigCheck.only(DeviceActionConfig.self, both)?.message == "use device_id or device_ids, not both.")
        let empty: [String: JSONValue] = ["device_ids": [], "capability": "c", "value": 1]
        #expect(ConfigCheck.only(DeviceActionConfig.self, empty)?.message == "must list at least one device.")
        #expect(ConfigCheck.fields(DeviceActionConfig.self, [
            "device_ids": ["a", ""], "capability": "c", "value": 1, "verify": "y", "transition_ms": -5,
        ]) == ["device_ids[1]", "verify", "transition_ms"])
        #expect(ConfigCheck.fields(DeviceActionConfig.self, ["device_id": 7, "capability": "c", "value": 1]) == [
            "device_id",
        ])
    }

    @Test("Device Action: declared output shape (PRD §7.2 A2 Emits)")
    func deviceActionShape() {
        #expect(ConfigCheck.keys(DeviceActionConfig.declaredOutputShape) == [
            "device", "capability", "requested_value", "confirmed_value", "verified", "latency_ms",
        ])
    }

    // MARK: - Transform

    @Test("Transform: build, extract and pick")
    func transform() throws {
        let build = try #require(TransformConfig(config: ["template": ["room": "{{ trigger.device.room }}"]]))
        #expect(build.mode == .build)
        #expect(build.body == .build(["room": "{{ trigger.device.room }}"]))
        let extract = try #require(TransformConfig(config: ["mode": "extract", "template": "{{ a.b | first }}"]))
        #expect(extract.body == .extract(TemplateField(raw: "{{ a.b | first }}")))
        let pick = try #require(TransformConfig(config: ["mode": "pick", "template": ["a.b", "c"]]))
        #expect(pick.body == .pick(["a.b", "c"]))
        #expect(TransformConfig.actionType == .transform)
        #expect(TransformConfig.declaredOutputShape == "any")
    }

    @Test("Transform: issues")
    func transformIssues() {
        #expect(ConfigCheck.fields(TransformConfig.self, [:]) == ["template"])
        #expect(ConfigCheck.only(TransformConfig.self, ["mode": "extract", "template": "a.b"])?.message
            == "expected a {{ expression }} to extract.")
        #expect(ConfigCheck.fields(TransformConfig.self, ["mode": "extract", "template": ["x"]]) == ["template"])
        #expect(ConfigCheck.fields(TransformConfig.self, ["mode": "extract"]) == ["template"])
        #expect(ConfigCheck.only(TransformConfig.self, ["mode": "pick", "template": []])?.message
            == "must list at least one path.")
        #expect(ConfigCheck.fields(TransformConfig.self, ["mode": "pick", "template": "a.b"]) == ["template"])
        #expect(ConfigCheck.fields(TransformConfig.self, ["mode": "pick"]) == ["template"])
        #expect(ConfigCheck.fields(TransformConfig.self, ["mode": "map", "template": 1]) == ["mode"])
    }

    // MARK: - Delay

    @Test("Delay: duration literal, duration template, until")
    func delay() throws {
        let tenMinutes = try DurationLiteral(seconds: 600)
        let fortyFive = try DurationLiteral(seconds: 45)
        #expect(DelayConfig(config: ["duration": "10m"])?.wait == .duration(tenMinutes))
        #expect(DelayConfig(config: ["duration": 45])?.wait == .duration(fortyFive))
        #expect(DelayConfig(config: ["duration": "{{ a.wait }}"])?.wait == .durationTemplate("{{ a.wait }}"))
        let until = try #require(DelayConfig(config: ["until": "2026-09-30T18:30:00Z"]))
        #expect(until.wait == .until(TemplateField(raw: "2026-09-30T18:30:00Z")))
        #expect(ConfigCheck.isClean(DelayConfig.self, ["until": "2026-09-30T18:30:00.250+02:00"]))
        #expect(ConfigCheck.isClean(DelayConfig.self, ["until": "{{ env.sunset }}"]))
        #expect(DelayConfig.actionType == .delay)
        #expect(ConfigCheck.keys(DelayConfig.declaredOutputShape) == ["delayed_ms", "resumed_at"])
    }

    @Test("Delay: issues")
    func delayIssues() {
        #expect(ConfigCheck.only(DelayConfig.self, [:])?.message == "is required (or until).")
        #expect(ConfigCheck.only(DelayConfig.self, ["duration": "5m", "until": "x"])?.field == "until")
        #expect(ConfigCheck.only(DelayConfig.self, ["duration": "0s"])?.message == "must be greater than zero.")
        #expect(ConfigCheck.fields(DelayConfig.self, ["duration": true]) == ["duration"])
        #expect(ConfigCheck.only(DelayConfig.self, ["until": "tomorrow"])?.message.hasPrefix("expected an ISO-8601")
            == true)
        #expect(ConfigCheck.fields(DelayConfig.self, ["until": 5]) == ["until"])
        #expect(ConfigCheck.fields(DelayConfig.self, ["until": ""]) == ["until"])
    }

    // MARK: - Store

    @Test("Store: insert with a whole-value row template; upsert with key fields")
    func store() throws {
        let insert = try #require(StoreConfig(config: ["table": "living_room_readings", "row": "{{ build_reading }}"]))
        #expect(insert.mode == .insert)
        #expect(insert.keyFields.isEmpty)
        #expect(insert.row == "{{ build_reading }}")
        let upsert = try #require(StoreConfig(config: [
            "table": "sensors", "row": ["id": "{{ trigger.device.id }}"], "mode": "upsert", "key_fields": ["id"],
        ]))
        #expect(upsert.keyFields == ["id"])
        #expect(StoreConfig.actionType == .store)
        #expect(ConfigCheck.keys(StoreConfig.declaredOutputShape) == ["table", "row_id", "inserted_at"])
    }

    @Test("Store: issues")
    func storeIssues() {
        #expect(ConfigCheck.fields(StoreConfig.self, [:]) == ["table", "row"])
        #expect(ConfigCheck.fields(StoreConfig.self, ["table": "Living Room", "row": "plain"]) == ["table", "row"])
        #expect(ConfigCheck.only(StoreConfig.self, ["table": "t", "row": 5])?.message
            == "expected an object or a {{ template }}, got number.")
        #expect(ConfigCheck.fields(StoreConfig.self, ["table": "t", "row": [:], "mode": "upsert"]) == ["key_fields"])
        #expect(ConfigCheck.only(StoreConfig.self, ["table": "t", "row": [:], "mode": "upsert", "key_fields": []])?
            .message == "must list at least one key field.")
        #expect(ConfigCheck.fields(StoreConfig.self, ["table": "t", "row": [:], "mode": "replace"]) == ["mode"])
        #expect(
            ConfigCheck.isClean(StoreConfig.self, ["table": "t", "row": [:], "key_fields": 5]),
            "ignored for insert"
        )
    }

    // MARK: - Notify

    @Test("Notify: title or body, with defaults")
    func notify() throws {
        let decoded = try #require(NotifyConfig(config: [
            "channel": "macos", "title": "Welcome home", "body": .string(SampleFlow.notifyBody), "sound": "Glass",
            "actions": ["Open", "Dismiss"],
        ]))
        #expect(decoded.channel == .macos)
        #expect(decoded.title?.raw == "Welcome home")
        #expect(decoded.body?.isTemplate == true)
        #expect(decoded.sound == "Glass")
        #expect(decoded.actions == ["Open", "Dismiss"])
        let bodyOnly = try #require(NotifyConfig(config: ["body": "Hi", "sound": ""]))
        #expect(bodyOnly.title == nil)
        #expect(bodyOnly.sound == "default")
        #expect(bodyOnly.actions.isEmpty)
        #expect(NotifyConfig.actionType == .notify)
        #expect(ConfigCheck.keys(NotifyConfig.declaredOutputShape) == ["channel", "delivered", "notification_id"])
    }

    @Test("Notify: issues")
    func notifyIssues() {
        #expect(ConfigCheck.only(NotifyConfig.self, [:])?.message == "a notification needs a title or a body.")
        #expect(ConfigCheck.fields(NotifyConfig.self, ["title": " ", "body": ""]) == ["title"])
        #expect(ConfigCheck.fields(NotifyConfig.self, ["title": 5]) == ["title"], "type error only, no second issue")
        #expect(ConfigCheck.fields(NotifyConfig.self, ["title": "t", "channel": "sms", "sound": 1, "actions": [2]]) == [
            "channel", "sound", "actions[0]",
        ])
    }

    // MARK: - Send to Flow

    @Test("Send to Flow: decodes with defaults")
    func sendToFlow() throws {
        let decoded = try #require(SendToFlowConfig(config: [
            "target_flow": "append-to-sheet", "mode": "fire_and_forget",
            "payload": ["row": "{{ build_reading }}"],
        ]))
        #expect(decoded.targetFlow == "append-to-sheet")
        #expect(decoded.mode == .fireAndForget)
        #expect(decoded.payload == ["row": "{{ build_reading }}"])
        let minimal = try #require(SendToFlowConfig(config: ["target_flow": "x"]))
        #expect(minimal.mode == .wait)
        #expect(minimal.payload == [:])
        #expect(SendToFlowConfig.actionType == .sendToFlow)
        #expect(SendToFlowConfig.declaredOutputShape == "any")
    }

    @Test("Send to Flow: issues")
    func sendToFlowIssues() {
        #expect(ConfigCheck.fields(SendToFlowConfig.self, [:]) == ["target_flow"])
        #expect(ConfigCheck.fields(SendToFlowConfig.self, ["target_flow": "x", "mode": "async"]) == ["mode"])
    }
}
