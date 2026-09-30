// SampleFlow — copied from FlowEngine's tests (FlowStore cannot depend on FlowFormat or on FlowEngine's test
// target). The 10-step "Evening motion lights" Flow from `mockups/shared/sample-flow.js`.
//
// The fixture reproduces the mockup FLOW verbatim: slugs, types, names, positions, configs, the nine
// edges and `return_action = store_reading` (PRD §4.2 exit criterion).
//
// One deliberate difference: the mockup's Flow-level slug is `evening-motion-lights`, with hyphens.
// `Slug` implements the DESIGN §8 grammar `[a-z][a-z0-9_]*`, which the model applies to Flow slugs
// as well as action slugs, so the fixture uses `evening_motion_lights`. Action slugs are unchanged.

import FlowEngine
import Foundation

enum SampleFlow {
    /// HomeKit ids from `mockups/shared/sample-flow.js`: `homekit:<accessory-UUID>:<service-UUID>`.
    static let motionDeviceID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000001:00000085-0000-1000-8000-0026BB765291"
    static let lampDeviceID = "homekit:6C1E2A7B-4F3D-4C8A-9E21-000000000002:00000043-0000-1000-8000-0026BB765291"

    static let notifyBody =
        "Living room at {{ lamp_on.confirmed_value }}% · {{ fetch_weather.body.main.temp | round: 0 }}°C outside"

    static let notifyNotes = """
    fetch_weather is on a sibling branch — reference resolves to null here (grey pill). \
    Kept on purpose to demo the warning.
    """

    /// The only issue the sample Flow validates with: `notify_arrival.body` reads `fetch_weather`, which
    /// sits on the sibling branch — the mockup's deliberate grey-pill demo (see ``notifyNotes``,
    /// DESIGN §8, ADR 0022 §6). Codes only, so it also holds after a rename.
    static let expectedIssueCodes: [FlowIssue.Code] = [.offPathReference]

    /// The 10-step sample Flow with its nine edges (mockup `FLOW`).
    static var eveningMotionLights: Flow {
        Flow(
            id: flowID(1),
            slug: "evening_motion_lights",
            name: "Evening motion lights",
            description: "Lights and a weather log when motion is seen after sunset.",
            enabled: true,
            version: 14,
            tags: ["living-room", "lights"],
            actions: actions,
            edges: edges,
            returnAction: "store_reading"
        )
    }

    static var actions: [Action] {
        [
            Action(
                id: actionID(1),
                slug: "motion_detected",
                type: .deviceEvent,
                name: "Motion detected",
                config: [
                    "device_id": .string(motionDeviceID),
                    "capability": "motion",
                    "condition": "equals",
                    "value": true,
                    "debounce_ms": 0,
                    "only_if_changed": true,
                ],
                position: Point(x: 550, y: 60)
            ),
            Action(
                id: actionID(2),
                slug: "after_sunset",
                type: .condition,
                name: "After sunset?",
                config: [
                    "match": "all",
                    "rules": [
                        [
                            "left": "{{ now | format_date: 'HH:mm' }}",
                            "operator": ">=",
                            "right": "{{ env.sunset | format_date: 'HH:mm' }}",
                        ],
                        ["left": "{{ trigger.value }}", "operator": "==", "right": "true"],
                    ],
                    "on_error": "stop",
                    "timeout_seconds": 5,
                ],
                position: Point(x: 550, y: 200)
            ),
            Action(
                id: actionID(3),
                slug: "lamp_on",
                type: .deviceAction,
                name: "Lamp on",
                config: [
                    "device_id": .string(lampDeviceID),
                    "capability": "brightness",
                    "value": 60,
                    "transition_ms": 800,
                    "verify": true,
                    "on_error": "retry",
                    "retry": ["count": 2, "backoff": "exponential"],
                    "timeout_seconds": 10,
                ],
                position: Point(x: 210, y: 340)
            ),
            Action(
                id: actionID(4),
                slug: "fetch_weather",
                type: .httpRequest,
                name: "Fetch weather",
                config: [
                    "method": "GET",
                    "url": "https://api.openweathermap.org/data/2.5/weather",
                    "query": [
                        "q": "Chicago,US",
                        "units": "metric",
                        "appid": "{{ credentials.openweather_key }}",
                    ],
                    "headers": ["Accept": "application/json"],
                    "content_type": "json",
                    "follow_redirects": true,
                    "fail_on_status": "5xx",
                    "insecure_tls": false,
                    "on_error": "stop",
                    "timeout_seconds": 10,
                ],
                position: Point(x: 890, y: 340)
            ),
            Action(
                id: actionID(5),
                slug: "notify_arrival",
                type: .notify,
                name: "Welcome home",
                config: [
                    "channel": "macos",
                    "title": "Welcome home",
                    "body": .string(notifyBody),
                    "sound": "default",
                    "on_error": "continue",
                    "timeout_seconds": 5,
                ],
                position: Point(x: 40, y: 480),
                notes: notifyNotes
            ),
            Action(
                id: actionID(6),
                slug: "wait_10m",
                type: .delay,
                name: "Wait 10 minutes",
                config: ["duration": "10m", "on_error": "stop", "timeout_seconds": 900],
                position: Point(x: 380, y: 480)
            ),
            Action(
                id: actionID(7),
                slug: "build_reading",
                type: .transform,
                name: "Build reading",
                config: [
                    "mode": "build",
                    "template": [
                        "room": "{{ trigger.device.room }}",
                        "motion": "{{ trigger.value }}",
                        "temperature_c": "{{ fetch_weather.body.main.temp | round: 1 }}",
                        "humidity": "{{ fetch_weather.body.main.humidity }}",
                        "conditions": "{{ fetch_weather.body.weather[0].description }}",
                        "observed_at": "{{ now }}",
                    ],
                    "on_error": "stop",
                    "timeout_seconds": 5,
                ],
                position: Point(x: 890, y: 480)
            ),
            Action(
                id: actionID(8),
                slug: "lamp_off",
                type: .deviceAction,
                name: "Lamp off",
                config: [
                    "device_id": .string(lampDeviceID),
                    "capability": "on_off",
                    "value": false,
                    "verify": true,
                    "on_error": "continue",
                    "timeout_seconds": 10,
                ],
                position: Point(x: 380, y: 620)
            ),
            Action(
                id: actionID(9),
                slug: "store_reading",
                type: .store,
                name: "Store reading",
                config: [
                    "table": "living_room_readings",
                    "mode": "insert",
                    "row": "{{ build_reading }}",
                    "on_error": "stop",
                    "timeout_seconds": 5,
                ],
                position: Point(x: 890, y: 620)
            ),
            Action(
                id: actionID(10),
                slug: "log_to_sheet",
                type: .sendToFlow,
                name: "Log to sheet",
                config: [
                    "target_flow": "append-to-sheet",
                    "mode": "fire_and_forget",
                    "payload": ["row": "{{ build_reading }}", "source": "{{ flow.slug }}"],
                    "on_error": "continue",
                    "timeout_seconds": 30,
                ],
                position: Point(x: 890, y: 760)
            ),
        ]
    }

    /// The nine edges of the mockup Flow, in fixture order.
    static var edges: [Edge] {
        [
            Edge(from: "motion_detected", port: .default, to: "after_sunset"),
            Edge(from: "after_sunset", port: .true, to: "lamp_on"),
            Edge(from: "after_sunset", port: .true, to: "fetch_weather"),
            Edge(from: "lamp_on", port: .default, to: "notify_arrival"),
            Edge(from: "lamp_on", port: .default, to: "wait_10m"),
            Edge(from: "wait_10m", port: .default, to: "lamp_off"),
            Edge(from: "fetch_weather", port: .default, to: "build_reading"),
            Edge(from: "build_reading", port: .default, to: "store_reading"),
            Edge(from: "store_reading", port: .default, to: "log_to_sheet"),
        ]
    }

    /// Deterministic ids so two builds of the fixture compare equal.
    static func actionID(_ index: Int) -> ActionID {
        ActionID(uuid: uuid(prefix: "A", index: index))
    }

    static func flowID(_ index: Int) -> FlowID {
        FlowID(uuid: uuid(prefix: "F", index: index))
    }

    private static func uuid(prefix: String, index: Int) -> UUID {
        let text = String(format: "%@0000000-0000-4000-8000-%012d", prefix, index)
        return UUID(uuidString: text) ?? UUID()
    }
}
