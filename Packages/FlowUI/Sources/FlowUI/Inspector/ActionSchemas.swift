// ActionSchemas — the CONFIGURATION form of each of the 11 action types (DESIGN §8, ADR 0027 §5, PRD §7). The
// rows mirror the typed configs in FlowEngine/Config (the single validator) and the mockup's field kinds
// (`mockups/shared/sample-flow.js`); the common `on_error` / `retry` / `timeout_seconds` keys never appear here
// (D-11, inspector footer). UIKit-free.

import FlowEngine

/// One ``FieldSchema`` list per ``ActionType`` (DESIGN §8).
public enum ActionSchemas {
    /// The common keys every action carries in its config; footer-only (D-11).
    public static let commonKeys: Set<String> = ["on_error", "retry", "timeout_seconds"]

    /// The form rows of `type`, in display order (every mode's rows; see ``visibleFields(for:)``).
    public static func fields(for type: ActionType) -> [FieldSchema] {
        table[type] ?? []
    }

    /// Every type's rows; a type missing here fails `ActionSchemasTests`.
    static let table: [ActionType: [FieldSchema]] = [
        .deviceEvent: deviceEvent, .schedule: schedule, .webhook: webhook, .httpRequest: httpRequest,
        .deviceAction: deviceAction, .condition: condition, .transform: transform, .delay: delay, .store: store,
        .notify: notify, .sendToFlow: sendToFlow,
    ]

    /// The rows of `action`'s form that show for its current config (mode-dependent rows hidden).
    public static func visibleFields(for action: Action) -> [FieldSchema] {
        visibleFields(for: action.type, config: action.config)
    }

    /// The rows of `type` that show for `config`.
    public static func visibleFields(for type: ActionType, config: [String: JSONValue]) -> [FieldSchema] {
        let all = fields(for: type)
        return all.filter { isVisible($0, config: config, among: all) }
    }

    /// Whether `field` shows for `config`; a controlling select reads its default when absent.
    public static func isVisible(_ field: FieldSchema, config: [String: JSONValue], among all: [FieldSchema]) -> Bool {
        switch field.visibility {
        case .always:
            return true
        case let .when(key, values):
            let fallback = all.first { $0.key == key }?.defaultValue
            let current = config[key].flatMap { $0.isNull ? nil : $0 } ?? fallback
            return current?.stringValue.map(values.contains) ?? false
        }
    }

    /// The visible row that edits `key` (a top-level config key), if any.
    public static func field(_ key: String, of action: Action) -> FieldSchema? {
        visibleFields(for: action).first { $0.writtenKeys.contains(key) }
    }

    // MARK: - Shared options

    static func options(_ values: [String]) -> FieldKind {
        .select(values.map(FieldKind.Option.init))
    }

    static func options<E: RawRepresentable & CaseIterable>(_: E.Type) -> FieldKind where E.RawValue == String {
        options(E.allCases.map(\.rawValue))
    }

    /// Three-letter day chips; the engine reads them in any case (ADR 0024), the mockup writes `Mon`.
    static let weekdays: [FieldKind.Option] = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        .map(FieldKind.Option.init)

    static let methods: [FieldKind.Option] = HTTPMethod.allCases.map { FieldKind.Option($0.rawValue) }

    // MARK: - Triggers (PRD §7.1)

    static let deviceEvent: [FieldSchema] = [
        FieldSchema("device_id", "Device", .device, required: true),
        FieldSchema("capability", "Capability", .capability, required: true),
        FieldSchema(
            "condition", "Condition", options(DeviceEventConfig.Condition.self),
            default: .string(DeviceEventConfig.Condition.changed.rawValue)
        ),
        FieldSchema(
            "value", "Value", .template,
            help: "Compared against the new value. between takes [low, high].",
            required: true,
            visible: .when(key: "condition", isOneOf: Set(
                DeviceEventConfig.Condition.allCases.filter { $0 != .changed }.map(\.rawValue)
            )),
            coding: .typedLiteral
        ),
        FieldSchema("debounce_ms", "Debounce", .number(unit: "ms"), default: 0),
        FieldSchema("only_if_changed", "Only if changed", .boolean, default: true),
    ]

    static let schedule: [FieldSchema] = [
        FieldSchema(
            "mode", "Mode", options(ScheduleConfig.Mode.self),
            default: .string(ScheduleConfig.Mode.dailyAt.rawValue)
        ),
        FieldSchema(
            "expression", "Expression", .text,
            help: "cron: \"0 */1 * * *\" · interval: \"15m\" · daily_at: \"07:30\"",
            required: true,
            visible: .when(key: "mode", isOneOf: ["cron", "interval", "daily_at"]),
            placeholder: "07:30"
        ),
        FieldSchema(
            "offset_minutes", "Offset", .number(unit: "min"),
            help: "Minutes after the solar event; negative for before.",
            default: 0,
            visible: .when(key: "mode", isOneOf: ["sunrise", "sunset"])
        ),
        FieldSchema("timezone", "Time zone", .text, default: "System", placeholder: "System"),
        FieldSchema("days_of_week", "Days", .list, help: "None selected = every day.", listOptions: weekdays),
        FieldSchema("catch_up", "Catch up one missed run", .boolean, default: false),
    ]

    static let webhook: [FieldSchema] = [
        FieldSchema(
            "path", "Path", .text, help: "http://127.0.0.1:8642/hooks/<path>", required: true, placeholder: "my_hook"
        ),
        FieldSchema("secret", "Secret", .credential, help: "Checked as X-Sereno-Secret header or ?secret="),
        FieldSchema("methods", "Methods", .list, default: ["POST"], listOptions: methods),
        FieldSchema(
            "respond_with", "Respond", options(WebhookConfig.Response.self),
            default: .string(WebhookConfig.Response.immediately.rawValue)
        ),
    ]

    // MARK: - Actions (PRD §7.2)

    static let httpRequest: [FieldSchema] = [
        FieldSchema("method", "Method", options(HTTPMethod.self), default: "GET"),
        FieldSchema("url", "URL", .template, required: true, placeholder: "https://"),
        FieldSchema("query", "Query", .json, default: [:], template: true),
        FieldSchema("headers", "Headers", .json, default: [:], template: true),
        FieldSchema(
            "body", "Body", .json, template: true,
            visible: .when(key: "content_type", isOneOf: ["json", "form"]), variant: "json"
        ),
        FieldSchema(
            "body", "Body", .template, multiline: true,
            visible: .when(key: "content_type", isOneOf: ["raw"]), variant: "raw"
        ),
        FieldSchema(
            "content_type", "Content type", options(HTTPRequestConfig.ContentType.self),
            default: .string(HTTPRequestConfig.ContentType.json.rawValue)
        ),
        FieldSchema("follow_redirects", "Follow redirects", .boolean, default: true),
        FieldSchema(
            "fail_on_status", "Fail on status", .text,
            help: "e.g. 4xx,5xx. Empty = never fail on status.", placeholder: "4xx,5xx"
        ),
        FieldSchema("insecure_tls", "Allow insecure TLS", .boolean, default: false, warnsWhenOn: true),
    ]

    static let deviceAction: [FieldSchema] = [
        FieldSchema("device_id", "Device", .device, required: true, allowsMultiple: true, relatedKeys: ["device_ids"]),
        FieldSchema("capability", "Capability", .capability, required: true, writableOnly: true),
        FieldSchema("value", "Value", .template, required: true, coding: .typedLiteral),
        FieldSchema("transition_ms", "Transition", .number(unit: "ms"), help: "If the capability supports it."),
        FieldSchema("verify", "Verify after write", .boolean, default: true),
    ]

    static let condition: [FieldSchema] = [
        FieldSchema("match", "Match", options(ConditionConfig.Match.self), default: "all"),
        FieldSchema("rules", "Rules", .rules, required: true, template: true),
    ]

    static let transform: [FieldSchema] = [
        FieldSchema("mode", "Mode", options(TransformConfig.Mode.self), default: "build"),
        FieldSchema(
            "template", "Template", .json, help: "JSON with {{ }} in any string.", required: true, template: true,
            visible: .when(key: "mode", isOneOf: ["build"]), variant: "build"
        ),
        FieldSchema(
            "template", "Expression", .template, help: "One {{ expression }}; its typed value is the output.",
            required: true, visible: .when(key: "mode", isOneOf: ["extract"]), variant: "extract"
        ),
        FieldSchema(
            "template", "Paths", .list, help: "Paths copied into the output, e.g. weather.body.main.temp.",
            required: true, visible: .when(key: "mode", isOneOf: ["pick"]), variant: "pick"
        ),
    ]

    static let delay: [FieldSchema] = [
        FieldSchema(
            "duration", "Duration", .duration, help: "30s, 5m, 2h, or seconds; or set Until.", required: true,
            template: true
        ),
        FieldSchema("until", "Until", .template, help: "ISO-8601 time; alternative to duration."),
    ]

    static let store: [FieldSchema] = [
        FieldSchema("table", "Table", .text, help: "Created on first write.", required: true, placeholder: "readings"),
        FieldSchema("mode", "Mode", options(StoreConfig.Mode.self), default: "insert"),
        FieldSchema(
            "key_fields", "Key fields", .list, help: "Row fields that identify a row.", required: true,
            visible: .when(key: "mode", isOneOf: ["upsert"])
        ),
        FieldSchema("row", "Row", .json, default: [:], required: true, template: true),
    ]

    static let notify: [FieldSchema] = [
        FieldSchema("channel", "Channel", options(NotifyConfig.Channel.self), default: "macos"),
        FieldSchema("title", "Title", .template),
        FieldSchema("body", "Body", .template, multiline: true),
        FieldSchema(
            "sound", "Sound", options(["default", "none", "Glass", "Ping", "Submarine"]), default: "default"
        ),
        FieldSchema("actions", "Buttons", .list, help: "Button labels; responses arrive in a later version."),
    ]

    static let sendToFlow: [FieldSchema] = [
        FieldSchema("target_flow", "Target Flow", .flow, required: true),
        FieldSchema("mode", "Mode", options(SendToFlowConfig.Mode.self), default: "wait"),
        FieldSchema("payload", "Payload", .json, default: [:], template: true),
    ]
}
