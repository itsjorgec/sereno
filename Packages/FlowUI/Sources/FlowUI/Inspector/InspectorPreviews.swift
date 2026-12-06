// InspectorPreviews — one #Preview per action type over the docs/guides/templates.md fixture Flow (`TemplateFixtures`),
// with its samples, plus Flow settings and multi-select.

import FlowEngine
import SwiftUI

/// The fixture Flow with a config on every action and one action of each type the fixture lacks.
@MainActor
enum InspectorPreviewData {
    static var flow: Flow {
        var flow = TemplateFixtures.flow
        let configs: [Slug: [String: JSONValue]] = [
            "desk_lamp": [
                "device_id": "homekit:desk:light",
                "capability": "brightness",
                "condition": "greater_than",
                "value": 60,
            ],
            "weather": [
                "method": "GET",
                "url": "https://api.example.com/weather?key={{ credentials.openweather_key }}",
                "headers": ["Accept": "application/json"],
            ],
            "lamps": ["url": "https://bridge.local/lamps"],
            "readings": ["url": "https://sensors.local/{{ trigger.device.room }}"],
            "save_row": ["table": "readings", "row": ["temp": "{{ weather.body.main.temp }}"], "mode": "insert"],
            "build": ["mode": "build", "template": ["text": "It is {{ weather.body.main.temp | round: 1 }}°C"]],
            "notify_me": ["title": "Desk lamp {{ trigger.value }}%", "body": "{{ build.text }}\n{{ trigger.nope }}"],
            "check": ["match": "all", "rules": [
                ["left": "{{ trigger.value }}", "operator": ">", "right": "60"],
                ["left": "{{ env.sunset }}", "operator": "is_not_null"],
            ]],
            "lamp_off": [
                "device_id": "homekit:desk:light",
                "capability": "on_off",
                "value": false,
                "on_error": "retry",
                "retry": ["count": 2, "backoff": "fixed"],
                "timeout_seconds": 10,
            ],
        ]
        for index in flow.actions.indices {
            flow.actions[index].config = configs[flow.actions[index].slug] ?? [:]
        }
        flow.actions += [
            Action(
                slug: "every_morning",
                type: .schedule,
                name: "Every morning",
                config: ["mode": "daily_at", "expression": "07:30", "days_of_week": ["Mon", "Fri"]]
            ),
            Action(
                slug: "hook",
                type: .webhook,
                name: "Doorbell hook",
                config: ["path": "doorbell", "secret": "missing"]
            ),
            Action(slug: "pause", type: .delay, name: "Wait a bit", config: ["duration": "5m"]),
            Action(
                slug: "hand_off",
                type: .sendToFlow,
                name: "Hand off",
                config: ["target_flow": "other", "mode": "wait"]
            ),
        ]
        flow.edges += [Edge(from: "notify_me", to: "pause"), Edge(from: "pause", to: "hand_off")]
        return flow
    }

    static func document(selecting slugs: Set<Slug>) -> EditorDocument {
        let document = EditorDocument(flow: flow, runtime: nil, clipboard: MemoryClipboard(), autosaveDelay: nil)
        document.setSelection(slugs)
        return document
    }
}

/// A preview host feeding the fixture samples to the inspector.
private struct InspectorPreview: View {
    let slugs: Set<Slug>
    @State private var document: EditorDocument
    @State private var data = InspectorData()

    init(_ slugs: Set<Slug>) {
        self.slugs = slugs
        _document = State(initialValue: InspectorPreviewData.document(selecting: slugs))
    }

    var body: some View {
        Group {
            let selected = document.flow.actions.filter { slugs.contains($0.slug) }
            if selected.count == 1, let action = selected.first {
                ActionInspector(document: document, model: nil, action: action, data: data)
            } else {
                InspectorView(document: document, model: nil)
            }
        }
        .frame(width: DesignTokens.Metrics.inspectorWidth, height: DesignTokens.Metrics.minimumWindow.height)
        .background(DesignTokens.Colors.surface)
        .onAppear {
            data.apply(
                InspectorSamples(samples: TemplateFixtures.samples, inputs: [:], run: nil),
                credentialNames: TemplateFixtures.credentialNames
            )
        }
    }
}

#Preview("Device Event") { InspectorPreview(["desk_lamp"]) }
#Preview("Schedule") { InspectorPreview(["every_morning"]) }
#Preview("Webhook") { InspectorPreview(["hook"]) }
#Preview("HTTP Request") { InspectorPreview(["weather"]) }
#Preview("Device Action") { InspectorPreview(["lamp_off"]) }
#Preview("Condition") { InspectorPreview(["check"]) }
#Preview("Transform") { InspectorPreview(["build"]) }
#Preview("Delay") { InspectorPreview(["pause"]) }
#Preview("Store") { InspectorPreview(["save_row"]) }
#Preview("Notify — dark") { InspectorPreview(["notify_me"]).preferredColorScheme(.dark) }
#Preview("Send to Flow") { InspectorPreview(["hand_off"]) }
#Preview("Flow settings") { InspectorPreview([]) }
#Preview("Multi-select") { InspectorPreview(["weather", "lamps", "check"]) }
