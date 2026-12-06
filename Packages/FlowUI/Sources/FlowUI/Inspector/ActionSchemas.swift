// ActionSchemas — the CONFIGURATION form of each of the 13 action types (DESIGN §8, ADR 0027 §5, PRD §7). The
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
        .notify: notify, .sendToFlow: sendToFlow, .approval: approval, .runCommand: runCommand,
    ]

    /// The rows of `action`'s form that show for its current config (mode-dependent rows hidden). `valueAsText`
    /// is the Device Event value row's control as the inspector decided it (``DeviceEventValueStyle``); `nil`
    /// decides from the stored value.
    public static func visibleFields(for action: Action, valueAsText: Bool? = nil) -> [FieldSchema] {
        visibleFields(for: action.type, config: action.config, valueAsText: valueAsText)
    }

    /// The rows of `type` that show for `config`. The Device Event trigger's rows follow the chosen capability
    /// (D-92, ``deviceEventFields(for:valueAsText:)``).
    public static func visibleFields(
        for type: ActionType, config: [String: JSONValue], valueAsText: Bool? = nil
    ) -> [FieldSchema] {
        let all = type == .deviceEvent ? deviceEventFields(for: config, valueAsText: valueAsText) : fields(for: type)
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

    /// A select over `pairs` of raw value and title, in that order (D-47: names first, raw value secondary).
    static func options(_ pairs: KeyValuePairs<String, String>) -> FieldKind {
        .select(pairs.map { FieldKind.Option(value: $0.key, title: $0.value) })
    }

    /// A select over every case of `E`, titled by `title` (a missing title fails `ActionSchemasTests`).
    static func options<E: RawRepresentable & CaseIterable>(_: E.Type, _ title: (E) -> String) -> FieldKind
        where E.RawValue == String
    {
        .select(E.allCases.map { FieldKind.Option(value: $0.rawValue, title: title($0)) })
    }

    /// Three-letter day chips; the engine reads them in any case (ADR 0024), the mockup writes `Mon`.
    static let weekdays: [FieldKind.Option] = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        .map(FieldKind.Option.init)

    static let methods: [FieldKind.Option] = HTTPMethod.allCases.map { FieldKind.Option($0.rawValue) }

    // MARK: - Triggers (PRD §7.1)

    /// Every row the trigger can show, in order; ``deviceEventFields(for:)`` picks and words them for one config.
    /// The condition list here is the full seven, as offered for an Other characteristic.
    static let deviceEvent: [FieldSchema] = [
        deviceEventDevice,
        deviceEventCapability,
        conditionRow(DeviceConditionForm(config: ["capability": "custom(0)"])),
        FieldSchema(
            "value", "Value", .text,
            help: "Compared with the new value, as typed: a number, true or false, or text.",
            required: true,
            visible: .when(key: "condition", isOneOf: Set(
                DeviceEventConfig.Condition.allCases.filter { $0 != .changed }.map(\.rawValue)
            )),
            coding: .typedLiteral,
            placeholder: "30"
        ),
        deviceEventDebounce,
        deviceEventHeldFor,
        onlyIfChanged(applies: true),
        deviceEventIgnoreFlowWrites,
    ]

    static let schedule: [FieldSchema] = [
        FieldSchema(
            "mode", "Repeat", options(ScheduleConfig.Mode.self) { mode in
                switch mode {
                case .cron: "On a cron schedule"
                case .interval: "Every interval"
                case .dailyAt: "Every day at a time"
                case .sunrise: "At sunrise"
                case .sunset: "At sunset"
                }
            },
            default: .string(ScheduleConfig.Mode.dailyAt.rawValue)
        ),
        FieldSchema(
            "expression", "Time", .text, help: "24-hour time, HH:mm.", required: true,
            visible: .when(key: "mode", isOneOf: ["daily_at"]), placeholder: "07:30", variant: "daily_at",
            summary: .schedule
        ),
        FieldSchema(
            "expression", "Every", .text, help: "30s, 5m, 2h or 1h30m; at least 5 seconds.", required: true,
            visible: .when(key: "mode", isOneOf: ["interval"]), placeholder: "15m", variant: "interval",
            summary: .schedule
        ),
        FieldSchema(
            "expression", "Cron expression", .text,
            help: "Five fields: minute, hour, day of month, month, day of week.", required: true,
            visible: .when(key: "mode", isOneOf: ["cron"]), placeholder: "0 7 * * 1-5", variant: "cron",
            summary: .schedule
        ),
        FieldSchema(
            "offset_minutes", "Offset", .number(unit: "min"),
            help: "Minutes after the sun event; negative for before. Uses the location in Settings.",
            default: 0,
            visible: .when(key: "mode", isOneOf: ["sunrise", "sunset"]),
            placeholder: "0",
            summary: .schedule
        ),
        FieldSchema("days_of_week", "Days", .list, help: "None selected runs every day.", listOptions: weekdays),
        FieldSchema(
            "timezone", "Time zone", .text, help: "An IANA name such as Europe/Madrid; System uses this Mac's.",
            default: "System", placeholder: "Europe/Madrid"
        ),
        FieldSchema(
            "catch_up", "Catch up", .boolean,
            help: "After the Mac slept or Sereno was closed, runs the most recent missed time once.",
            default: false
        ),
    ]

    static let webhook: [FieldSchema] = [
        FieldSchema(
            "path", "Path", .text, help: "Called at http://127.0.0.1:8642/hooks/<path> (port in Settings).",
            required: true, placeholder: "front-door"
        ),
        FieldSchema(
            "methods", "Methods", .list, help: "Only requests with these methods start the Flow.",
            default: ["POST"], listOptions: methods
        ),
        FieldSchema(
            "secret", "Secret", .credential,
            help: "Callers send it as the X-Sereno-Secret header or ?secret=. Leave empty and Sereno generates one, "
                + "named webhook.<flow>.<trigger>, in Credentials."
        ),
        FieldSchema(
            "respond_with", "Respond", options([
                WebhookConfig.Response.immediately.rawValue: "Right away (202 Accepted)",
                WebhookConfig.Response.waitForResult.rawValue: "With the Flow\u{2019}s result",
            ]),
            help: "Waiting answers with the Flow\u{2019}s return value, or times out after 30 s.",
            default: .string(WebhookConfig.Response.immediately.rawValue)
        ),
    ]

    // MARK: - Actions (PRD §7.2)

    /// Each row names its place in the HTTP inspector (D-138): the request bar or a tab.
    static let httpRequest: [FieldSchema] = [
        FieldSchema(
            "url",
            "Request URL",
            .template,
            required: true,
            placeholder: "https://api.example.com/v1/\u{2026}",
            http: .requestBar
        ),
        FieldSchema(
            "method",
            "Method",
            .select(HTTPMethod.allCases.map { FieldKind.Option($0.rawValue) }),
            default: "GET",
            http: .requestBar
        ),
        FieldSchema(
            "query", "Query parameters", .json, help: "Added to the URL as ?name=value.", default: [:], template: true,
            http: .tab(.params)
        ),
        FieldSchema(
            "headers", "Headers", .json,
            help: "Reference a saved credential as {{ credentials.name }}, e.g. Bearer {{ credentials.api_token }}.",
            default: [:], template: true, http: .tab(.headers)
        ),
        FieldSchema(
            "content_type", "Body type", options(HTTPRequestConfig.ContentType.self) { type in
                switch type {
                case .json: "JSON"
                case .form: "Form (URL-encoded)"
                case .raw: "Raw text"
                }
            },
            default: .string(HTTPRequestConfig.ContentType.json.rawValue),
            http: .tab(.body),
            segments: true
        ),
        FieldSchema(
            "body", "Body", .json, help: "Any string may contain {{ }}.", template: true,
            visible: .when(key: "content_type", isOneOf: ["json", "form"]), variant: "json", http: .tab(.body)
        ),
        FieldSchema(
            "body", "Body", .template, multiline: true,
            visible: .when(key: "content_type", isOneOf: ["raw"]), placeholder: "temperature={{ trigger.value }}",
            variant: "raw", http: .tab(.body)
        ),
        FieldSchema("follow_redirects", "Follow redirects", .boolean, default: true, http: .tab(.settings)),
        FieldSchema(
            "fail_on_status", "Fail on status", .text,
            help: "Status classes or codes that count as a failure, such as 4xx,5xx or 404. Empty never fails.",
            placeholder: "4xx,5xx", http: .tab(.settings)
        ),
        FieldSchema(
            "insecure_tls", "Allow insecure TLS", .boolean,
            help: "Accepts invalid and self-signed certificates. Only for devices on your own network.",
            default: false, warnsWhenOn: true, http: .tab(.settings)
        ),
    ]

    /// The Device Action form (DESIGN §8, ADR 0033 §5): the Mode row first; Set state shows Device, Capability
    /// (writable only), "Set to", Transition and Verify; Get state shows Device (with "Any device" first) and
    /// Capability (every capability the devices report). Switching mode is
    /// ``CapabilityChoice/edits(choosingMode:in:devices:)``.
    static let deviceAction: [FieldSchema] = [
        FieldSchema(
            "mode", "Mode", options([
                DeviceActionConfig.Mode.set.rawValue: "Set state",
                DeviceActionConfig.Mode.get.rawValue: "Get state",
            ]),
            default: .string(DeviceActionConfig.Mode.set.rawValue),
            coding: .deviceActionMode
        ),
        FieldSchema(
            "device_id", "Device", .device, required: true, visible: whenSet, allowsMultiple: true,
            relatedKeys: ["device_ids"], variant: DeviceActionConfig.Mode.set.rawValue
        ),
        FieldSchema(
            "device_id", "Device", .device, required: true, visible: whenGet, allowsMultiple: true,
            allowsAnyDevice: true, relatedKeys: ["device_ids"], variant: DeviceActionConfig.Mode.get.rawValue
        ),
        FieldSchema(
            "capability", "Capability", .capability, required: true, visible: whenSet, writableOnly: true,
            variant: DeviceActionConfig.Mode.set.rawValue
        ),
        FieldSchema(
            "capability", "Capability", .capability, required: true, visible: whenGet,
            variant: DeviceActionConfig.Mode.get.rawValue
        ),
        FieldSchema(
            "value", "Set to", .capabilityValue, required: true, visible: whenSet, coding: .typedLiteral,
            placeholder: "{{ trigger.value }}"
        ),
        FieldSchema(
            "transition_ms", "Transition", .number(unit: "ms"),
            help: "Fade time, for capabilities that support one.", visible: whenSet, placeholder: "0",
            range: .atLeast(0)
        ),
        FieldSchema(
            "verify", "Verify after write", .boolean,
            help: "Reads the device back within 5 s and reports whether the value took.", default: true,
            visible: whenSet
        ),
    ]

    /// Device Action rows of Set state and of Get state (`mode`, absent reads as `set`).
    static let whenSet = FieldSchema.Visibility.when(key: "mode", isOneOf: [DeviceActionConfig.Mode.set.rawValue])
    static let whenGet = FieldSchema.Visibility.when(key: "mode", isOneOf: [DeviceActionConfig.Mode.get.rawValue])

    /// The line under a form's rows, `nil` for none: in Get state, what happens when a device does not answer,
    /// by the form of the config (ADR 0033 §2: one `device_id` fails the step; `device_ids[]` or "Any device"
    /// gives that reading an empty value and an error).
    public static func formNote(for action: Action) -> String? {
        guard action.type == .deviceAction,
              action.config["mode"]?.stringValue == DeviceActionConfig.Mode.get.rawValue
        else { return nil }
        return DeviceActionConfig.isListForm(action.config) ? getListNote : getSingleNote
    }

    static let getSingleNote = "If the device does not answer within 5 seconds, this step fails."
    static let getListNote = "A device that does not answer within 5 seconds gets an empty value and an error; "
        + "the step still succeeds."

    static let condition: [FieldSchema] = [
        FieldSchema(
            "match", "Passes when", options(ConditionConfig.Match.self) { match in
                switch match {
                case .all: "All rules pass"
                case .any: "Any rule passes"
                }
            },
            default: "all"
        ),
        FieldSchema(
            "rules", "Rules", .rules,
            help: "Sides take {{ references }} or values; true, false, null and numbers are typed, \"quoted\" is text.",
            required: true, template: true
        ),
    ]

    static let transform: [FieldSchema] = [
        FieldSchema(
            "mode", "Output", options(TransformConfig.Mode.self) { mode in
                switch mode {
                case .build: "Build JSON"
                case .extract: "Extract one value"
                case .pick: "Pick paths"
                }
            },
            default: "build"
        ),
        FieldSchema(
            "template", "Template", .json, help: "The JSON to emit; any string may contain {{ }}.", required: true,
            template: true, visible: .when(key: "mode", isOneOf: ["build"]), variant: "build"
        ),
        FieldSchema(
            "template", "Expression", .template, help: "One {{ expression }}; its typed value is the output.",
            required: true, visible: .when(key: "mode", isOneOf: ["extract"]),
            placeholder: "{{ fetch_weather.body.main.temp }}", variant: "extract"
        ),
        FieldSchema(
            "template", "Paths", .list, help: "Each path is copied into the output.",
            required: true, visible: .when(key: "mode", isOneOf: ["pick"]), placeholder: "weather.body.main.temp",
            variant: "pick"
        ),
    ]

    static let delay: [FieldSchema] = [
        FieldSchema(
            "duration", "Duration", .duration,
            help: "30s, 5m, 2h, 1h30m or seconds, or a {{ template }}. Leave empty to wait until a time.",
            required: true, template: true, placeholder: "5m"
        ),
        FieldSchema(
            "until", "Until", .template, help: "An ISO-8601 time to wait for instead of a duration.",
            placeholder: "2026-10-02T18:30:00Z"
        ),
    ]

    static let store: [FieldSchema] = [
        FieldSchema(
            "table", "Table", .text, help: "Lower-case letters, digits and _; created on first write.",
            required: true, placeholder: "living_room_readings"
        ),
        FieldSchema(
            "each", "For each", .template,
            help: "Writes one row per item of this list. Inside the row, {{ item }} is the current one.",
            placeholder: "{{ get_humidity.readings }}"
        ),
        FieldSchema(
            "row", "Row", .json, help: "The fields written; any string may contain {{ }}.", default: [:],
            required: true, template: true
        ),
        FieldSchema(
            "mode", "Write mode", options(StoreConfig.Mode.self) { mode in
                switch mode {
                case .insert: "Add a new row"
                case .upsert: "Update or add (upsert)"
                }
            },
            help: "Update replaces the row whose key fields match, or adds one.", default: "insert"
        ),
        FieldSchema(
            "key_fields", "Key fields", .list, help: "Row fields that identify a row.", required: true,
            visible: .when(key: "mode", isOneOf: ["upsert"]), placeholder: "room"
        ),
    ]

    static let notify: [FieldSchema] = [
        FieldSchema(
            "title",
            "Title",
            .template,
            placeholder: "{{ trigger.device.name }} is now {{ trigger.value_text }}"
        ),
        FieldSchema(
            "body", "Body", .template, multiline: true,
            placeholder: "Was {{ trigger.previous_value_text }} \u{00B7} {{ trigger.changed_at | format_date }}"
        ),
        FieldSchema(
            "sound", "Sound", options([
                "default": "Default", "none": "None", "Glass": "Glass", "Ping": "Ping", "Submarine": "Submarine",
            ]),
            default: "default"
        ),
        FieldSchema(
            "actions", "Buttons", .list, help: "Button labels; clicking them does nothing yet.", placeholder: "Snooze"
        ),
        FieldSchema(
            "channel", "Channel", options(NotifyConfig.Channel.self) { channel in
                switch channel {
                case .macos: "macOS notification"
                }
            },
            default: "macos"
        ),
    ]

    static let sendToFlow: [FieldSchema] = [
        FieldSchema(
            "target_flow",
            "Flow",
            .flow,
            help: "Runs this Flow with the payload as its trigger event.",
            required: true
        ),
        FieldSchema(
            "mode", "Wait for result", options(SendToFlowConfig.Mode.self) { mode in
                switch mode {
                case .wait: "Wait for its result"
                case .fireAndForget: "Don\u{2019}t wait"
                }
            },
            help: "Waiting emits the Flow\u{2019}s return value, up to the timeout below; calls nest at most 8 deep.",
            default: "wait"
        ),
        FieldSchema(
            "payload", "Payload", .json, help: "Becomes the Flow\u{2019}s trigger event; any string may contain {{ }}.",
            default: [:], template: true
        ),
    ]
}

// MARK: - Device Event rows by kind of capability (D-92)

extension ActionSchemas {
    static let deviceEventDevice = FieldSchema(
        "device_id", "Device", .device, required: true, allowsAnyDevice: true
    )
    static let deviceEventCapability = FieldSchema("capability", "Capability", .capability, required: true)
    /// "Ignore changes made by Flows" (D-144, ADR 0040 §7): the form's last row, a switch with its text after it,
    /// the label column empty, two help lines.
    static let deviceEventIgnoreFlowWrites: FieldSchema = {
        var row = FieldSchema(
            "ignore_flow_writes", "Ignore changes made by Flows", .boolean,
            help: "A change this Mac\u{2019}s Flows wrote does not start this Flow. A person flipping the same switch "
                + "still does.",
            default: false
        )
        row.switchLabelAfter = true
        row.secondaryHelp = "One miss: if a person sets the same value within 5 seconds of a Flow\u{2019}s write, "
            + "Sereno can\u{2019}t tell the two apart and ignores that change too. The device log still records it."
        return row
    }()

    static let deviceEventDebounce = FieldSchema(
        "debounce_ms", "Debounce", .number(unit: "ms"),
        help: "Waits this long for the value to settle before firing; 0 fires at once.",
        default: 0, placeholder: "0", range: .atLeast(0)
    )
    /// "Held for" (D-136; ADR 0025 §3, notes 2026-11-16): a duration in Delay's spelling.
    static let deviceEventHeldFor = FieldSchema(
        "held_for", "Held for", .duration,
        help: "Fires once the condition has held this long. Leave empty to fire at once.",
        placeholder: "10m"
    )
    /// Why "Held for" is disabled under Changed or a crossing (D-136).
    static let heldForDisabledHelp = "Needs a condition that describes a state (is, above, below or between): "
        + "Changed and crossings fire on the change itself."

    /// The "Held for" row for `config`: disabled with the reason while the stored condition is not one `held_for`
    /// accepts, or on a button, and nothing is stored in it (a stored value stays editable so it can be cleared; the
    /// engine or the trigger source reports it).
    static func heldForRow(_ config: [String: JSONValue], isButton: Bool = false) -> FieldSchema {
        var row = deviceEventHeldFor
        let stored = config["condition"]?.stringValue.flatMap(DeviceEventConfig.Condition.init(rawValue:))
        let condition = stored ?? .changed
        let isEmpty = config["held_for"].map(\.isNull) ?? true
        guard isEmpty else { return row }
        if isButton {
            row.isDisabled = true
            row.help = "Does not apply to a button: a press has no state to hold."
        } else if !DeviceEventConfig.holdableConditions.contains(condition) {
            row.isDisabled = true
            row.help = heldForDisabledHelp
        }
        return row
    }

    /// "Only if changed" stays under every kind (mockup `condMap`); a button explains that it does not apply,
    /// because every press starts the Flow (DeviceKit `DeviceTriggerRegistration.fires`).
    static func onlyIfChanged(applies: Bool) -> FieldSchema {
        FieldSchema(
            "only_if_changed", "Only if changed", .boolean,
            help: applies
                ? "Ignores a report that repeats the current value."
                : "Does not apply to a button: every press starts the Flow, even the same press twice.",
            default: true
        )
    }

    /// The trigger's rows for `config` (D-92): "Fires when" offers only the conditions that fit the capability,
    /// in its words, with the value folded in for on/off and named states; the value row fits the kind
    /// (Threshold or Range with the unit, a number, or text); one sentence under the group says when the Flow
    /// starts. A stored condition that does not fit is listed, marked and explained, never rewritten.
    /// The rows do not depend on `valueAsText`: it decides only whether Range is drawn as two number fields
    /// (``InspectorFieldRow/wiring(of:in:valueAsText:)``, ``DeviceEventValueStyle``); Threshold and Value hold a
    /// template behind their `{{ }}` button.
    public static func deviceEventFields(
        for config: [String: JSONValue], valueAsText _: Bool? = nil
    ) -> [FieldSchema] {
        let form = DeviceConditionForm(config: config)
        // Whether there is a sentence does not depend on who it names or on the value now, so the rows can be
        // decided here; the row renders it with the device's name and live value (`Summary.deviceCondition`).
        let hasSummary = form.summary(subject: DeviceConditionForm.Subject(config: config)) != nil
        var rows = [deviceEventDevice, deviceEventCapability]
        var value = valueRow(form, hasSummary: hasSummary)
        var condition = conditionRow(form)
        // A stored condition that does not fit is explained by the control itself, under the popup.
        condition.help = value == nil && !hasSummary ? unchosenHelp(form) : nil
        if value != nil {
            value?.summary = .deviceCondition
        } else {
            condition.summary = .deviceCondition
        }
        rows.append(condition)
        if let value {
            rows.append(value)
        }
        rows.append(deviceEventDebounce)
        rows.append(heldForRow(config, isButton: form.kind == .button))
        rows.append(onlyIfChanged(applies: form.onlyIfChangedApplies))
        rows.append(deviceEventIgnoreFlowWrites)
        return rows
    }

    static func unchosenHelp(_ form: DeviceConditionForm) -> String? {
        form.kind == .unchosen ? "Choose a capability to see the conditions that fit it." : nil
    }

    static func conditionRow(_ form: DeviceConditionForm) -> FieldSchema {
        FieldSchema(
            "condition", "Fires when",
            .select(form.choices.map { FieldKind.Option(value: $0.id, title: $0.title) }),
            default: .string(DeviceEventConfig.Condition.changed.rawValue),
            coding: .deviceCondition,
            optionEdits: form.choiceEdits
        )
    }

    /// The value row for the stored choice, `nil` when the value is folded in or not needed. Threshold and Value
    /// are a number field with the `{{ }}` button (template-capable, typed literals): the row shows the template
    /// field for a stored template or text, so nothing stored is hidden (``DeviceConditionForm/offersTemplate``).
    /// While the summary sentence shows, the help line steps aside, except the note on an Other characteristic.
    static func valueRow(_ form: DeviceConditionForm, hasSummary: Bool) -> FieldSchema? {
        let unit = form.kind.unit
        let unitHelp = unit.map { " In \($0)." } ?? ""
        let otherNote = form.kind == .other
            ? "Sereno does not know what kind of value this is, so every condition is offered and the value has "
            + "no unit."
            : nil
        func help(_ fallback: String) -> String? {
            hasSummary ? otherNote : fallback
        }
        switch form.valueInput {
        case .none:
            return nil
        case .threshold, .exactly:
            let label = form.valueInput == .threshold ? "Threshold" : "Value"
            let fallback = form.kind.range?.text(unit: unit).map { $0 + "." }
                ?? (form.valueInput == .threshold ? "The line the new value is compared with." : "The value to match.")
                + unitHelp
            return FieldSchema(
                "value", label, .number(unit: unit), help: help(fallback), required: true, template: true,
                coding: .typedLiteral, placeholder: "60", variant: label.lowercased(), range: form.kind.range
            )
        case .range:
            return FieldSchema(
                "value", "Range", .text,
                help: help("Two numbers, low then high; both ends count." + unitHelp),
                required: true, coding: .numberPair, placeholder: "40 to 60", variant: "range",
                range: form.kind.range
            )
        case .text:
            let fallback = form.kind == .button
                ? "Compared with what the button sends, as typed."
                : "Compared with the new value, as typed: a number, true or false, or text."
            return FieldSchema(
                "value", "Value", .text, help: help(fallback), required: true, coding: .typedLiteral,
                placeholder: form.kind == .button ? "{\"press\": \"single\"}" : "30", variant: "text"
            )
        }
    }
}

// MARK: - Approval (ADR 0040 §2, D-143)

extension ActionSchemas {
    /// The Approval form (D-143). Channel, Who can answer and Buttons are drawn by `ApprovalInspectorForm` (the
    /// channel popup, the This Mac line, two button fields on one line); the rows here give their labels, keys and
    /// help so problems find their field.
    static let approval: [FieldSchema] = [
        FieldSchema(
            "channel", "Channel", .text,
            help: "Where the question is asked: this Mac\u{2019}s notifications or a channel from Settings.",
            default: .string(ApprovalConfig.macChannel), placeholder: "mac"
        ),
        FieldSchema("title", "Title", .template, placeholder: "Was that you?"),
        FieldSchema(
            "body", "Body", .template,
            help: "Sent as written to the people who answer. Name a device with {{ trigger.device.name }}.",
            multiline: true, placeholder: "The {{ trigger.device.name }} just came on."
        ),
        FieldSchema(
            "timeout", "Wait for", .duration, help: "30 seconds to 7 days.",
            default: "10m", template: true, placeholder: "10m"
        ),
        FieldSchema(
            "on_timeout", "If no answer", options(ApprovalConfig.OnTimeout.self) { outcome in
                switch outcome {
                case .denied: "Deny"
                case .approved: "Approve"
                }
            },
            help: ApprovalForm.denyHelp, default: "denied", segments: true
        ),
        FieldSchema(
            "responders", "Who can answer", .list,
            help: "Only these people. The channel\u{2019}s list is not used.",
            placeholder: "Slack member ID, like U0123ABCD"
        ),
        FieldSchema(
            "labels", "Buttons", .json, help: "Keep each button to 24 characters.",
            default: ["approve": "Approve", "deny": "Deny"], template: true
        ),
    ]
}

// MARK: - Run Command (ADR 0042 §2, D-166)

extension ActionSchemas {
    /// The two keys the typed config reads. The inspector draws its own form (`RunCommandInspectorForm`: the command
    /// popup and one row per declared parameter); these rows name the keys, their labels and help.
    static let runCommand: [FieldSchema] = [
        FieldSchema(
            "command", "Command", .text,
            help: RunCommandForm.tooltip, required: true, placeholder: "ookla_speedtest"
        ),
        FieldSchema(
            "params", "Parameters", .json,
            help: "One value per parameter the script declares; any string may contain {{ }}.",
            default: [:], template: true
        ),
    ]
}
