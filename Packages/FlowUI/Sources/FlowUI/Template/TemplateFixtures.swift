// TemplateFixtures — the docs/guides/templates.md sample context as a Flow and a `TemplateContext`, for previews and
// tests of the template editor, autocomplete and inspector (DESIGN §8). UIKit-free.

import FlowEngine

/// A small Flow whose samples are the `docs/guides/templates.md` sample context, seen from its `notify_me` action.
///
/// Path: `desk_lamp` (Device Event) → `weather` → `lamps` → `readings` (HTTP) → `save_row` (Store, never run:
/// declared shape) → `build` (Transform, never run: declared `any`) → `notify_me` (Notify). Off the path:
/// `desk_lamp` → `check` (Condition) → `lamp_off` (Device Action).
public enum TemplateFixtures {
    /// The action whose context ``context`` describes.
    public static let editingAction: Slug = "notify_me"

    /// The fixture Flow.
    public static let flow = Flow(
        slug: "template_demo",
        name: "Template demo",
        actions: [
            Action(slug: "desk_lamp", type: .deviceEvent, name: "Desk lamp changed"),
            Action(slug: "weather", type: .httpRequest, name: "Fetch weather"),
            Action(slug: "lamps", type: .httpRequest, name: "List lamps"),
            Action(slug: "readings", type: .httpRequest, name: "Read temperatures"),
            Action(slug: "save_row", type: .store, name: "Save reading"),
            Action(slug: "build", type: .transform, name: "Build message"),
            Action(slug: "notify_me", type: .notify, name: "Notify me"),
            Action(slug: "check", type: .condition, name: "After sunset?"),
            Action(slug: "lamp_off", type: .deviceAction, name: "Lamp off"),
        ],
        edges: [
            Edge(from: "desk_lamp", to: "weather"),
            Edge(from: "weather", to: "lamps"),
            Edge(from: "lamps", to: "readings"),
            Edge(from: "readings", to: "save_row"),
            Edge(from: "save_row", to: "build"),
            Edge(from: "build", to: "notify_me"),
            Edge(from: "desk_lamp", to: "check"),
            Edge(from: "check", port: .true, to: "lamp_off"),
        ]
    )

    /// The `docs/guides/templates.md` sample context: `trigger` (via `desk_lamp`), `weather`, `lamps`, `readings`,
    /// `env`, `now`, plus `flow`.
    public static let samples: [String: JSONValue] = [
        "desk_lamp": [
            "device": ["name": "Desk lamp", "room": "Office"],
            "capability": "brightness",
            "value": 72,
            "previous_value": 40,
            "state": "on",
            "changed_at": "2026-09-30T18:51:00Z",
            "tags": ["a", "b"],
        ],
        "weather": [
            "status": 200,
            "body": [
                "main": ["temp": 18.44, "humidity": 60],
                "weather": [["description": "clear"]],
                "content-type": "json",
            ],
        ],
        "lamps": [
            "body": [
                "devices": [
                    ["name": "Desk", "state": "on", "level": 72],
                    ["name": "Shelf", "state": "off", "level": 0],
                    ["name": "Floor", "state": "on", "level": 35],
                ],
            ],
        ],
        "readings": ["body": ["temps": [18.4, 21.2, 19.9]]],
        "env": ["timezone": "Europe/Madrid", "sunrise": "07:42", "sunset": "18:51"],
        "now": "2026-09-30T18:40:00Z",
        "flow": [
            "name": "Template demo",
            "slug": "template_demo",
            "run_id": "run_0193",
            "started_at": "2026-09-30T18:40:00Z",
        ],
    ]

    /// Credential names known to the fixture (values are never shown).
    public static let credentialNames = ["openweather_key", "sheets_token"]

    /// The context of ``editingAction``.
    public static var context: TemplateContext {
        TemplateContext.make(
            flow: flow,
            action: editingAction,
            samples: samples,
            credentialNames: credentialNames
        )
    }

    /// A template exercising every pill state: resolved, filtered, off-path and unknown.
    public static let mixedTemplate =
        "Brightness {{ trigger.value }}% · {{ weather.body.main.temp | round: 1 }}°C · "
            + "{{ lamp_off.verified }} · {{ trigger.nope }}"
}
