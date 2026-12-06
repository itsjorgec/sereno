// SchemaFixtures — valid sample configs built from `ActionSchemas` for every mode of every type, so the schema
// tests can check them against the engine's typed configs (ADR 0027 §5: one validator).

import FlowEngine
@testable import FlowUI

enum SchemaFixtures {
    /// The keys each typed config in FlowEngine/Config reads (PRD §7), excluding the common footer keys (D-11).
    static let configKeys: [ActionType: Set<String>] = [
        .deviceEvent: [
            "device_id", "capability", "condition", "value", "debounce_ms", "held_for", "only_if_changed",
            "ignore_flow_writes",
        ],
        .schedule: ["mode", "expression", "offset_minutes", "timezone", "days_of_week", "catch_up"],
        .webhook: ["path", "secret", "methods", "respond_with"],
        .httpRequest: [
            "method", "url", "headers", "query", "body", "content_type", "follow_redirects", "fail_on_status",
            "insecure_tls",
        ],
        .deviceAction: ["mode", "device_id", "device_ids", "capability", "value", "verify", "transition_ms"],
        .condition: ["rules", "match"],
        .transform: ["mode", "template"],
        .delay: ["duration", "until"],
        .store: ["table", "each", "row", "mode", "key_fields"],
        .notify: ["channel", "title", "body", "sound", "actions"],
        .sendToFlow: ["target_flow", "payload", "mode"],
        .approval: ["channel", "title", "body", "timeout", "on_timeout", "responders", "labels"],
        .runCommand: ["command", "params"],
    ]

    /// Keys the engine accepts with any JSON value, so a wrong-type probe cannot show they are read.
    static let acceptsAnyValue: Set<String> = ["device_action.value", "send_to_flow.payload"]

    /// Keys left out of the sample because they are an alternative to another (Delay: `duration` or `until`).
    static let alternatives: [ActionType: Set<String>] = [.delay: ["until"]]

    /// The select keys that switch rows on and off for `type`.
    static func modeKeys(_ type: ActionType) -> [String] {
        var keys: [String] = []
        for field in ActionSchemas.fields(for: type) {
            if case let .when(key, _) = field.visibility, !keys.contains(key) {
                keys.append(key)
            }
        }
        return keys
    }

    /// One valid config per option of each mode key (or one config when the type has no mode).
    static func configs(_ type: ActionType) -> [[String: JSONValue]] {
        let fields = ActionSchemas.fields(for: type)
        guard let modeKey = modeKeys(type).first,
              let modeField = fields.first(where: { $0.key == modeKey })
        else { return [config(type, base: [:])] }
        return modeField.kind.options.map { config(type, base: [modeKey: .string($0.value)]) }
    }

    /// A config with a sample for every row visible and enabled under `base` (a disabled row, "Held for" under
    /// Changed, D-136, is one the user cannot fill).
    static func config(_ type: ActionType, base: [String: JSONValue]) -> [String: JSONValue] {
        var config = base
        let skipped = alternatives[type] ?? []
        for field in ActionSchemas.visibleFields(for: type, config: base)
            where config[field.key] == nil && !field.isDisabled
        {
            guard !skipped.contains(field.key) else { continue }
            config[field.key] = sample(field, type: type, config: config)
        }
        return config
    }

    static func sample(_ field: FieldSchema, type: ActionType, config: [String: JSONValue]) -> JSONValue {
        switch field.kind {
        case .text: textSample(field.key, config: config)
        case .template: templateSample(field.key, type: type, config: config)
        case .boolean: field.defaultValue ?? true
        case let .select(options): field.defaultValue ?? .string(options[0].value)
        case .list: .array([.string(field.listOptions.first?.value ?? "id")])
        default: fixedSamples[kindName(field.kind)] ?? .null
        }
    }

    static func kindName(_ kind: FieldKind) -> String {
        if case .number = kind {
            return "number"
        }
        return String(describing: kind)
    }

    static let fixedSamples: [String: JSONValue] = [
        "number": 0,
        "json": ["note": "{{ trigger.value }}"],
        "device": "homekit:lamp:light",
        "capability": "brightness",
        "flow": "other_flow",
        "credential": "api_key",
        "rules": [["left": "{{ trigger.value }}", "operator": ">", "right": "60"]],
        "duration": "5m",
        "capabilityValue": 50,
    ]

    static func textSample(_ key: String, config: [String: JSONValue]) -> JSONValue {
        switch key {
        case "expression":
            switch config["mode"]?.stringValue ?? "daily_at" {
            case "cron": "0 * * * *"
            case "interval": "15m"
            default: "07:30"
            }
        case "timezone": "Europe/Madrid"
        case "fail_on_status": "4xx,5xx"
        case "table": "readings"
        // The Device Event value row is a typed text row until a capability is chosen (D-92).
        case "value": config["condition"]?.stringValue == "between" ? [10, 20] : 30
        default: "my_hook"
        }
    }

    static func templateSample(_ key: String, type: ActionType, config: [String: JSONValue]) -> JSONValue {
        switch (type, key) {
        case (.deviceEvent, "value"): config["condition"]?.stringValue == "between" ? [10, 20] : 30
        case (.httpRequest, "url"): "https://example.com/{{ trigger.value }}"
        case (.delay, "until"): "2026-09-30T18:30:00Z"
        case (.transform, "template"): "{{ trigger.value }}"
        case (.store, "each"): "{{ trigger.value }}"
        default: "Value {{ trigger.value }}"
        }
    }

    /// Wrong-type probes: at least one of them makes the engine report a key it reads.
    static let probes: [JSONValue] = [["probe": true], -1.5, true, "¿probe?", [1]]
}
